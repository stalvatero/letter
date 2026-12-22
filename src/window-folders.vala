/* Mail.Window — folder loading, folder tree cache, mailbox presentation from disk. */

public partial class Mail.Window {
    private async void load_folders (Account account) {
        this.folder_cancellable?.cancel ();
        this.folder_cancellable = new Cancellable ();
        var cancellable = this.folder_cancellable;
        var current = account;

        if (current.kind == AccountKind.LOCAL)
            return;

        if (!current.has_mail && current.source_uid == null) {
            show_folder_status (
                _("Offline"),
                _("Enable the mail service in Online Accounts settings")
            );
            set_conversation_heading (_("Offline"), null);
            return;
        }

        /* Only Letter's engine reads mail. An Online Accounts entry not on it
         * yet is switching over (see Application.link_goa_accounts); Exchange
         * never will. */
        if (!Account.is_letter_engine_backend (current.backend_name)) {
            if (current.kind == AccountKind.EXCHANGE) {
                show_folder_status (
                    _("Exchange Is Not Supported"),
                    _("Letter’s engine does not speak Exchange (EWS). For Exchange Online, add the account as Microsoft 365 in Online Accounts; for an Exchange server, add it as IMAP if the server allows it.")
                );
            } else {
                show_folder_status (
                    _("Moving to Letter’s Engine"),
                    _("Letter is taking over the mail of “%s”. It appears here in a moment.").printf (current.display_name)
                );
            }
            return;
        }

        if (this.mail_session == null) {
            show_folder_status (_("Loading Folders"), "");
            return;
        }

        var cached = cached_folder_tree (current);
        if (cached != null && cached.length > 0) {
            this.folder_tree_needs_refresh = true;
            present_folder_tree (current, cached, true, cancellable);
            return;
        }

        this.no_folders_page.title = _("Loading Folders");
        this.no_folders_page.description = "";
        show_folder_loading ();
        show_conversation_placeholder (
            _("Select a Folder"),
            _("Messages from the selected folder will appear here.")
        );

        try {
            var local = yield this.mail_session.list_folders (current, cancellable, false);
            if (cancellable.is_cancelled () || !is_current_account (current))
                return;
            if (local.length > 0) {
                this.folder_tree_needs_refresh = true;
                present_folder_tree (current, local, true, cancellable);
                return;
            }
        } catch (Error e) {
            debug ("Local folder tree: %s", e.message);
            if (cancellable.is_cancelled () || !is_current_account (current))
                return;
        }

        this.no_folders_page.title = _("Loading Folders");
        this.no_folders_page.description = Markup.escape_text (
            _("Connecting to “%s”…").printf (current.display_name)
        );
        show_folder_loading ();
        show_conversation_placeholder (
            _("Select a Folder"),
            _("Messages from the selected folder will appear here.")
        );

        try {
            var folders = yield list_folders_with_retry (current, cancellable);
            if (cancellable.is_cancelled () || !is_current_account (current))
                return;

            if (folders.length == 0) {
                show_folder_status (
                    _("No Folders"),
                    _("The account did not publish any subscribed folders.")
                );
                return;
            }

            present_folder_tree (current, folders, true, cancellable);
        } catch (Error e) {
            if (cancellable.is_cancelled () || !is_current_account (current))
                return;

            if (!current.has_mail) {
                show_folder_status (
                    _("Offline"),
                    _("Enable the mail service in Online Accounts settings")
                );
                set_conversation_heading (_("Offline"), null);
                return;
            }

            show_folder_status (_("Could Not Load Folders"), e.message);
            this.toast_overlay.add_toast (new Adw.Toast (e.message) {
                timeout = 5,
            });
        }
    }

    private async GenericArray<Folder> list_folders_with_retry (
        Account account,
        Cancellable? cancellable
    ) throws Error {
        Error? last_error = null;
        for (int attempt = 0; attempt < 12; attempt++) {
            if (cancellable != null && cancellable.is_cancelled ())
                throw new IOError.CANCELLED ("Cancelled");

            var live = live_account (account);
            if (live != null)
                account = live;

            try {
                var folders = yield this.mail_session.list_folders (account, cancellable, true);
                if (folders.length > 0)
                    return folders;
            } catch (Error e) {
                last_error = e;
                if (e is IOError.CANCELLED)
                    throw e;
            }

            this.no_folders_page.title = _("Loading Folders");
            this.no_folders_page.description = Markup.escape_text (
                _("Waiting for folders from “%s”…").printf (account.display_name)
            );
            show_folder_loading ();

            Timeout.add_seconds (2, () => {
                list_folders_with_retry.callback ();
                return Source.REMOVE;
            });
            yield;
        }

        if (last_error != null)
            throw last_error;
        return new GenericArray<Folder> ();
    }

    private Account? live_account (Account account) {
        var app = get_application () as Application;
        if (app == null)
            return null;
        for (uint i = 0; i < app.accounts.items.get_n_items (); i++) {
            var item = app.accounts.items.get_item (i) as Account;
            if (item != null && accounts_are_same (item, account))
                return item;
        }
        return null;
    }

    private static string folder_tree_key (Account account) {
        return account.source_uid ?? account.uid;
    }

    private GenericArray<Folder>? cached_folder_tree (Account account) {
        string[] keys = folder_tree_keys (account);
        foreach (var key in keys) {
            var ram = this.folder_tree_cache.get (key);
            if (ram != null && ram.length > 0) {
                if (folder_tree_matches_engine (account, ram, null))
                    return ram;
                this.folder_tree_cache.remove (key);
                Utils.sync_log (
                    "folder tree RAM drop “%s” — engine mismatch (%s)".printf (
                        account.email ?? account.uid,
                        account.backend_name ?? "?"
                    )
                );
            }
        }

        foreach (var key in keys) {
            string? disk_engine = null;
            var disk = load_folder_tree_from_disk_key (key, out disk_engine);
            if (disk != null && disk.length > 0) {
                if (!folder_tree_matches_engine (account, disk, disk_engine)) {
                    Utils.sync_log (
                        "folder tree disk drop “%s” — was %s, now %s".printf (
                            account.email ?? account.uid,
                            disk_engine ?? "(none)",
                            account.backend_name ?? "?"
                        )
                    );
                    MailCache.delete_folder_tree_cache (key);
                    continue;
                }
                foreach (var store_key in keys)
                    this.folder_tree_cache.set (store_key, disk);
                return disk;
            }
        }
        return null;
    }

    /* Graph full_name=AQMk… vs IMAP full_name=Inbox — never reuse across engines. */
    private static bool folder_tree_matches_engine (
        Account account,
        GenericArray<Folder> folders,
        string? stored_engine
    ) {
        var engine = account.backend_name ?? "";
        if (stored_engine != null && stored_engine.length > 0 && stored_engine != engine)
            return false;
        var graph_ids = 0;
        for (uint i = 0; i < folders.length; i++) {
            if (Account.looks_like_graph_folder_id (folders[i].full_name))
                graph_ids++;
        }
        if (engine == "letter-imap" && graph_ids > 0)
            return false;
        if (engine == "letter-graph" && folders.length > 0 && graph_ids == 0)
            return false;
        return true;
    }

    private static string[] folder_tree_keys (Account account) {
        if (account.source_uid != null && account.source_uid.length > 0
            && account.source_uid != account.uid)
            return { account.source_uid, account.uid };
        return { folder_tree_key (account) };
    }

    private void remember_folder_tree (Account account, GenericArray<Folder> folders) {
        if (folders.length == 0)
            return;

        var stored = new GenericArray<Folder> ();
        for (uint i = 0; i < folders.length; i++)
            stored.add (folders[i]);
        foreach (var key in folder_tree_keys (account)) {
            this.folder_tree_cache.set (key, stored);
            save_folder_tree_to_disk_key (key, stored, account.backend_name);
        }
    }

    private void preload_folder_trees_from_disk () {
        var app = get_application () as Application;
        if (app == null)
            return;

        for (uint i = 0; i < app.accounts.items.get_n_items (); i++) {
            var account = app.accounts.items.get_item (i) as Account;
            if (account == null || account.kind == AccountKind.LOCAL || !account.has_mail)
                continue;
            cached_folder_tree (account);
        }
    }

    private static GenericArray<Folder>? load_folder_tree_from_disk_key (
        string account_uid,
        out string? engine
    ) {
        engine = null;
        var path = MailCache.folder_tree_cache_file (account_uid);
        if (!FileUtils.test (path, FileTest.IS_REGULAR))
            return null;

        try {
            var key = new KeyFile ();
            key.load_from_file (path, KeyFileFlags.NONE);
            if (key.get_integer ("tree", "version") != 1)
                return null;

            if (key.has_key ("tree", "engine"))
                engine = key.get_string ("tree", "engine");

            var count = key.get_integer ("tree", "count");
            if (count <= 0)
                return null;

            var folders = new GenericArray<Folder> ();
            for (int i = 0; i < count; i++) {
                var group = "folder%d".printf (i);
                var folder = new Folder () {
                    name = key.get_string (group, "name"),
                    full_name = key.get_string (group, "full-name"),
                    unread = key.get_integer (group, "unread"),
                    total = key.get_integer (group, "total"),
                    indent = (uint) key.get_integer (group, "indent"),
                    flags = (uint) key.get_integer (group, "flags"),
                };
                if (key.has_key (group, "server-total"))
                    folder.server_total = key.get_integer (group, "server-total");
                if (key.has_key (group, "server-unread"))
                    folder.server_unread = key.get_integer (group, "server-unread");
                /* Prefer persisted STATUS floor over a stale tip-sized total. */
                if (folder.server_total > folder.total)
                    folder.total = folder.server_total;
                if (folder.server_unread > folder.unread)
                    folder.unread = folder.server_unread;
                folders.add (folder);
            }
            return folders;
        } catch (Error e) {
            debug ("Could not read folder tree cache: %s", e.message);
            return null;
        }
    }

    private static void save_folder_tree_to_disk_key (
        string account_uid,
        GenericArray<Folder> folders,
        string? engine
    ) {
        try {
            File.new_for_path (MailCache.folder_tree_cache_dir ()).make_directory_with_parents ();
        } catch (Error e) {
            if (!(e is IOError.EXISTS)) {
                debug ("Could not create folder tree cache dir: %s", e.message);
                return;
            }
        }

        try {
            var key = new KeyFile ();
            key.set_integer ("tree", "version", 1);
            key.set_integer ("tree", "count", (int) folders.length);
            if (engine != null && engine.length > 0)
                key.set_string ("tree", "engine", engine);
            for (uint i = 0; i < folders.length; i++) {
                var folder = folders[i];
                var group = "folder%u".printf (i);
                key.set_string (group, "name", folder.name ?? "");
                key.set_string (group, "full-name", folder.full_name ?? "");
                key.set_integer (group, "unread", folder.unread);
                key.set_integer (group, "total", folder.total);
                key.set_integer (group, "server-total", folder.server_total);
                key.set_integer (group, "server-unread", folder.server_unread);
                key.set_integer (group, "indent", (int) folder.indent);
                key.set_integer (group, "flags", (int) folder.flags);
            }
            key.save_to_file (MailCache.folder_tree_cache_file (account_uid));
        } catch (Error e) {
            debug ("Could not write folder tree cache: %s", e.message);
        }
    }

    private void present_folder_tree (
        Account account,
        GenericArray<Folder> folders,
        bool restore,
        Cancellable cancellable
    ) {
        this.folder_bin.child = this.folder_scrolled;
        apply_folder_tree (folders);
        remember_folder_tree (account, folders);
        mark_inbox_tree_on_sidebar ();

        if (!restore)
            return;

        if (account.has_mail) {
            this.mailbox_bootstrapping = true;
            schedule_mailbox_after_first_frame (account, cancellable);
        } else {
            restore_folder_selection ();
            set_conversation_heading (
                this.selected_folder != null ? this.selected_folder.name : _("Offline"),
                null
            );
        }
    }

    /* Header files for Archive and Sent are tens of thousands of rows.
     * Reading them inside the constructor, or on an idle queued before the
     * first frame, kept the window invisible for several seconds. */
    private void schedule_mailbox_after_first_frame (Account account, Cancellable cancellable) {
        if (this.get_mapped ()) {
            present_mailbox_from_cache.begin (account, cancellable);
            return;
        }
        ulong hook = 0;
        hook = this.map.connect (() => {
            this.disconnect (hook);
            add_tick_callback (() => {
                Idle.add (() => {
                    if (!cancellable.is_cancelled () && is_current_account (account))
                        present_mailbox_from_cache.begin (account, cancellable);
                    return Source.REMOVE;
                });
                return Source.REMOVE;
            });
        });
    }

    private async void present_mailbox_from_cache (Account account, Cancellable cancellable) {
        /* Show the sidebar selection immediately. Full header-list preload used
         * to run first and made every account switch wait on disk I/O even when
         * the folder tree was already cached. The first open is startup sync;
         * a click after that is folder sync. */
        this.folder_clicks_sync = false;
        restore_folder_selection ();
        var token = show_sync_status (_("Loading local cache…"));
        try {
            yield preload_all_header_lists_from_disk (account, cancellable);
        } finally {
            hide_sync_status (token);
        }
        /* Server work starts only after the cached tree and lists are shown. */
        this.folder_clicks_sync = true;
        if (cancellable.is_cancelled () || !is_current_account (account))
            return;
        /* The cache is on screen. Left true, a re-selected account (timer
         * path, no I1) kept new-mail notifications off for good. */
        this.mailbox_bootstrapping = false;
        open_pending_notification (account);
        var s = current_sync ();
        if (s == null)
            return;
        var session_key = account.source_uid ?? account.uid;
        uint cursor;
        if (session_key != null
            && session_key.length > 0
            && this.startup_sync_done_accounts.contains (session_key)
            && !load_sync_cursor (account, out cursor)) {
            /* Re-select after a finished I1 in this session: I3 (timer). */
            Utils.sync_log (
                "account switch “%s” — startup already done this session, timer sync".printf (
                    account.display_name
                )
            );
            schedule_mail_check.begin (false);
            return;
        }
        yield startup_refresh (s);
    }

    private async void preload_all_header_lists_from_disk (Account account, Cancellable cancellable) {
        var folders = folders_from_tree (false);
        uint loaded = 0;
        uint messages = 0;
        var t0 = Utils.sync_tick ();

        /* Let the just-mapped window answer the compositor before the first
         * large index. A multi-second parse with no iteration is what KDE
         * paints as “not responding”. */
        Idle.add (preload_all_header_lists_from_disk.callback);
        yield;

        for (uint i = 0; i < folders.length; i++) {
            if (cancellable.is_cancelled ())
                return;

            var folder = folders[i];
            if (folder.is_virtual_view || folder.is_gmail_namespace)
                continue;

            var key = message_cache_key (account, folder);
            var existing = this.message_cache.get (key);
            if (existing != null && existing.length > 0) {
                touch_message_cache_key (key);
                continue;
            }

            var disk = yield load_header_list_cache_paced (account, folder, cancellable);
            if (disk == null || disk.length == 0)
                continue;

            this.message_cache.set (key, disk);
            touch_message_cache_key (key);
            int total;
            int unread;
            message_counts (disk, out total, out unread);
            /* Tip length must not wipe STATUS floors (Important 9k → 2500). */
            apply_folder_counts_from_list (account, folder, total, unread, disk.length);
            refresh_folder_badge (folder);
            loaded++;
            messages += disk.length;

            Idle.add (preload_all_header_lists_from_disk.callback);
            yield;
        }

        sync_bookmarks_folder ();
        sync_important_markers ();
        enforce_message_cache_ceiling ();
        /* Indexes are in RAM now. Regroup the open folder so Sent/Archive
         * siblings join without another disk walk. */
        var open = this.selected_folder;
        if (open != null && is_current_account (account) && is_current_folder (open)) {
            var shown = this.message_cache.get (message_cache_key (account, open));
            if (shown != null && shown.length > 0)
                display_messages (account, open, shown);
        }
        Utils.sync_log ("preload header-lists: %u folders, %u messages %s (ceiling %s)".printf (
            loaded,
            messages,
            Utils.sync_ms (t0),
            format_byte_size (Utils.message_cache_ceiling_bytes ())
        ));
    }

    /* One cursor per account: where its I1 header walk stopped. */
    private static string sync_cursor_dir () {
        return Path.build_filename (
            Environment.get_user_data_dir (),
            "letter",
            "sync-cursors"
        );
    }

    private static string sync_cursor_path (Account account) {
        var uid = account.source_uid ?? account.uid ?? "";
        return Path.build_filename (sync_cursor_dir (), Uri.escape_string (uid, null, false));
    }

    /* index is the next folder of the I1 order. */
    private void save_sync_cursor (Account account, uint index) {
        try {
            File.new_for_path (sync_cursor_dir ()).make_directory_with_parents ();
        } catch (Error e) {
            if (!(e is IOError.EXISTS)) {
                Utils.sync_log ("startup sync cursor dir: %s".printf (e.message));
                return;
            }
        }
        try {
            FileUtils.set_contents (sync_cursor_path (account), "headers\n%u\n".printf (index));
        } catch (Error e) {
            Utils.sync_log ("startup sync cursor write: %s".printf (e.message));
        }
    }

    private void clear_sync_cursor (Account account) {
        try {
            File.new_for_path (sync_cursor_path (account)).delete ();
        } catch (Error e) {
            /* Missing file is the steady state after a finished walk. */
        }
    }

    private bool load_sync_cursor (Account account, out uint index) {
        index = 0;
        migrate_global_sync_cursor (account);
        var path = sync_cursor_path (account);
        if (!FileUtils.test (path, FileTest.IS_REGULAR))
            return false;
        try {
            string text;
            FileUtils.get_contents (path, out text);
            var lines = text.split ("\n");
            if (lines.length < 2 || lines[0] != "headers")
                return false;
            index = (uint) int.parse (lines[1]);
            return true;
        } catch (Error e) {
            Utils.sync_log ("startup sync cursor read: %s".printf (e.message));
            return false;
        }
    }

    /* Letter up to 2.0 alpha kept one cursor for all accounts (sync-cursor,
     * before that ingresso1-cursor): uid, phase, index. A bodies phase meant
     * the headers were done, and bodies no longer have a cursor. */
    private void migrate_global_sync_cursor (Account account) {
        string[] names = { "sync-cursor", "ingresso1-cursor" };
        foreach (var name in names) {
            var path = Path.build_filename (Environment.get_user_data_dir (), "letter", name);
            if (!FileUtils.test (path, FileTest.IS_REGULAR))
                continue;
            try {
                string text;
                FileUtils.get_contents (path, out text);
                var lines = text.split ("\n");
                if (lines.length < 3 || lines[0] != (account.source_uid ?? account.uid))
                    continue;
                if (lines[1] == "headers")
                    save_sync_cursor (account, (uint) int.parse (lines[2]));
                File.new_for_path (path).delete ();
            } catch (Error e) {
            }
        }
    }
}
