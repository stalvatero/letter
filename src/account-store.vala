/**
 * Aggregates AccountSource adapters into the UI ListStore.
 * Phase 1: Letter Identity first, then optional GoaEds.
 */
public class Mail.AccountStore : Object {
    public ListStore items { get; default = new ListStore (typeof (Account)); }
    public uint calendar_count { get; private set; }
    public uint contact_count { get; private set; }
    public bool loaded { get; private set; }
    /** Identity catalog is in `items`. GOA/EDS may still be pending. */
    public bool identity_ready { get; private set; }
    public string? error_message { get; private set; }
    public bool using_goa { get; private set; }

    public E.SourceRegistry? registry {
        get {
            for (uint i = 0; i < this.sources.length; i++) {
                if (this.sources[i].registry != null)
                    return this.sources[i].registry;
            }
            return null;
        }
    }

    /** GOA client when the optional GOA/EDS source is active (rail avatars). */
    public Goa.Client? goa {
        get {
            for (uint i = 0; i < this.sources.length; i++) {
                var src = this.sources[i] as GoaEdsAccountSource;
                if (src != null)
                    return src.goa;
            }
            return null;
        }
    }

    public signal void changed ();

    private GenericArray<AccountSource> sources;
    private Settings? settings;
    private bool loading = false;

    public AccountStore (Settings? settings = null) {
        this.settings = settings;
        this.sources = new GenericArray<AccountSource> ();
        /* Letter Identity first so in-app accounts appear without GOA;
         * GOA/EDS remains optional sibling and can enrich matching rows. */
        add_source (new LetterIdentityAccountSource ());
        sync_goa_source ();
    }

    /* The GOA/EDS source is only worth starting when the host can answer.
     * On KDE / Cinnamon without either daemon it would still run Camel.init
     * on the main thread and fail two D-Bus connects on every launch.
     * EDS alone counts too: its address books and invitations feed Letter
     * even without GOA (e.g. Evolution set up on Cinnamon). */
    private static bool host_has_goa_or_eds () {
        return Utils.has_gnome_online_accounts () || Utils.has_host_eds_registry ();
    }

    /** Online Accounts installed while Letter runs: start using it now. */
    public async void ensure_goa_source () {
        var had = this.using_goa;
        sync_goa_source ();
        if (!this.using_goa || had)
            return;
        for (uint i = 0; i < this.sources.length; i++) {
            if (this.sources[i] is GoaEdsAccountSource)
                yield this.sources[i].load ();
        }
        rebuild_and_notify ();
    }

    /* Online Accounts is how every account signs in: always used when the
     * host has it (or EDS, for GNOME calendars and contacts). */
    private void sync_goa_source () {
        var want = host_has_goa_or_eds ();
        GoaEdsAccountSource? goa = null;
        for (uint i = 0; i < this.sources.length; i++) {
            goa = this.sources[i] as GoaEdsAccountSource;
            if (goa != null)
                break;
        }
        if (want && goa == null) {
            add_source (new GoaEdsAccountSource ());
            this.using_goa = true;
            message ("AccountStore: GOA/EDS source enabled");
        } else if (!want && goa != null) {
            for (uint i = 0; i < this.sources.length; i++) {
                if (this.sources[i] == goa) {
                    this.sources.remove_index (i);
                    break;
                }
            }
            this.using_goa = false;
            message ("AccountStore: GOA/EDS source disabled");
        } else {
            this.using_goa = want && goa != null;
            if (!want)
                message ("AccountStore: no GOA or EDS on this host — GOA/EDS source skipped");
        }
    }

    public void add_source (AccountSource source) {
        this.sources.add (source);
        source.changed.connect (rebuild_and_notify);
    }

    /** After the Identity wizard (or CLI) writes accounts.json + libsecret. */
    public void reload_identity () {
        for (uint i = 0; i < this.sources.length; i++) {
            var src = this.sources[i] as LetterIdentityAccountSource;
            if (src != null)
                src.reload_from_disk ();
        }
    }

    /* Some account Letter uses: for mail, or a Letter account used only
     * for calendars or contacts (the main window opens for it too). */
    public bool has_mail_accounts () {
        for (uint i = 0; i < this.items.get_n_items (); i++) {
            var account = this.items.get_item (i) as Account;
            if (account == null)
                continue;
            if (!account.has_mail
                && !(account.is_letter_identity && (account.has_calendar || account.has_contacts)))
                continue;
            if (account.kind == AccountKind.LOCAL)
                continue;
            return true;
        }
        return false;
    }

    /** Publish the on-disk Identity catalog. Does not touch EDS or Camel. */
    public void prepare_identity () {
        if (this.identity_ready)
            return;

        for (uint i = 0; i < this.sources.length; i++) {
            var identity = this.sources[i] as LetterIdentityAccountSource;
            if (identity != null)
                identity.load_from_disk ();
        }
        collect_errors ();
        rebuild ();
        this.identity_ready = true;
        changed ();
    }

    public async void load () {
        /* Below any in-flight load, so a second caller cannot cut ahead of EDS. */
        while (this.loading) {
            Idle.add (load.callback, Priority.LOW);
            yield;
        }
        if (this.loaded)
            return;

        this.loading = true;
        this.error_message = null;

        try {
            prepare_identity ();

            for (uint i = 0; i < this.sources.length; i++) {
                if (this.sources[i] is LetterIdentityAccountSource)
                    continue;
                yield this.sources[i].load ();
            }

            collect_errors ();
            rebuild ();
            this.loaded = true;
            changed ();
        } finally {
            this.loading = false;
        }
    }

    private void collect_errors () {
        this.error_message = null;
        for (uint i = 0; i < this.sources.length; i++) {
            var err = this.sources[i].error_message;
            if (err != null && err.length > 0) {
                this.error_message = err;
                break;
            }
        }
    }

    private void rebuild_and_notify () {
        collect_errors ();
        rebuild ();
        changed ();
    }

    private void rebuild () {
        this.items.remove_all ();
        this.calendar_count = 0;
        this.contact_count = 0;

        for (uint i = 0; i < this.sources.length; i++) {
            var source = this.sources[i];
            this.calendar_count += source.calendar_count;
            this.contact_count += source.contact_count;

            var primary = source.primary_accounts ();
            for (uint j = 0; j < primary.length; j++)
                add_or_merge (primary[j]);

            var enrichment = source.enrichment_accounts ();
            for (uint j = 0; j < enrichment.length; j++)
                merge_into_existing (enrichment[j]);
        }

        /* Letter's engine accounts: what the user chose in Letter, within
         * what Online Accounts has turned on. */
        for (uint i = 0; i < this.items.get_n_items (); i++) {
            var account = (Account) this.items.get_item (i);
            if (!account.is_letter_identity)
                continue;
            account.has_mail = account.use_mail && !account.goa_mail_off;
            account.has_calendar = account.offers_calendar && account.use_calendar;
            account.has_contacts = account.offers_contacts && account.use_contacts;
        }

        /* Online Accounts entries the user removed from Letter: no mail row
         * (their GNOME calendars and contacts stay). */
        for (uint i = 0; i < this.items.get_n_items (); i++) {
            var account = (Account) this.items.get_item (i);
            if (account.has_mail && !account.is_letter_identity && account.goa_id != null
                && IdentityGoa.removed_from_letter (account.goa_id))
                account.has_mail = false;
        }
    }

    private void add_or_merge (Account? incoming) {
        if (incoming == null)
            return;

        for (uint i = 0; i < this.items.get_n_items (); i++) {
            var existing = (Account) this.items.get_item (i);
            if (same_account (existing, incoming)) {
                merge (existing, incoming);
                return;
            }
        }

        this.items.append (incoming);
    }

    private void merge_into_existing (Account? incoming) {
        if (incoming == null)
            return;

        for (uint i = 0; i < this.items.get_n_items (); i++) {
            var existing = (Account) this.items.get_item (i);
            if (same_account (existing, incoming)) {
                merge (existing, incoming);
                return;
            }
        }
    }

    private static bool same_account (Account a, Account b) {
        if (a.source_uid != null && a.source_uid == b.source_uid)
            return true;

        if (a.goa_id != null && b.goa_id != null && a.goa_id == b.goa_id)
            return true;

        if (a.email != null && b.goa_id != null && a.email.down () == b.goa_id.down ())
            return true;
        if (b.email != null && a.goa_id != null && b.email.down () == a.goa_id.down ())
            return true;

        if (a.email != null && b.email != null && a.email.contains ("@") && b.email.contains ("@")
            && a.email.down () == b.email.down ())
            return true;

        return false;
    }

    /** The EDS mail source Letter 1.x ran through Camel for an Online Accounts id. */
    public string? camel_mail_source (string goa_id) {
        var reg = this.registry;
        if (reg == null)
            return null;
        foreach (var source in reg.list_sources (E.SOURCE_EXTENSION_MAIL_ACCOUNT)) {
            var mail = (E.SourceMailAccount) source.get_extension (E.SOURCE_EXTENSION_MAIL_ACCOUNT);
            var backend = mail.dup_backend_name () ?? "";
            if (mail.get_builtin () || backend == "" || backend == "maildir"
                || backend == "mbox" || backend == "local")
                continue;
            E.Source? at = source;
            for (int depth = 0; at != null && depth < 3; depth++) {
                if (at.has_extension (E.SOURCE_EXTENSION_GOA)) {
                    if (((E.SourceGoa) at.get_extension (E.SOURCE_EXTENSION_GOA)).dup_account_id () == goa_id)
                        return source.get_uid ();
                    break;
                }
                var parent = at.get_parent ();
                at = parent != null ? reg.ref_source (parent) : null;
            }
        }
        return null;
    }

    private static void merge (Account into, Account from) {
        if (into.email == null)
            into.email = from.email;

        /* Keep Letter Identity as the mail engine when the same address
         * exists in GOA — RoutingMailBackend keys off letter-imap / letter-graph. */
        var identity = into.is_letter_identity || from.is_letter_identity;

        if (from.is_letter_identity) {
            into.use_mail = from.use_mail;
            into.use_calendar = from.use_calendar;
            into.use_contacts = from.use_contacts;
            into.can_calendar = from.can_calendar;
            into.can_contacts = from.can_contacts;
        }
        if (from.provider_icon != null) {
            into.goa_mail_off = from.goa_mail_off;
            into.goa_calendar_off = from.goa_calendar_off;
            into.goa_contacts_off = from.goa_contacts_off;
        }

        if (from.provider_icon != null) {
            into.has_mail = from.has_mail || into.has_mail;
            into.has_calendar = from.has_calendar || into.has_calendar;
            into.has_contacts = from.has_contacts || into.has_contacts;
            if (from.goa_id != null)
                into.goa_id = from.goa_id;
            if (!identity)
                into.kind = from.kind;
            else if (into.kind == AccountKind.OTHER || into.kind == AccountKind.IMAP)
                into.kind = from.kind;
            into.provider_icon = from.provider_icon;
        } else if (into.provider_icon == null) {
            if (from.has_mail)
                into.has_mail = true;
            if (from.has_calendar)
                into.has_calendar = true;
            if (from.has_contacts)
                into.has_contacts = true;
        }

        if (into.source_uid == null)
            into.source_uid = from.source_uid;
        else if (from.is_letter_identity && from.source_uid != null)
            into.source_uid = from.source_uid;

        if (into.goa_id == null)
            into.goa_id = from.goa_id;

        if (identity) {
            /* Prefer the Identity row’s engine (imap vs graph). */
            if (from.is_letter_identity && from.backend_name != null)
                into.backend_name = from.backend_name;
            else if (into.is_letter_identity && into.backend_name != null) {
                /* keep */
            } else {
                into.backend_name = "letter-imap";
            }
        } else if (into.backend_name == null) {
            into.backend_name = from.backend_name;
        }

        if (!identity && (into.kind == AccountKind.OTHER || into.kind == AccountKind.IMAP))
            into.kind = from.kind;

        if (into.display_name == null || into.display_name == into.email) {
            if (from.display_name != null && from.display_name != from.email)
                into.display_name = from.display_name;
        }
    }
}
