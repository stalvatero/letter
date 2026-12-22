public class Mail.Application : Adw.Application {
    public AccountStore accounts { get; private set; }
    public ContactStore contacts { get; private set; }
    public CalendarStore calendars { get; private set; }
    public Notifier notifier { get; private set; }
    public OutboxStore? outbox { get; set; }
    public bool shutting_down { get; private set; }

    private Settings settings;
    private bool quit_in_progress;
    private WelcomeDialog? welcome;
    private SetupWindow? setup_window;
    private uint welcome_idle;
    private bool activate_pending;
    private bool checking_updates;
    private bool idle_update_checked;
    private uint idle_update_source;
    private string? update_latest;
    private string? update_url;
    /* Quiet idle check found a newer release — windows show menu badges. */
    public bool update_available { get; private set; }
    /* Microsoft Graph scope upgrade — at most one prompt per account per session. */
    private HashTable<string, bool> graph_reconsent_prompted =
        new HashTable<string, bool> (str_hash, str_equal);
    private bool graph_reconsent_running;

    private const ActionEntry[] ACTION_ENTRIES = {
        { "quit", on_quit },
        { "about", on_about },
        { "welcome", on_welcome },
        { "preferences", on_preferences },
        { "shortcuts", on_shortcuts },
        { "check-updates", on_check_updates },
        { "refresh", on_refresh },
        { "new-message", on_new_message },
        { "online-accounts", on_online_accounts },
        { "add-mail-account", on_add_mail_account },
        { "open-calendar", on_open_calendar },
        { "show-calendar", on_show_calendar },
        { "open-contacts", on_open_contacts },
        { "notification-open", on_notification_open, "s" },
        { "notification-archive", on_notification_archive, "s" },
        { "notification-delete", on_notification_delete, "s" },
        { "event-view", on_event_view, "s" },
        { "event-snooze", on_event_snooze, "s" },
    };

    public Application () {
        Object (
            application_id: Config.APP_ID,
            resource_base_path: Config.RESOURCE_PATH,
            flags: ApplicationFlags.HANDLES_OPEN | ApplicationFlags.HANDLES_COMMAND_LINE
        );
    }

    construct {
        this.settings = new Settings (Config.APP_ID);
        this.accounts = new AccountStore (this.settings);
        this.contacts = new ContactStore ();
        this.calendars = new CalendarStore ();
        this.notifier = new Notifier ();
        this.notifier.activated.connect ((kind, token) => {
            handle_notification (kind, new Variant.string (token));
        });
        this.notifier.fallback.connect (on_notification_fallback);
        this.notifier.event_activated.connect ((kind, token) => handle_event_notification (kind, token));
        this.notifier.event_fallback.connect (on_event_fallback);

        OptionEntry[] options = {
            { "new-message", '\0', OptionFlags.NONE, OptionArg.NONE, null, _("Compose a new message"), null },
            { null }
        };
        add_main_option_entries (options);
    }

    /* WebKitGTK aborts when a surface enters or leaves a NULL monitor: it
     * adds the pointer to a hash set that refuses NULL. GTK emits that on
     * Wayland when an output goes away and comes back — screen lock, monitor
     * power saving, docking. Letter crashed this way during a pause, with an
     * unsaved message open. Our handler is connected at realize, before
     * WebKit's, and stops the emission for NULL monitors only. */
    private void guard_monitor_signals (Gtk.Window window) {
        ((Gtk.Widget) window).realize.connect (() => {
            var surface = window.get_surface ();
            if (surface == null)
                return;
            /* Plain C callbacks: a Vala lambda would assert the non-null
             * monitor argument and return before stopping the emission. */
            GLib.Signal.connect (surface, "enter-monitor", (GLib.Callback) stop_null_monitor_enter, null);
            GLib.Signal.connect (surface, "leave-monitor", (GLib.Callback) stop_null_monitor_leave, null);
        });
    }

    private static void stop_null_monitor_enter (Gdk.Surface surface, Gdk.Monitor? monitor, void* data) {
        if (monitor == null)
            GLib.Signal.stop_emission_by_name (surface, "enter-monitor");
    }

    private static void stop_null_monitor_leave (Gdk.Surface surface, Gdk.Monitor? monitor, void* data) {
        if (monitor == null)
            GLib.Signal.stop_emission_by_name (surface, "leave-monitor");
    }

    public override void startup () {
        /* Camel and EDS stay off this path. They block the main thread for
         * seconds; the window maps first and ensure_camel_types() runs after
         * the first frame, when GOA or a Camel session is actually needed. */
        base.startup ();

        /* Letter chrome symbolics (GResource) — reliable on KDE/Cinnamon/Flatpak
         * where hicolor/actions is not indexed like Adwaita. */
        var display = Gdk.Display.get_default ();
        if (display != null) {
            Gtk.IconTheme.get_for_display (display).add_resource_path (
                "/io/github/stalvatero/Letter/icons"
            );
        }

        /* Every window (main, compose, event editor…) may hold a WebKit view. */
        this.window_added.connect (guard_monitor_signals);

        Utils.bind_app_settings (this.settings);
        Utils.migrate_legacy_app_dirs ();
        Utils.prune_temp_files ();
        migrate_settings_from_mail ();
        migrate_welcome_tour_version ();
        normalize_body_cache_days ();
        this.accounts.changed.connect (on_accounts_changed);
        this.accounts.changed.connect (on_accounts_changed_ui);
        /* Identity JSON only. GOA/EDS starts after the first painted frame. */
        this.accounts.prepare_identity ();
        Environment.set_application_name (Utils.app_display_name ());
        Gtk.Window.set_default_icon_name (Config.APP_ID);

        add_action_entries (ACTION_ENTRIES, this);
        this.notifier.start.begin ();
        set_accels_for_action ("app.quit", { "<Ctrl>q" });
        set_accels_for_action ("app.preferences", { "<Ctrl>comma" });
        set_accels_for_action ("win.refresh", { "F5" });
        set_accels_for_action ("win.search", { "<Ctrl>f" });
        set_accels_for_action ("win.compose", { "<Ctrl>n" });
        set_accels_for_action ("win.reply", { "<Ctrl>r" });
        set_accels_for_action ("win.reply-all", { "<Ctrl><Shift>r" });
        set_accels_for_action ("win.mark-unread", { "<Ctrl>u" });
        set_accels_for_action ("win.bookmark", { "<Ctrl><Shift>b" });
        set_accels_for_action ("win.delete", { "Delete", "<Ctrl>d" });
        set_accels_for_action ("win.undo", { "<Ctrl>z" });
        set_accels_for_action ("win.print", { "<Ctrl>p" });
        set_accels_for_action ("win.fullscreen", { "F11" });
        set_accels_for_action ("app.shortcuts", { "<Ctrl>question", "F1" });
        bind_color_scheme ();
    }

    private void migrate_settings_from_mail () {
        if (this.settings.get_boolean ("settings-migrated"))
            return;

        string[] keys = {
            "window-width",
            "window-height",
            "window-maximized",
            "show-folder-sidebar",
            "folder-pane-width",
            "last-account-uid",
            "collapsed-folders",
            "color-scheme",
            "reader-zoom",
            "reading-pane",
            "message-pane-width",
            "compose-width",
            "compose-height",
            "trusted-senders",
            "sync-interval",
            "body-cache-days",
            "mark-as-read",
            "conversation-view",
            "notifications",
            "notification-sound",
            "notification-sound-aggregate",
            "last-download-folder",
            "compose-signatures",
            "compose-signature-name",
            "account-signatures",
            "account-signature-choice",
            "signatures-migrated",
            "welcome-shown",
            "welcome-tour-version",
        };

        string old_app_id = Config.PROFILE == "development"
            ? "io.github.stalvatero.Mail.Devel"
            : "io.github.stalvatero.Mail";

        /* g_settings_get_value() calls g_error() — and abort() — when the
         * schema is missing or the key is not in it. Vala catch cannot stop
         * that. welcome-tour-version exists only on the Letter schema. */
        var source = SettingsSchemaSource.get_default ();
        SettingsSchema? from_schema = null;
        if (source != null)
            from_schema = source.lookup (old_app_id, true);
        SettingsSchema? to_schema = this.settings.settings_schema;
        if (from_schema != null && to_schema != null) {
            var old = new Settings (old_app_id);
            for (uint i = 0; i < keys.length; i++) {
                var key = keys[i];
                if (!from_schema.has_key (key) || !to_schema.has_key (key))
                    continue;
                this.settings.set_value (key, old.get_value (key));
            }
        }

        this.settings.set_boolean ("settings-migrated", true);
        this.settings.apply ();
    }

    private void normalize_body_cache_days () {
        var days = this.settings.get_int ("body-cache-days");
        if (days == 0 || days == 60 || days == 180 || days == 365)
            return;

        int next;
        if (days < 90)
            next = 60;
        else if (days < 270)
            next = 180;
        else
            next = 365;

        this.settings.set_int ("body-cache-days", next);
        this.settings.apply ();
    }

    public override void activate () {
        present_for_accounts.begin ();
    }

    public bool has_mail_accounts () {
        return this.accounts.has_mail_accounts ();
    }

    private async void present_for_accounts () {
        if (this.activate_pending)
            return;
        this.activate_pending = true;
        hold ();
        try {
            /* Letter Identity is already in the store. Paint that mailbox now.
             * GOA/EDS starts only after the first frame. */
            if (this.accounts.identity_ready && this.accounts.has_mail_accounts ()) {
                show_window_for_accounts ();
                if (!this.accounts.loaded)
                    continue_account_load_after_first_frame ();
                if (!this.accounts.loaded)
                    return;
            }
            if (!this.accounts.loaded) {
                yield this.accounts.load ();
                finish_account_load ();
            }
            show_window_for_accounts ();
        } finally {
            this.activate_pending = false;
            release ();
        }
    }

    /** EDS/Camel run on the idle after the first frame, so the cached
     *  mailbox is on screen before that work blocks the main thread. */
    private bool account_load_started;

    private void continue_account_load_after_first_frame () {
        var window = main_window ();
        if (window == null) {
            Idle.add (() => {
                start_remaining_account_load ();
                return Source.REMOVE;
            });
            return;
        }
        window.add_tick_callback (() => {
            Idle.add (() => {
                start_remaining_account_load ();
                return Source.REMOVE;
            });
            return Source.REMOVE;
        });
    }

    private void start_remaining_account_load () {
        if (this.account_load_started || this.accounts.loaded)
            return;
        this.account_load_started = true;
        this.accounts.load.begin ((obj, res) => {
            this.accounts.load.end (res);
            finish_account_load ();
        });
    }

    private void finish_account_load () {
        switch_goa_accounts_to_engine.begin ();
        warn_exchange_ending.begin ();
        /* Drop Sent-harvested addresses that already live in rubriche. */
        this.contacts.refresh_book_email_index.begin ();
    }

    /**
     * Online Accounts is only the sign-in: every Google, Microsoft 365 and
     * IMAP account of it runs on Letter's engine. Accounts Letter 1.x ran
     * through Camel switch here, keeping their id, and the mail Camel already
     * downloaded is reused instead of fetched again.
     */
    private bool goa_switch_running;
    private bool goa_switch_again;

    private async void switch_goa_accounts_to_engine () {
        if (!this.accounts.using_goa)
            return;
        if (this.goa_switch_running) {
            this.goa_switch_again = true;
            return;
        }
        this.goa_switch_running = true;
        watch_goa_accounts.begin ();
        do {
            this.goa_switch_again = false;
            yield remove_goa_accounts_gone ();
            if (yield link_goa_accounts ()) {
                /* Let the window rebuild on the new engine first. */
                Timeout.add_seconds (3, switch_goa_accounts_to_engine.callback);
                yield;
            }
            yield import_camel_caches ();
            yield refine_account_names ();
        } while (this.goa_switch_again);
        this.goa_switch_running = false;
    }

    private bool names_refined;

    /* Once per run: labels and sender names that are just the address. */
    private async void refine_account_names () {
        if (this.names_refined)
            return;
        this.names_refined = true;
        var changed = false;
        SourceFunc callback = refine_account_names.callback;
        new Thread<void*> ("letter-account-names", () => {
            changed = IdentityGoa.refine_all_names_sync ();
            Idle.add ((owned) callback);
            return null;
        });
        yield;
        if (changed)
            this.accounts.reload_identity ();
    }

    /* Online Accounts changes while Letter runs: an account added, removed,
     * or its mail turned on or off there. */
    private Goa.Client? goa_watch;
    private uint goa_watch_source;

    private async void watch_goa_accounts () {
        if (this.goa_watch != null)
            return;
        try {
            this.goa_watch = yield new Goa.Client (null);
        } catch (Error e) {
            debug ("GOA watch: %s", e.message);
            return;
        }
        this.goa_watch.account_added.connect (() => goa_accounts_changed ());
        this.goa_watch.account_removed.connect (() => goa_accounts_changed ());
        this.goa_watch.account_changed.connect (() => goa_accounts_changed ());
    }

    /** An add dialog closed: link what it left in Online Accounts. */
    public void relink_goa_accounts () {
        if (this.accounts.using_goa)
            goa_accounts_changed ();
    }

    private void goa_accounts_changed () {
        if (this.goa_watch_source != 0)
            Source.remove (this.goa_watch_source);
        this.goa_watch_source = Timeout.add_seconds (2, () => {
            this.goa_watch_source = 0;
            switch_goa_accounts_to_engine.begin ();
            return Source.REMOVE;
        });
    }

    /**
     * The user removed an account in Online Accounts, or turned its mail off
     * there: Letter follows and removes it, local mail included.
     */
    private async void remove_goa_accounts_gone () {
        IdentityCatalog catalog;
        try {
            catalog = IdentityCatalog.load ();
        } catch (Error e) {
            return;
        }
        var ids = new GenericArray<string> ();
        for (uint i = 0; i < catalog.accounts.length; i++) {
            var acc = catalog.accounts[i];
            if (acc.uses_goa () && acc.goa_id != null && acc.goa_id.length > 0)
                ids.add (acc.goa_id);
        }
        if (ids.length == 0)
            return;
        var gone = yield IdentityGoa.gone_accounts (ids);
        if (gone == null || gone.length == 0)
            return;
        var removed = new GenericArray<string> ();
        for (uint i = 0; i < catalog.accounts.length; i++) {
            var acc = catalog.accounts[i];
            if (!acc.uses_goa () || acc.goa_id == null)
                continue;
            var is_gone = false;
            for (uint g = 0; g < gone.length; g++)
                is_gone = is_gone || gone[g] == acc.goa_id;
            if (!is_gone)
                continue;
            try {
                IdentityCatalog.remove_account (acc.id, true);
                removed.add (acc.email);
                message ("GOA: %s account %s left Online Accounts — removed from Letter", acc.kind ?? "", acc.goa_id);
            } catch (Error e) {
                warning ("GOA: could not remove %s: %s", acc.goa_id, e.message);
            }
        }
        if (removed.length == 0)
            return;
        foreach (var w in get_windows ()) {
            var mail = w as Window;
            mail?.release_mail_backend ();
        }
        this.accounts.reload_identity ();
        foreach (var w in get_windows ()) {
            var mail = w as Window;
            mail?.on_accounts_changed_public ();
        }
        on_identity_account_removed ();
        for (uint i = 0; i < removed.length; i++)
            show_mail_toast (_("“%s” was removed from Online Accounts, so Letter removed it too").printf (removed[i]));
    }

    private async bool link_goa_accounts () {
        var found = yield IdentityGoa.list_mail_accounts ();
        message ("GOA engine switch: %u mail account(s) in Online Accounts", found.length);
        if (found.length == 0)
            return false;
        IdentityCatalog catalog;
        try {
            catalog = IdentityCatalog.load ();
        } catch (Error e) {
            warning ("GOA engine switch: %s", e.message);
            return false;
        }
        var pending = new GenericArray<IdentityGoa.GoogleAccount> ();
        for (uint i = 0; i < found.length; i++) {
            var known = catalog.find_by_email (found[i].email) != null;
            var removed = IdentityGoa.removed_from_letter (found[i].goa_id);
            message ("GOA engine switch: %s account %s — %s", found[i].provider_type, found[i].goa_id,
                known ? "already on Letter’s engine" : removed ? "removed from Letter" : "to switch");
            /* Letter's add dialog links the accounts it adds itself, with
             * what the user chose to use them for. */
            if (!known && !removed && IdentityGoa.choosing == 0)
                pending.add (found[i]);
        }
        if (pending.length == 0)
            return false;

        /* Changes queued on Letter's engine go out first; Letter 1.x's own
         * queue is sent by the import below. */
        var window = main_window ();
        if (window != null && !(yield window.flush_before_engine_switch ())) {
            message ("GOA engine switch: changes still pending, next launch");
            return false;
        }

        var linked = 0;
        var linked_ids = new GenericArray<string> ();
        var to_import = new GenericArray<IdentityAccount> ();
        var import_from = new GenericArray<string> ();
        for (uint i = 0; i < pending.length; i++) {
            var source_uid = this.accounts.camel_mail_source (pending[i].goa_id);
            try {
                var acc = IdentityGoa.link_account (pending[i], source_uid);
                linked++;
                if (source_uid != null)
                    linked_ids.add (acc.id);
                if (source_uid != null && CamelMigration.has_cache (source_uid)) {
                    to_import.add (acc);
                    import_from.add (source_uid);
                }
                message ("GOA engine switch: %s account %s now on Letter’s engine (id %s, Camel source %s)",
                    pending[i].provider_type, pending[i].goa_id, acc.id, source_uid ?? "none");
                /* Camel's Microsoft 365 header lists are keyed by folder
                 * path, the engine's by Graph id: they would never be read. */
                if (source_uid != null && pending[i].provider_type == "ms_graph")
                    MailCache.delete_header_list_cache (source_uid);
            } catch (Error e) {
                message ("GOA engine switch %s account %s: %s", pending[i].provider_type, pending[i].goa_id, e.message);
            }
        }
        if (linked == 0)
            return false;

        /* Move the mail Camel downloaded before the engine starts on these
         * accounts, or it would fetch it all again. Camel keeps serving them
         * meanwhile. */
        uint kept = 0;
        var imported = new GenericArray<string> ();
        Adw.Toast? progress = null;
        uint progress_source = 0;
        if (to_import.length > 0) {
            CamelMigration.progress_reset ();
            var title = _("Moving downloaded mail to Letter’s engine…");
            progress = main_window ()?.show_lasting_toast (title);
            progress_source = Timeout.add_seconds (1, () => {
                var total = AtomicInt.get (ref CamelMigration.progress_total);
                if (progress != null && total > 0) {
                    var done = int.min (AtomicInt.get (ref CamelMigration.progress_done), total);
                    /* Translators: progress of the mail move, e.g. “… 1200 of 30000” */
                    progress.title = Markup.escape_text (_("%s %d of %d").printf (title, done, total));
                }
                return Source.CONTINUE;
            });
        }
        for (uint i = 0; i < to_import.length; i++) {
            var acc = to_import[i];
            var camel_uid = import_from[i];
            uint moved = 0;
            Error? failure = null;
            SourceFunc callback = link_goa_accounts.callback;
            new Thread<void*> ("letter-camel-import", () => {
                try {
                    moved = acc.to_account ().backend_name == "letter-graph"
                        ? GraphMailBackend.import_camel_cache_for (acc, camel_uid)
                        : ImapMailBackend.import_camel_cache_for (acc, camel_uid);
                } catch (Error e) {
                    failure = e;
                }
                Idle.add (() => {
                    callback ();
                    return Source.REMOVE;
                });
                return null;
            });
            yield;
            if (failure != null) {
                warning ("Camel import %s: %s (retried after the switch)", camel_uid, failure.message);
                continue;
            }
            message ("Camel import: %u messages reused from Camel source %s", moved, camel_uid);
            kept += moved;
            imported.add (camel_uid);
        }
        if (progress_source != 0)
            Source.remove (progress_source);
        progress?.dismiss ();

        foreach (var w in get_windows ()) {
            var mail = w as Window;
            mail?.release_mail_backend ();
        }
        this.accounts.reload_identity ();
        foreach (var w in get_windows ()) {
            var mail = w as Window;
            mail?.on_accounts_changed_public ();
        }
        for (uint i = 0; i < imported.length; i++) {
            CamelMigration.delete_tree (CamelMigration.cache_dir (imported[i]));
            CamelMigration.delete_tree (CamelMigration.data_dir (imported[i]));
        }
        if (kept > 0)
            show_mail_toast (ngettext (
                "%u downloaded message moved to Letter’s engine",
                "%u downloaded messages moved to Letter’s engine", kept).printf (kept));
        /* Letter 1.x accounts only: a new one has no mail to wait for. Queued
         * after the toast above. */
        main_window ()?.wait_for_first_mail (linked_ids);
        return true;
    }

    private bool camel_import_running = false;

    /**
     * Every Online Accounts account on Letter's engine whose EDS mail source
     * still has a Camel cache: move that mail into the engine, then delete
     * the cache. Recomputed at each launch, so a failed run (offline…) or an
     * account switched by an earlier build is picked up again.
     */
    private async void import_camel_caches () {
        if (this.camel_import_running)
            return;
        var backend = main_window ()?.routing_backend;
        if (backend == null) {
            message ("Camel import: no Letter engine running yet");
            return;
        }
        this.camel_import_running = true;
        uint kept = 0;
        for (uint i = 0; i < this.accounts.items.get_n_items (); i++) {
            var account = this.accounts.items.get_item (i) as Account;
            if (account == null || account.goa_id == null)
                continue;
            if (account.backend_name != "letter-imap" && account.backend_name != "letter-graph")
                continue;
            var camel_uid = this.accounts.camel_mail_source (account.goa_id);
            if (camel_uid == null || !CamelMigration.has_cache (camel_uid)) {
                message ("Camel import: %s — %s", account.goa_id,
                    camel_uid == null ? "no Evolution mail source" : "no Camel cache left (%s)".printf (camel_uid));
                continue;
            }
            var dir = CamelMigration.cache_dir (camel_uid);
            message ("Camel import: %s from Camel source %s into %s", account.backend_name, camel_uid, account.uid);
            uint moved = 0;
            Error? failure = null;
            SourceFunc callback = import_camel_caches.callback;
            new Thread<void*> ("letter-camel-import", () => {
                try {
                    moved = backend.import_camel_cache_sync (account, dir, camel_uid, null);
                } catch (Error e) {
                    failure = e;
                }
                Idle.add (() => {
                    callback ();
                    return Source.REMOVE;
                });
                return null;
            });
            yield;
            if (failure != null) {
                warning ("Camel import %s: %s (retried next launch)", camel_uid, failure.message);
                continue;
            }
            message ("Camel import: %u messages reused, Camel cache %s deleted", moved, camel_uid);
            kept += moved;
            CamelMigration.delete_tree (dir);
            CamelMigration.delete_tree (CamelMigration.data_dir (camel_uid));
            if (camel_uid != account.uid)
                MailCache.delete_header_list_cache (camel_uid);
        }
        this.camel_import_running = false;
        /* Letter 1.x's queued moves went out with each import. */
        if (!CamelMigration.any_cache ())
            CamelMigration.drop_pending_registry ();
        if (kept > 0)
            show_mail_toast (ngettext (
                "%u downloaded message moved to Letter’s engine",
                "%u downloaded messages moved to Letter’s engine", kept).printf (kept));
    }

    public const string EXCHANGE_ISSUES_URL = "https://github.com/stalvatero/letter/issues";

    /**
     * Exchange (EWS) accounts of Online Accounts: Letter's engine has no EWS,
     * and Microsoft turns EWS off in Exchange Online (Oct 2026 – Apr 2027).
     * Say once per account what to do instead.
     */
    private async void warn_exchange_ending () {
        if (!this.accounts.using_goa)
            return;
        var found = yield IdentityGoa.list_mail_accounts (null, { "exchange" });
        var told = this.settings.get_strv ("exchange-ending-told");
        var fresh = new GenericArray<IdentityGoa.GoogleAccount> ();
        string[] now_told = told;
        for (uint i = 0; i < found.length; i++) {
            if (found[i].goa_id in told)
                continue;
            fresh.add (found[i]);
            now_told += found[i].goa_id;
        }
        if (fresh.length == 0)
            return;
        Gtk.Window? parent = get_active_window ();
        if (parent == null)
            parent = main_window ();
        if (parent == null)
            return;
        this.settings.set_strv ("exchange-ending-told", now_told);
        var addresses = new StringBuilder ();
        for (uint i = 0; i < fresh.length; i++)
            addresses.append ("\n• %s".printf (fresh[i].email));
        var dialog = new Adw.AlertDialog (
            _("Exchange Is No Longer Supported"),
            _("Letter does not read the mail of these Exchange accounts:%s\n\nLetter now runs every account on its own engine, which does not speak Exchange (EWS); Microsoft is also switching EWS off in Exchange Online.\n\n• Exchange Online (work or school Microsoft 365): add the account again as Microsoft 365. Mail, calendars and contacts then work in Letter.\n• Your organization’s Exchange server: add it as IMAP if the server allows it, or open an issue on Letter’s project page.")
                .printf (addresses.str)
        );
        dialog.add_response ("issue", _("Open an Issue"));
        dialog.add_response ("later", _("Later"));
        dialog.add_response ("microsoft", _("Add as Microsoft 365"));
        dialog.set_response_appearance ("microsoft", Adw.ResponseAppearance.SUGGESTED);
        dialog.default_response = "microsoft";
        dialog.close_response = "later";
        var response = yield dialog.choose (parent, null);
        if (response == "issue")
            new Gtk.UriLauncher (EXCHANGE_ISSUES_URL).launch.begin (parent, null);
        else if (response == "microsoft")
            on_add_mail_account ();
    }

    /** After Preferences removes an Identity account (may open SetupWindow). */
    /**
     * Turn a Letter account's mail, calendars or contacts on or off. Off
     * asks first, then deletes Letter's copy on this computer (the server
     * keeps everything); on syncs it again from the server.
     *
     * @return whether the change was made
     */
    public async bool set_account_service (string account_id, AccountService service, bool on,
                                          Gtk.Widget? parent) {
        IdentityCatalog catalog;
        try {
            catalog = IdentityCatalog.load ();
        } catch (Error e) {
            warning ("Account services: %s", e.message);
            return false;
        }
        IdentityAccount? acc = null;
        for (uint i = 0; i < catalog.accounts.length; i++) {
            if (catalog.accounts[i].id == account_id)
                acc = catalog.accounts[i];
        }
        if (acc == null)
            return false;

        if (!on) {
            var name = acc.display_name ?? acc.email ?? "";
            string title, body;
            switch (service) {
            case AccountService.MAIL:
                title = _("Turn Off Mail?");
                body = _("Letter stops syncing the mail of “%s” and deletes its copy on this computer (%s). The mail stays on the server.")
                    .printf (name, format_size (IdentityCatalog.local_library_bytes (account_id)));
                break;
            case AccountService.CALENDAR:
                title = _("Turn Off Calendars?");
                body = _("Letter stops syncing the calendars of “%s” and deletes its copy of them on this computer. They stay on the server; changes not sent yet are lost.").printf (name);
                break;
            default:
                title = _("Turn Off Contacts?");
                body = _("Letter stops syncing the contacts of “%s” and deletes its copy of them on this computer. They stay on the server; changes not sent yet are lost.").printf (name);
                break;
            }
            var dialog = new Adw.AlertDialog (title, body);
            dialog.add_response ("cancel", _("Cancel"));
            dialog.add_response ("off", _("Turn Off"));
            dialog.set_response_appearance ("off", Adw.ResponseAppearance.DESTRUCTIVE);
            dialog.default_response = "cancel";
            dialog.close_response = "cancel";
            if ((yield dialog.choose (parent, null)) != "off")
                return false;
            /* Moves and flags still on their way go out first. */
            if (service == AccountService.MAIL) {
                var window = main_window ();
                if (window != null && !(yield window.flush_before_engine_switch ())) {
                    var wait = new Adw.AlertDialog (_("Mail Not Turned Off"),
                        _("Some changes to this mail have not reached the server yet. Try again when Letter is online."));
                    wait.add_response ("ok", _("OK"));
                    wait.present (parent);
                    return false;
                }
            }
        }

        switch (service) {
        case AccountService.MAIL:
            acc.use_mail = on;
            break;
        case AccountService.CALENDAR:
            acc.use_calendar = on;
            break;
        default:
            acc.use_contacts = on;
            break;
        }
        try {
            catalog.save ();
        } catch (Error e) {
            warning ("Account services: %s", e.message);
            return false;
        }

        if (service == AccountService.MAIL) {
            foreach (var w in get_windows ())
                (w as Window)?.release_mail_backend ();
            if (!on)
                IdentityCatalog.wipe_local_library_files (account_id);
        }
        this.accounts.reload_identity ();
        foreach (var w in get_windows ()) {
            var mail = w as Window;
            if (mail == null)
                continue;
            mail.on_accounts_changed_public ();
            if (!on)
                mail.forget_account_service (account_id, service);
        }
        message ("Account %s: %s %s in Letter", account_id,
            service == AccountService.MAIL ? "mail" : service == AccountService.CALENDAR ? "calendars" : "contacts",
            on ? "on" : "off");
        return true;
    }

    public void on_identity_account_removed () {
        show_window_for_accounts ();
    }

    /** After main window is up: offer in-place Graph scope re-consent if needed. */
    private void queue_microsoft_graph_reconsent () {
        if (!IdentityOAuth.microsoft_mail_uses_graph ())
            return;
        Idle.add (() => {
            present_microsoft_graph_reconsent.begin ();
            return Source.REMOVE;
        });
    }

    private async void present_microsoft_graph_reconsent () {
        if (this.graph_reconsent_running)
            return;
        if (!IdentityOAuth.microsoft_mail_uses_graph ())
            return;

        IdentityCatalog catalog;
        try {
            catalog = IdentityCatalog.load ();
        } catch (Error e) {
            warning ("Graph re-consent catalog: %s", e.message);
            return;
        }

        Gtk.Window? parent = get_active_window ();
        if (parent == null)
            parent = main_window ();

        this.graph_reconsent_running = true;
        try {
            var needing = new GenericArray<IdentityAccount> ();
            for (uint i = 0; i < catalog.accounts.length; i++) {
                var acc = catalog.accounts[i];
                if (!acc.enabled)
                    continue;
                if (!IdentityOAuth.graph_scopes_need_reconsent (acc))
                    continue;
                if (this.graph_reconsent_prompted.contains (acc.id))
                    continue;
                this.graph_reconsent_prompted.set (acc.id, true);
                needing.add (acc);
            }
            if (needing.length == 0)
                return;

            var updated = yield IdentityMicrosoftReconsent.prompt_and_reconsent_all (
                parent, needing
            );
            if (updated > 0) {
                show_mail_toast (_("Microsoft permissions updated"));
                this.accounts.reload_identity ();
            }
        } finally {
            this.graph_reconsent_running = false;
        }
    }

    private void show_window_for_accounts () {
        if (this.accounts.has_mail_accounts ()) {
            /* Versioned welcome runs as its own window so the mail shell is
             * not visible underneath — chrome icons freeze after the tour. */
            if (needs_welcome_tour ()) {
                cancel_welcome ();
                var main = main_window ();
                if (main != null)
                    main.visible = false;
                present_setup_tour_window ();
                return;
            }

            Utils.freeze_chrome_icons ();
            /* Present main first so destroying SetupWindow is never the last
             * window — otherwise Gtk.Application quits immediately. */
            var window = main_window ();
            if (window == null)
                window = new Window (this);
            window.visible = true;
            window.present ();
            dismiss_setup_window ();
            window.apply_chrome_icons ();
            schedule_idle_update_check ();
            queue_microsoft_graph_reconsent ();
            return;
        }

        cancel_welcome ();

        /* No mail yet: keep the empty three-pane shell closed. */
        var main = main_window ();
        if (main != null)
            main.visible = false;

        present_setup_tour_window ();
    }

    private void present_setup_tour_window () {
        if (this.setup_window == null) {
            this.setup_window = new SetupWindow (this);
            this.setup_window.tour_finished.connect (on_setup_tour_finished);
            this.setup_window.close_request.connect (() => {
                this.setup_window = null;
                return false;
            });
        }
        this.setup_window.present ();
    }

    private void on_setup_tour_finished () {
        mark_welcome_tour_complete ();
        Utils.freeze_chrome_icons ();
        finish_setup_tour.begin ();
    }

    private async void finish_setup_tour () {
        show_window_for_accounts ();
        if (this.accounts.has_mail_accounts ())
            return;

        Gtk.Window? parent = this.setup_window;
        if (parent == null)
            parent = get_active_window ();
        var dialog = new Adw.AlertDialog (
            _("No mail accounts found"),
            _("Letter did not detect any mail accounts. Add Google, Microsoft 365, or IMAP in Letter, or on GNOME use Settings → Online Accounts.")
        );
        dialog.add_response ("ok", _("OK"));
        dialog.add_response ("add", _("Add Account"));
        dialog.set_response_appearance ("add", Adw.ResponseAppearance.SUGGESTED);
        dialog.default_response = "add";
        dialog.response.connect ((response) => {
            if (response == "add")
                activate_action ("add-mail-account", null);
        });
        dialog.present (parent);
    }

    private void dismiss_setup_window () {
        if (this.setup_window == null)
            return;
        var win = this.setup_window;
        this.setup_window = null;
        win.destroy ();
    }

    public override int command_line (ApplicationCommandLine command_line) {
        var options = command_line.get_options_dict ();
        var new_message = false;
        if (options.contains ("new-message")) {
            var value = options.lookup_value ("new-message", VariantType.BOOLEAN);
            new_message = value != null && value.get_boolean ();
        }

        var files = new GenericArray<File> ();
        var argv = command_line.get_arguments ();
        for (int i = 1; i < argv.length; i++) {
            var arg = argv[i];
            if (arg.has_prefix ("-"))
                continue;
            files.add (command_line.create_file_for_arg (arg));
        }

        if (new_message || files.length == 0)
            activate ();
        if (new_message)
            on_new_message ();

        for (int i = 0; i < files.length; i++)
            open_eml_file.begin (files[i]);
        return 0;
    }

    public override void open (File[] files, string hint) {
        foreach (var file in files)
            open_eml_file.begin (file);
    }

    private async void open_eml_file (File file) {
        hold ();
        try {
            if (!EmlViewerWindow.looks_like_eml (file)) {
                warning ("Ignoring non-message file: %s", file.get_uri ());
                return;
            }
            var mail = yield EmlViewerWindow.load_file (file);
            var viewer = new EmlViewerWindow (this, mail, file.get_basename ());
            viewer.present ();
        } catch (Error e) {
            critical ("Failed to open %s: %s", file.get_uri (), e.message);
            var parent = get_active_window ();
            if (parent != null) {
                var dialog = new Adw.AlertDialog (
                    _("Could not open this message file."),
                    e.message
                );
                dialog.add_response ("ok", _("OK"));
                dialog.present (parent);
            } else {
                show_mail_toast (_("Could not open this message file."));
            }
        } finally {
            release ();
        }
    }

    private void on_new_message () {
        activate ();
        var window = main_window ();
        if (window == null)
            return;
        window.activate_action ("compose", null);
    }

    internal Window? main_window () {
        var active = get_active_window () as Window;
        if (active != null)
            return active;
        foreach (var window in get_windows ()) {
            var mail = window as Window;
            if (mail != null)
                return mail;
        }
        return null;
    }

    private void on_accounts_changed () {
        this.contacts.bind_registry (this.accounts.registry);
        this.calendars.bind_registry (this.accounts.registry);
    }

    private void on_accounts_changed_ui () {
        if (!this.accounts.loaded)
            return;
        /* User may add mail in Online Accounts while SetupWindow is open. */
        if (this.setup_window != null || !this.accounts.has_mail_accounts ())
            show_window_for_accounts ();
    }

    public void show_mail_toast (string message) {
        foreach (var window in get_windows ()) {
            var mail = window as Window;
            if (mail == null)
                continue;
            mail.show_toast (message);
            return;
        }
    }

    public void show_send_toast (string message) {
        foreach (var window in get_windows ()) {
            var mail = window as Window;
            if (mail == null)
                continue;
            mail.show_send_toast (message);
            return;
        }
    }

    private void on_quit () {
        request_quit.begin ();
    }

    public async void request_quit () {
        if (this.quit_in_progress)
            return;

        this.quit_in_progress = true;
        var composes = new GenericArray<ComposeWindow> ();
        foreach (var window in get_windows ()) {
            var compose = window as ComposeWindow;
            if (compose != null)
                composes.add (compose);
        }
        for (uint i = 0; i < composes.length; i++) {
            composes[i].present_for_attention ();
            if (yield composes[i].offer_close ())
                continue;
            this.quit_in_progress = false;
            return;
        }

        this.shutting_down = true;
        var mail = main_window ();
        if (mail != null)
            yield mail.prepare_quit ();

        var windows = new GenericArray<Gtk.Window> ();
        foreach (var window in get_windows ())
            windows.add (window);
        for (uint i = 0; i < windows.length; i++)
            windows[i].close ();
        quit ();
    }

    private void on_welcome () {
        var parent = get_active_window ();
        if (parent == null)
            return;
        present_welcome (parent);
    }

    private void migrate_welcome_tour_version () {
        /* Legacy welcome-shown → version 1 so WELCOME_TOUR_VERSION 2 forces a re-show. */
        if (!this.settings.get_boolean ("welcome-shown"))
            return;
        if (this.settings.get_int ("welcome-tour-version") != 0)
            return;
        this.settings.set_int ("welcome-tour-version", 1);
    }

    private bool needs_welcome_tour () {
        return this.settings.get_int ("welcome-tour-version")
            < AppearanceChrome.WELCOME_TOUR_VERSION;
    }

    private void mark_welcome_tour_complete () {
        this.settings.set_int (
            "welcome-tour-version",
            AppearanceChrome.WELCOME_TOUR_VERSION
        );
        this.settings.set_boolean ("welcome-shown", true);
    }

    private void queue_welcome (Gtk.Window parent) {
        if (!needs_welcome_tour () || this.welcome != null)
            return;
        if (this.welcome_idle != 0)
            return;
        this.welcome_idle = Idle.add (() => {
            this.welcome_idle = 0;
            if (!this.accounts.has_mail_accounts ())
                return Source.REMOVE;
            present_welcome (parent);
            return Source.REMOVE;
        });
    }

    private void cancel_welcome () {
        if (this.welcome_idle != 0) {
            Source.remove (this.welcome_idle);
            this.welcome_idle = 0;
        }
        if (this.welcome != null) {
            var dialog = this.welcome;
            this.welcome = null;
            dialog.force_close ();
        }
    }

    private void present_welcome (Gtk.Window parent) {
        if (this.welcome != null) {
            this.welcome.present (parent);
            return;
        }

        var dialog = new WelcomeDialog ();
        this.welcome = dialog;
        dialog.closed.connect (() => {
            this.welcome = null;
            mark_welcome_tour_complete ();
            /* Help → Welcome can reopen after freeze; only apply when we
             * were waiting to lock chrome for this process. */
            if (!Utils.chrome_icons_are_frozen ()) {
                Utils.freeze_chrome_icons ();
                var window = parent as Window;
                if (window == null)
                    window = main_window ();
                window?.apply_chrome_icons ();
            }
        });
        dialog.present (parent);
    }

    private void on_about () {
        var about = new Adw.AboutDialog () {
            application_name = Utils.app_display_name (),
            application_icon = Config.APP_ID,
            developer_name = "Salvatore Oscurato",
            version = Config.VERSION,
            comments = _("A modern email client for your desktop. Accounts sign in through Online Accounts; Letter’s own engine syncs mail, calendars and contacts."),
            website = "https://github.com/stalvatero/letter",
            issue_url = "https://github.com/stalvatero/letter/issues",
            copyright = "© 2026 Salvatore Oscurato",
            license_type = Gtk.License.GPL_3_0,
            developers = { "Salvatore Oscurato" },
            translator_credits = _("translator-credits"),
        };
        /* Third-party icons — acknowledgement, not a second app license. */
        about.add_acknowledgement_section (
            _("UI icons"),
            {
                "IconOven Stroke (MIT) — © 2026 Appic Marketing LLC — https://iconoven.com",
            }
        );
        about.present (get_active_window ());
    }

    private void on_check_updates () {
        if (this.checking_updates)
            return;
        /* Badge already proved a newer release — open it without a re-fetch. */
        if (this.update_available
            && this.update_latest != null
            && this.update_latest.length > 0
            && this.update_url != null
            && this.update_url.length > 0) {
            var current = Utils.normalize_version (Config.VERSION);
            present_update_available (
                get_active_window (),
                this.update_latest,
                current,
                this.update_url
            );
            clear_update_available ();
            return;
        }
        check_for_updates.begin (false);
    }

    /* Once per session, after the UI has settled — no toast on success/fail. */
    private void schedule_idle_update_check () {
        if (this.idle_update_checked || this.idle_update_source != 0)
            return;
        this.idle_update_source = Timeout.add_seconds (90, () => {
            this.idle_update_source = 0;
            idle_check_for_updates.begin ();
            return Source.REMOVE;
        });
    }

    private async void idle_check_for_updates () {
        if (this.idle_update_checked)
            return;
        this.idle_update_checked = true;
        if (this.checking_updates)
            return;
        yield check_for_updates (true);
    }

    private async void check_for_updates (bool quiet) {
        this.checking_updates = true;
        var action = lookup_action ("check-updates") as SimpleAction;
        action?.set_enabled (false);

        var parent = get_active_window ();
        var win = parent as Window;
        if (!quiet)
            win?.show_toast (_("Checking for updates…"));

        try {
            var release = yield Utils.fetch_latest_github_release ("stalvatero", "letter");
            var current = Utils.normalize_version (Config.VERSION);
            var latest = release.version;
            if (Utils.compare_versions (latest, current) > 0) {
                this.update_latest = latest;
                this.update_url = release.html_url;
                this.update_available = true;
                notify_property ("update-available");
                if (!quiet) {
                    present_update_available (parent, latest, current, release.html_url);
                    clear_update_available ();
                }
            } else {
                clear_update_available ();
                if (!quiet)
                    present_up_to_date (parent, current);
            }
        } catch (Error e) {
            warning ("Update check failed: %s", e.message);
            if (!quiet)
                present_update_check_failed (parent);
        } finally {
            this.checking_updates = false;
            action?.set_enabled (true);
        }
    }

    public void clear_update_available () {
        if (!this.update_available
            && (this.update_latest == null || this.update_latest.length == 0))
            return;
        this.update_available = false;
        this.update_latest = null;
        this.update_url = null;
        notify_property ("update-available");
    }

    private void present_up_to_date (Gtk.Window? parent, string version) {
        var dialog = new Adw.AlertDialog (
            _("Up to Date"),
            _("You are already using the latest version (%s).").printf (version)
        );
        dialog.add_response ("ok", _("OK"));
        dialog.present (parent);
    }

    private void present_update_available (
        Gtk.Window? parent,
        string latest,
        string current,
        string html_url
    ) {
        var dialog = new Adw.AlertDialog (
            _("Update Available"),
            _("Letter %s is available. You have version %s.").printf (latest, current)
        );
        dialog.add_response ("close", _("Close"));
        dialog.add_response ("open", _("Open Release Page"));
        dialog.set_response_appearance ("open", Adw.ResponseAppearance.SUGGESTED);
        dialog.default_response = "open";
        dialog.response.connect ((response_id) => {
            if (response_id != "open")
                return;
            try {
                AppInfo.launch_default_for_uri (html_url, null);
            } catch (Error e) {
                warning ("Could not open release page: %s", e.message);
            }
        });
        dialog.present (parent);
    }

    private void present_update_check_failed (Gtk.Window? parent) {
        var dialog = new Adw.AlertDialog (
            _("Could Not Check for Updates"),
            _("Check your network connection and try again.")
        );
        dialog.add_response ("ok", _("OK"));
        dialog.present (parent);
    }

    private void on_preferences () {
        var dialog = new PreferencesDialog (this.accounts, get_active_window () as Window);
        dialog.present (get_active_window ());
    }

    private void on_shortcuts () {
        var dialog = new Adw.ShortcutsDialog ();

        var general = new Adw.ShortcutsSection (_("General"));
        general.add (new Adw.ShortcutsItem (_("Quit"), "<Ctrl>q"));
        general.add (new Adw.ShortcutsItem (_("Preferences"), "<Ctrl>comma"));
        general.add (new Adw.ShortcutsItem (_("Keyboard shortcuts"), "F1"));
        dialog.add (general);

        var mail = new Adw.ShortcutsSection (_("Letter shortcuts"));
        mail.add (new Adw.ShortcutsItem (_("Search"), "<Ctrl>f"));
        mail.add (new Adw.ShortcutsItem (_("New message"), "<Ctrl>n"));
        mail.add (new Adw.ShortcutsItem (_("Send message"), "<Ctrl>Return"));
        mail.add (new Adw.ShortcutsItem (_("Reply"), "R"));
        mail.add (new Adw.ShortcutsItem (_("Reply All"), "<Shift>r"));
        mail.add (new Adw.ShortcutsItem (_("Forward"), "F"));
        mail.add (new Adw.ShortcutsItem (_("Archive"), "A"));
        mail.add (new Adw.ShortcutsItem (_("Mark as unread"), "<Ctrl>u"));
        mail.add (new Adw.ShortcutsItem (_("Bookmark"), "<Ctrl><Shift>b"));
        mail.add (new Adw.ShortcutsItem (_("Delete"), "Delete"));
        mail.add (new Adw.ShortcutsItem (_("Undo"), "<Ctrl>z"));
        mail.add (new Adw.ShortcutsItem (_("Print"), "<Ctrl>p"));
        mail.add (new Adw.ShortcutsItem (_("Zoom In"), "<Ctrl>plus"));
        mail.add (new Adw.ShortcutsItem (_("Zoom Out"), "<Ctrl>minus"));
        mail.add (new Adw.ShortcutsItem (_("Reset Zoom"), "<Ctrl>0"));
        mail.add (new Adw.ShortcutsItem (_("Refresh"), "F5"));
        mail.add (new Adw.ShortcutsItem (_("Fullscreen"), "F11"));
        mail.add (new Adw.ShortcutsItem (_("Toggle sidebar"), "F9"));
        dialog.add (mail);

        dialog.present (get_active_window ());
    }

    private void on_refresh () {
        this.accounts.load.begin ();
        var win = get_active_window () as Window;
        win?.refresh_now ();
    }

    private void on_online_accounts () {
        Utils.open_online_accounts ();
    }

    private void on_add_mail_account () {
        var parent = get_active_window ();
        var dialog = new IdentityImapDialog ();
        dialog.account_added.connect ((id) => {
            this.accounts.reload_identity ();
            this.accounts.ensure_goa_source.begin ();
            /* SetupWindow is open when Identity was empty — flip to main shell. */
            show_window_for_accounts ();
            show_mail_toast (_("Account added"));
            debug ("Identity account added: %s", id);
        });
        dialog.present (parent);
    }

    private void on_open_calendar () {
        Utils.launch_desktop ("org.gnome.Calendar.desktop");
    }

    private void on_show_calendar () {
        var window = main_window ();
        if (window == null)
            return;
        window.present ();
        window.show_calendar ();
    }

    private void on_open_contacts () {
        Utils.launch_desktop ("org.gnome.Contacts.desktop");
    }

    private void on_notification_open (SimpleAction action, Variant? param) {
        handle_notification ("open", param);
    }

    private void on_notification_archive (SimpleAction action, Variant? param) {
        handle_notification ("archive", param);
    }

    private void on_notification_delete (SimpleAction action, Variant? param) {
        handle_notification ("delete", param);
    }

    private void handle_notification (string kind, Variant? param) {
        activate ();
        var raw = param != null ? param.get_string () : "";
        var token = this.notifier.resolve (raw);
        var win = main_window ();
        if (win == null)
            return;
        win.handle_notification (kind, token);
    }

    private void on_event_view (SimpleAction action, Variant? param) {
        handle_event_notification ("view", this.notifier.resolve (param != null ? param.get_string () : ""));
    }

    private void on_event_snooze (SimpleAction action, Variant? param) {
        handle_event_notification ("snooze", this.notifier.resolve (param != null ? param.get_string () : ""));
    }

    private void handle_event_notification (string kind, string token) {
        activate ();
        var win = main_window ();
        if (win == null)
            return;
        this.notifier.withdraw (token);
        var shown = this.event_notification_ids.get (token);
        if (shown != null) {
            withdraw_notification (shown);
            this.event_notification_ids.remove (token);
        }
        win.handle_event_notification (kind, token);
    }

    /* A fresh id each time: the desktop may keep a dismissed id around and
     * ignore a later notification that reuses it (a snoozed reminder). */
    private string event_notification_id (string token) {
        var id = "event-%s-%u".printf (Checksum.compute_for_string (ChecksumType.MD5, token), ++this.event_notification_serial);
        this.event_notification_ids.set (token, id);
        return id;
    }

    private HashTable<string, string> event_notification_ids = new HashTable<string, string> (str_hash, str_equal);
    private uint event_notification_serial;

    /* Portal path (Flatpak): the desktop names the source after the app, so
     * the body says what it is; urgent asks the desktop to keep it up. */
    private void on_event_fallback (string title, string body, string token) {
        var key = this.notifier.remember (token);
        var notification = new Notification (title);
        notification.set_body ("%s\n%s".printf (_("Calendar event"), body));
        notification.set_icon (new ThemedIcon ("x-office-calendar"));
        notification.set_priority (NotificationPriority.URGENT);
        notification.set_default_action_and_target_value ("app.event-view", new Variant.string (key));
        notification.add_button_with_target_value (_("View"), "app.event-view", new Variant.string (key));
        notification.add_button_with_target_value (_("Snooze"), "app.event-snooze", new Variant.string (key));
        send_notification (event_notification_id (token), notification);
        Utils.play_notification_sound (this.settings.get_string ("event-notification-sound"));
    }

    /* The calendar asks for a reminder. */
    public void show_calendar_reminder (string title, string body, string token) {
        this.notifier.show_event (title, body, token);
    }

    private void on_notification_fallback (string title, string body, string token, bool actions, bool sound) {
        var key = this.notifier.remember (token);
        var notification = new Notification (title);
        notification.set_body (body);
        notification.set_category ("email.arrived");
        notification.set_icon (new ThemedIcon (Config.APP_ID));
        if (actions) {
            notification.set_default_action_and_target_value (
                "app.notification-open",
                new Variant.string (key)
            );
            notification.add_button_with_target_value (
                _("Archive"),
                "app.notification-archive",
                new Variant.string (key)
            );
            notification.add_button_with_target_value (
                _("Delete"),
                "app.notification-delete",
                new Variant.string (key)
            );
        }
        send_notification (key, notification);
        if (sound)
            Utils.play_notification_sound (this.settings.get_string ("notification-sound"));
    }

    private void bind_color_scheme () {
        apply_color_scheme ();
        this.settings.changed["color-scheme"].connect (apply_color_scheme);
    }

    private void apply_color_scheme () {
        var manager = Adw.StyleManager.get_default ();
        switch (this.settings.get_string ("color-scheme")) {
            case "light":
                manager.color_scheme = Adw.ColorScheme.FORCE_LIGHT;
                break;
            case "dark":
                manager.color_scheme = Adw.ColorScheme.FORCE_DARK;
                break;
            default:
                manager.color_scheme = Adw.ColorScheme.DEFAULT;
                break;
        }
    }
}
