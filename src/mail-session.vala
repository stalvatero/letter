private class Mail.FolderWatch : Object {
    public Camel.Folder? camel_folder;
    public ulong changed_id;
    public string account_key;
    public string folder_name;
    public uint idle;
}

/**
 * Camel MailBackend adapter. Prefer MailBackend.open() at call sites.
 * Static disk helpers/constants stay here until extracted from Camel.
 */
public partial class Mail.MailSession : Camel.Session, MailBackend {
    public E.SourceRegistry registry { get; construct; }

    private E.CredentialsPrompter prompter;
    private Camel.Service? authenticating_service;
    private string? authenticating_mechanism;
    private HashTable<string, MessageContent> body_cache;
    private HashTable<string, int64?> body_cache_touched;
    /* UIDs whose saved copy had a cut-off image and were downloaded again. */
    private HashTable<string, uint8> body_reload_tried;
    private string? pinned_body_key;
    private GenericArray<FlagFlushJob> flag_flush_queue;
    private HashTable<string, FlagFlushJob> flag_flush_latest;
    private bool flag_flush_running;
    private GenericArray<TransferFlushJob> transfer_flush_queue;
    private TransferFlushJob? transfer_flush_current;
    private uint transfer_flush_done;
    private HashTable<string, uint> transfer_pending;
    private bool transfer_flush_running;
    private bool flush_force;
    /* Active move Graph call — cancelled when send preempts the flush. */
    private Cancellable? transfer_op_cancellable;
    /* Active SEEN/flag synchronize — cancelled when send (or other high
     * Camel work) needs the lock during a bulk mark-all push. */
    private Cancellable? flag_op_cancellable;
    private HashTable<string, FolderWatch> folder_watches;
    private HashTable<string, int> prefetch_cursor;
    /* Prefetch bodies that exceeded the per-message timeout. Kept for the
     * session so one stuck MIME cannot pin the cursor. Opening that message
     * still fetches it on demand. */
    private HashTable<string, uint8> prefetch_body_skipped;
    private BodyTextIndex body_text_index;
    /* M365 accounts whose Camel folder-tree already has TYPE_TRASH/JUNK. */
    private HashTable<string, bool> m365_folder_types_ok;
    private bool camel_busy;
    private int high_refresh_waiters;
    /* Outbound send must preempt archive/move flush — open-body must not. */
    private int send_waiters;
    /* In-flight folder refresh_info — never steal Camel (shreds Online Archive). */
    private int graph_refresh_holders;
    /* Bumped when a priority waiter steals a stuck Camel lock so the old
     * holder's leave_camel does not clear the new owner's busy flag. */
    private uint camel_epoch;
    private uint camel_owner_epoch;
    private uint mutation_registry_save_source;
    private bool mutation_registry_loaded;

    public delegate void QueuedMoveHideFunc (Account account, Folder from, string uid);

    public const uint PREFETCH_NETWORK_CHUNK = 12;
    /* Newest-first tip window for bulk body download; scroll extends. */
    public const uint BODY_PREFETCH_TIP = 1500;
    public const uint BODY_PREFETCH_SCROLL_STEP = 500;
    /* RAM scratch for opened bodies — disk Camel cache is the durable store. */
    public const uint BODY_CACHE_MAX_ENTRIES = 32;
    public const size_t BODY_CACHE_CEILING_BYTES = 64UL * 1024UL * 1024UL;

    public bool header_sync_busy {
        get {
            return this.camel_busy;
        }
    }

    public bool priority_camel_waiting {
        get {
            return this.high_refresh_waiters > 0;
        }
    }

    /* Signals come from MailBackend. */

    public MailSession (E.SourceRegistry registry) {
        ensure_camel_types ();
        var data = Path.build_filename (Environment.get_user_data_dir (), "letter", "mail");
        var cache = Path.build_filename (Environment.get_user_cache_dir (), "letter", "mail");

        try {
            File.new_for_path (data).make_directory_with_parents ();
        } catch (Error e) {
            if (!(e is IOError.EXISTS))
                warning ("Could not create mail data dir: %s", e.message);
        }

        try {
            File.new_for_path (cache).make_directory_with_parents ();
        } catch (Error e) {
            if (!(e is IOError.EXISTS))
                warning ("Could not create mail cache dir: %s", e.message);
        }

        Object (
            registry: registry,
            user_data_dir: data,
            user_cache_dir: cache,
            online: true
        );
    }

    construct {
        this.prompter = new E.CredentialsPrompter (this.registry);
        this.prompter.auto_prompt = false;
        this.prompter.get_dialog_parent.connect (on_dialog_parent);
        this.body_cache = new HashTable<string, MessageContent> (str_hash, str_equal);
        this.body_cache_touched = new HashTable<string, int64?> (str_hash, str_equal);
        this.body_reload_tried = new HashTable<string, uint8> (str_hash, str_equal);
        this.flag_flush_queue = new GenericArray<FlagFlushJob> ();
        this.flag_flush_latest = new HashTable<string, FlagFlushJob> (str_hash, str_equal);
        this.transfer_flush_queue = new GenericArray<TransferFlushJob> ();
        this.transfer_pending = new HashTable<string, uint> (str_hash, str_equal);
        this.folder_watches = new HashTable<string, FolderWatch> (str_hash, str_equal);
        this.prefetch_cursor = new HashTable<string, int> (str_hash, str_equal);
        this.prefetch_body_skipped = new HashTable<string, uint8> (str_hash, str_equal);
        this.body_text_index = new BodyTextIndex ();
        this.m365_folder_types_ok = new HashTable<string, bool> (str_hash, str_equal);
    }

    public override void dispose () {
        unwatch_all_folders ();
        this.authenticating_service = null;
        base.dispose ();
    }

    /* camel_filter_driver_new() is transfer-full. Declared unowned so Vala
     * does not drop the ref; Camel.Folder unrefs the driver after filtering. */
    [CCode (cname = "camel_filter_driver_new")]
    private static extern unowned Camel.FilterDriver create_filter_driver (Camel.Session session);

    public override unowned Camel.FilterDriver get_filter_driver (string type, Camel.Folder? for_folder) throws Error {
        /* Camel.Folder unrefs the driver when the filter job finishes, even
         * though GI marks this vfunc transfer-none. Evolution returns a new
         * driver each call. Sharing one instance UAF's after the first job:
         * camel_filter_driver_log_info() then SEGV's on driver->priv. */
        return create_filter_driver (this);
    }

    private unowned Gtk.Window? on_dialog_parent () {
        var app = GLib.Application.get_default () as Gtk.Application;
        return app != null ? app.get_active_window () : null;
    }

    public override bool get_oauth2_access_token_sync (
        Camel.Service service,
        out string? out_access_token,
        out int out_expires_in,
        Cancellable? cancellable = null
    ) throws Error {
        out_access_token = null;
        out_expires_in = 0;

        var source = this.registry.ref_source (service.get_uid ());
        if (source == null) {
            throw new Camel.ServiceError.CANT_AUTHENTICATE (
                _("No data source found for UID “%s”").printf (service.get_uid ())
            );
        }

        var cred_source = this.registry.find_extension (source, E.SOURCE_EXTENSION_COLLECTION);
        if (cred_source != null && !E.util_can_use_collection_as_credential_source (cred_source, source))
            cred_source = null;

        var token_source = cred_source ?? source;
        try {
            return token_source.get_oauth2_access_token_sync (
                cancellable, out out_access_token, out out_expires_in
            );
        } catch (Error e) {
            /* E.OAuth2ServiceError is only in the Vala bindings since EDS 3.60.
             * Ubuntu and other distros may still ship 3.56 — match the quark. */
            if (e.domain.to_string () == "e-oauth2-service-error-quark")
                throw new Camel.ServiceError.CANT_AUTHENTICATE (e.message);

            throw e;
        }
    }

    public override bool authenticate_sync (
        Camel.Service service,
        string? mechanism,
        Cancellable? cancellable = null
    ) throws Error {
        /* Do not chain up: Camel's default method rejects non-SASL
         * mechanisms such as Microsoft365 / Graph. */
        if (mechanism == "none")
            mechanism = null;

        unowned Camel.ServiceAuthType? authtype = null;
        if (mechanism != null)
            authtype = Camel.Sasl.authtype (mechanism);

        if (authtype != null && !authtype.need_password) {
            var result = service.authenticate_sync (mechanism, cancellable);
            if (result == Camel.AuthenticationResult.ACCEPTED)
                return true;

            if (this.registry.get_oauth2_services ().is_oauth2_alias (mechanism))
                return prompt_credentials (service, mechanism, cancellable);

            throw new Camel.ServiceError.CANT_AUTHENTICATE (
                _("%s authentication failed").printf (mechanism)
            );
        }

        try {
            var result = service.authenticate_sync (mechanism, cancellable);
            if (result == Camel.AuthenticationResult.ACCEPTED)
                return true;
        } catch (Error e) {
            if (e is IOError.CANCELLED)
                throw e;

            debug ("Service authenticate for %s (%s): %s", service.get_uid (), mechanism ?? "default", e.message);
        }

        return prompt_credentials (service, mechanism, cancellable);
    }

    private bool prompt_credentials (
        Camel.Service service,
        string? mechanism,
        Cancellable? cancellable
    ) throws Error {
        var source = this.registry.ref_source (service.get_uid ());
        if (source == null) {
            throw new Camel.ServiceError.CANT_AUTHENTICATE (
                _("No data source found for UID “%s”").printf (service.get_uid ())
            );
        }

        this.authenticating_service = service;
        this.authenticating_mechanism = mechanism;

        try {
            var flags = E.CredentialsPrompterPromptFlags.ALLOW_SOURCE_SAVE
                | E.CredentialsPrompterPromptFlags.ALLOW_STORED_CREDENTIALS;
            return this.prompter.loop_prompt_sync (source, flags, try_credentials, cancellable);
        } finally {
            this.authenticating_service = null;
            this.authenticating_mechanism = null;
        }
    }

    private bool try_credentials (
        E.CredentialsPrompter cred_prompter,
        E.Source cred_source,
        E.NamedParameters credentials,
        out bool authenticated,
        Cancellable? cancellable
    ) throws Error {
        authenticated = false;

        var service = this.authenticating_service;
        if (service == null)
            return false;

        string? credential_name = null;
        if (cred_source.has_extension (E.SOURCE_EXTENSION_AUTHENTICATION)) {
            var auth = (E.SourceAuthentication) cred_source.get_extension (E.SOURCE_EXTENSION_AUTHENTICATION);
            credential_name = auth.dup_credential_name ();
            if (credential_name != null && credential_name.length == 0)
                credential_name = null;
        }

        var password = credentials.get (credential_name ?? E.SOURCE_CREDENTIAL_PASSWORD);
        if (password != null)
            service.set_password (password);

        var result = service.authenticate_sync (this.authenticating_mechanism, cancellable);
        authenticated = result == Camel.AuthenticationResult.ACCEPTED;

        if (authenticated) {
            var stored_source = cred_prompter.provider.ref_credentials_source (cred_source);
            if (stored_source != null)
                stored_source.invoke_authenticate_sync (credentials, cancellable);
        }

        return result == Camel.AuthenticationResult.REJECTED;
    }

    public override string get_password (
        Camel.Service service,
        string prompt,
        string item,
        uint32 flags
    ) throws Error {
        debug ("Password prompt for %s (%s, flags=%u): %s", service.get_uid (), item, flags, prompt);
        throw new IOError.NOT_SUPPORTED (
            _("Password prompts are not implemented yet. Add the account in GNOME Online Accounts.")
        );
    }

    public async Camel.Store open_store (Account account, Cancellable? cancellable = null, bool online = true) throws Error {
        if (account.kind == AccountKind.LOCAL) {
            throw new IOError.NOT_SUPPORTED (
                _("This built-in local account is not used. Choose an online account.")
            );
        }

        if (account.source_uid == null) {
            throw new IOError.NOT_FOUND (
                _("This account is not yet available to Evolution Data Server.")
            );
        }

        var source = this.registry.ref_source (account.source_uid);
        if (source == null)
            throw new IOError.NOT_FOUND (_("Mail source “%s” was not found.").printf (account.source_uid));

        var mail_account = (E.SourceMailAccount) source.get_extension (E.SOURCE_EXTENSION_MAIL_ACCOUNT);
        var protocol = mail_account.get_backend_name ();
        if (protocol == null || protocol.length == 0)
            throw new IOError.FAILED (_("The account has no mail backend."));

        var service = ref_service (account.source_uid);
        if (service == null) {
            service = add_service (account.source_uid, protocol, Camel.ProviderType.STORE);
            source.camel_configure_service (service);
        }

        ensure_service_user (service, account, source);

        var offline = service as Camel.OfflineStore;
        if (online) {
            if (offline != null) {
                if (!offline.get_online ())
                    yield offline.set_online (true, Priority.DEFAULT, cancellable);
            } else if (service.get_connection_status () != Camel.ServiceConnectionStatus.CONNECTED) {
                yield service.connect (Priority.DEFAULT, cancellable);
            }
        }

        return (Camel.Store) service;
    }

    public async GenericArray<Folder> list_folders (Account account, Cancellable? cancellable = null, bool refresh = true) throws Error {
        if (account.kind == AccountKind.LOCAL)
            return new GenericArray<Folder> ();

        var go_online = refresh && account.has_mail;
        var store = yield open_store (account, cancellable, go_online);
        var flags = Camel.StoreGetFolderInfoFlags.RECURSIVE
            | Camel.StoreGetFolderInfoFlags.SUBSCRIBED
            | Camel.StoreGetFolderInfoFlags.NO_VIRTUAL;
        if (go_online)
            flags |= Camel.StoreGetFolderInfoFlags.REFRESH;

        var t0 = Utils.sync_tick ();
        if (go_online)
            yield enter_camel (false);
        Camel.FolderInfo? info = null;
        try {
            info = yield store.get_folder_info (
                null,
                flags,
                go_online ? Priority.DEFAULT : Priority.LOW,
                cancellable
            );
        } finally {
            if (go_online)
                leave_camel (false);
        }

        var folders = new GenericArray<Folder> ();
        var roots = nodes_from_info (info);
        reshape_gmail_tree (roots);
        sort_folder_nodes (roots);
        flatten_folder_nodes (roots, 0, folders, false, false);
        Utils.sync_log ("Camel get_folder_info refresh=%s %s → %u folders".printf (
            refresh.to_string (),
            Utils.sync_ms (t0),
            folders.length
        ));
        if (folders.length == 0)
            warning ("Account %s connected but published no folders", account.source_uid);
        return folders;
    }

    private class FolderNode {
        public Folder folder;
        public GenericArray<FolderNode> children = new GenericArray<FolderNode> ();
    }

    private class FlagFlushJob {
        public Account account;
        public Folder folder;
        public GenericArray<string> uids;
        /* True → Camel.Folder.synchronize(expunge=true): purge \Deleted (IMAP
         * Empty Trash / hard-delete). False → flag upload only (SEEN/FLAGGED). */
        public bool expunge;
    }

    /* Graph accepts multi-UID moves; flush starts small and grows toward
     * DEFAULT after clean successes (same for Archive as for Trash/custom). */
    private const uint TRANSFER_CHUNK_DEFAULT = 25;
    private const uint TRANSFER_CHUNK_START = 1;
    private const uint TRANSFER_CHUNK_MIN = 1;
    /* Small destinations (Trash) usually finish in seconds; large ones
     * (Archive / big custom folders) often need longer on Graph. */
    private const uint TRANSFER_CHUNK_TIMEOUT_SECS = 90;
    private const uint TRANSFER_CHUNK_TIMEOUT_HEAVY_SECS = 180;
    private const uint TRANSFER_DEST_PROBE_SECS = 12;

    private class TransferFlushJob {
        public Account account;
        public Folder from;
        public Folder destination;
        public GenericArray<string> uids;
        public GenericArray<Message>? messages;
        public bool delete_original;
        public uint stall_rounds;
        public uint chunk_size;
        /* Non-zero: skip until Utils.sync_tick() passes this (heavy park). */
        public int64 parked_until;
        public uint park_count;
    }

    /* Archive/Junk destinations — used for longer Graph timeout and priority
     * ordering only. Moves are not throttled to one UID or parked on success. */
    private static bool folder_is_parkable_heavy (Folder folder) {
        return folder.is_archive_mailbox || folder.kind == FolderKind.JUNK;
    }

    /* libcamelews / camel-m365 skips post-transfer refresh_info when dest is
     * frozen — without this, Archive moves hang on a full 24k-folder sync. */
    private static void freeze_folders_for_transfer (Camel.Folder source, Camel.Folder dest) {
        source.freeze ();
        dest.freeze ();
    }

    private static void thaw_folders_for_transfer (Camel.Folder source, Camel.Folder dest) {
        dest.thaw ();
        source.thaw ();
    }

    private static bool transfer_job_is_parked (TransferFlushJob job) {
        return job.parked_until > 0 && job.parked_until > Utils.sync_tick ();
    }

    private static GenericArray<FolderNode> nodes_from_info (Camel.FolderInfo? info) {
        var nodes = new GenericArray<FolderNode> ();
        unowned Camel.FolderInfo? cursor = info;
        while (cursor != null) {
            var node = new FolderNode ();
            node.folder = new Folder () {
                name = cursor.display_name ?? cursor.full_name,
                full_name = cursor.full_name,
                unread = cursor.unread,
                total = cursor.total,
                flags = (uint) cursor.flags,
            };
            apply_folder_display_name (node.folder);
            node.children = nodes_from_info (cursor.child);
            nodes.add (node);
            cursor = cursor.next;
        }
        return nodes;
    }

    /**
     * Build the same sidebar tree Camel list_folders produces: nest by `/`,
     * lift Gmail specials to the root, sort by FolderKind.sort_rank, flatten.
     * Used by ImapMailBackend (no Camel FolderInfo).
     */
    public static GenericArray<Folder> folders_from_imap_paths (GenericArray<string> paths) {
        var roots = folder_nodes_from_paths (paths);
        reshape_gmail_tree (roots);
        sort_folder_nodes (roots);
        var folders = new GenericArray<Folder> ();
        flatten_folder_nodes (roots, 0, folders, false, false);
        return folders;
    }

    private static GenericArray<FolderNode> folder_nodes_from_paths (GenericArray<string> paths) {
        var roots = new GenericArray<FolderNode> ();
        var by_full = new HashTable<string, FolderNode> (str_hash, str_equal);

        for (uint i = 0; i < paths.length; i++) {
            var full = paths[i];
            if (full == null || full.length == 0)
                continue;
            ensure_folder_node_path (full, roots, by_full);
        }
        return roots;
    }

    private static FolderNode ensure_folder_node_path (
        string full,
        GenericArray<FolderNode> roots,
        HashTable<string, FolderNode> by_full
    ) {
        var existing = by_full.get (full);
        if (existing != null)
            return existing;

        var slash = full.last_index_of_char ('/');
        FolderNode? parent = null;
        string leaf;
        if (slash < 0) {
            leaf = full;
        } else {
            var parent_path = full.substring (0, slash);
            parent = ensure_folder_node_path (parent_path, roots, by_full);
            leaf = full.substring (slash + 1);
        }

        var node = new FolderNode ();
        node.folder = new Folder () {
            name = leaf,
            full_name = full,
            unread = 0,
            total = 0,
            flags = 0,
            has_children = false,
        };
        apply_folder_display_name (node.folder);
        by_full.set (full, node);

        if (parent != null) {
            parent.folder.has_children = true;
            parent.children.add (node);
        } else {
            roots.add (node);
        }
        return node;
    }

    /* Map well-known folders to the UI locale. Gmail/EDS often ship display
     * names in the account language; cached trees may also freeze an older
     * locale — call this whenever a Folder is shown, not only on Camel list. */
    public static void apply_folder_display_name (Folder folder) {
        switch (folder.kind) {
            case FolderKind.INBOX: {
                var name = folder.name.down ();
                if (name == "inbox" || name == "posta in arrivo" || name == "in arrivo")
                    folder.name = C_("Mail folder", "Inbox");
                break;
            }
            case FolderKind.DRAFTS:
                folder.name = C_("Mail folder", "Drafts");
                break;
            case FolderKind.SENT:
                folder.name = C_("Mail folder", "Sent");
                break;
            case FolderKind.TRASH:
                folder.name = C_("Mail folder", "Trash");
                break;
            case FolderKind.JUNK:
                folder.name = C_("Mail folder", "Junk");
                break;
            case FolderKind.ALL:
                folder.name = C_("Mail folder", "All Mail");
                break;
            case FolderKind.STARRED:
                folder.name = C_("Mail folder", "Starred");
                break;
            case FolderKind.IMPORTANT:
                folder.name = C_("Mail folder", "Important");
                break;
            case FolderKind.ARCHIVE:
                folder.name = C_("Mail folder", "Archive");
                break;
            case FolderKind.OUTBOX:
                folder.name = C_("Mail folder", "Outbox");
                break;
            default:
                break;
        }
    }

    private static bool gmail_is_root_special (Folder folder) {
        switch (folder.kind) {
            case FolderKind.INBOX:
            case FolderKind.DRAFTS:
            case FolderKind.SENT:
            case FolderKind.TRASH:
            case FolderKind.JUNK:
            case FolderKind.ARCHIVE:
            case FolderKind.ALL:
                return true;
            default:
                return false;
        }
    }

    private static void reshape_gmail_tree (GenericArray<FolderNode> roots) {
        FolderNode? ns = null;
        for (uint i = 0; i < roots.length; i++) {
            if (roots[i].folder.is_gmail_namespace) {
                ns = roots[i];
                break;
            }
        }
        if (ns == null) {
            for (uint i = 0; i < roots.length; i++)
                reshape_gmail_tree (roots[i].children);
            return;
        }

        var kept = new GenericArray<FolderNode> ();
        for (uint i = 0; i < ns.children.length; i++) {
            var child = ns.children[i];
            if (!gmail_is_root_special (child.folder)) {
                kept.add (child);
                continue;
            }
            if (!root_has_kind (roots, child.folder.kind))
                roots.add (child);
        }
        ns.children = kept;

        var top = new GenericArray<FolderNode> ();
        for (uint i = 0; i < roots.length; i++) {
            var node = roots[i];
            if (node == ns || gmail_is_root_special (node.folder))
                top.add (node);
            else
                ns.children.add (node);
        }
        if (roots.length > 0)
            roots.remove_range (0, roots.length);
        for (uint i = 0; i < top.length; i++)
            roots.add (top[i]);
    }

    private static bool root_has_kind (GenericArray<FolderNode> roots, FolderKind kind) {
        for (uint i = 0; i < roots.length; i++) {
            if (roots[i].folder.kind == kind)
                return true;
        }
        return false;
    }

    private static void sort_folder_nodes (GenericArray<FolderNode> nodes) {
        for (uint i = 1; i < nodes.length; i++) {
            var key = nodes[i];
            uint j = i;
            while (j > 0 && folder_node_compare (nodes[j - 1], key) > 0) {
                nodes[j] = nodes[j - 1];
                j--;
            }
            nodes[j] = key;
        }

        for (uint i = 0; i < nodes.length; i++)
            sort_folder_nodes (nodes[i].children);
    }

    private static int folder_node_compare (FolderNode a, FolderNode b) {
        int rank = a.folder.sort_rank - b.folder.sort_rank;
        if (rank != 0)
            return rank;

        return a.folder.name.collate (b.folder.name);
    }

    private static bool folder_is_heavy_root (Folder folder) {
        switch (folder.kind) {
            case FolderKind.ARCHIVE:
            case FolderKind.ALL:
            case FolderKind.JUNK:
            case FolderKind.TRASH:
            case FolderKind.SENT:
            case FolderKind.DRAFTS:
            case FolderKind.OUTBOX:
                return true;
            default:
                return false;
        }
    }

    private static void flatten_folder_nodes (
        GenericArray<FolderNode> nodes,
        uint indent,
        GenericArray<Folder> folders,
        bool under_inbox,
        bool under_heavy
    ) {
        for (uint i = 0; i < nodes.length; i++) {
            var node = nodes[i];
            var in_tree = under_inbox || node.folder.kind == FolderKind.INBOX;
            var heavy_branch = under_heavy || folder_is_heavy_root (node.folder);
            if (node.folder.hidden) {
                flatten_folder_nodes (node.children, indent, folders, in_tree, heavy_branch);
                continue;
            }

            node.folder.indent = indent;
            node.folder.watch_new_mail = !heavy_branch && !node.folder.is_gmail_namespace;
            folders.add (node.folder);
            flatten_folder_nodes (node.children, indent + 1, folders, in_tree, heavy_branch);
        }
    }

    /* Get-only for MailBackend; assignments use the private fields. */
    public bool last_list_refresh_incomplete {
        get { return this._last_list_refresh_incomplete; }
    }
    public bool last_list_refresh_failed {
        get { return this._last_list_refresh_failed; }
    }
    public bool last_list_refresh_rewound {
        get { return this._last_list_refresh_rewound; }
    }
    public bool last_list_refresh_completed {
        get { return this._last_list_refresh_completed; }
    }
    /* Finished walk and Camel’s UID summary was already near Letter’s list —
     * safe to accept a catastrophic shrink in the window cache. */
    public bool last_list_refresh_authoritative {
        get { return this._last_list_refresh_authoritative; }
    }

    private bool _last_list_refresh_incomplete;
    private bool _last_list_refresh_failed;
    private bool _last_list_refresh_rewound;
    private bool _last_list_refresh_completed;
    private bool _last_list_refresh_authoritative;
}
