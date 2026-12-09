/* Mail.Window — message search: local and global scans, search results, thread hydration for hits. */

public partial class Mail.Window {
    private bool message_matches_search (Message message) {
        if (this.search_query.is_empty)
            return this.search_text.length == 0;

        ensure_search_blob (message);
        return SearchQuery.matches_message (message, this.search_query);
    }

    private static void ensure_search_blob (Message message) {
        if (message.search_blob != null && message.search_blob.length > 0)
            return;

        var blob = new StringBuilder ();
        Utils.append_search_part (blob, message.subject);
        Utils.append_search_part (blob, message.from);
        Utils.append_search_part (blob, message.to);
        Utils.append_search_part (blob, message.cc);
        Utils.append_search_part (blob, message.list_address);
        Utils.append_search_part (blob, message.preview);
        message.search_blob = blob.str;
    }

    private void on_search () {
        this.search_toggle_button.active = true;
        this.message_search.grab_focus ();
    }

    private void on_search_toggled () {
        var active = this.search_toggle_button.active;
        this.message_search_bar.search_mode_enabled = active;
        this.search_toggle_button.tooltip_text = active ? _("Close Search") : _("Search");
        if (active)
            this.message_search.grab_focus ();
        else
            reset_message_search ();
    }

    private bool on_escape_key_pressed (uint keyval, uint keycode, Gdk.ModifierType state) {
        if (keyval != Gdk.Key.Escape)
            return false;
        if ((state & Gtk.accelerator_get_default_mod_mask ()) != 0)
            return false;
        if (this.folder_pane_split.collapsed && this.folder_pane_split.show_sidebar) {
            this.folder_pane_split.show_sidebar = false;
            return true;
        }
        if (!this.search_toggle_button.active)
            return false;
        on_search_stopped ();
        return true;
    }

    /* Typing updates suggestions. Search runs on Enter, when a chip is added
     * (space / suggestion), or when a chip is removed. */
    private void on_search_query_edited () {
        if (this.clearing_search)
            return;

        if (this.search_source != 0) {
            Source.remove (this.search_source);
            this.search_source = 0;
        }

        var query = this.message_search.query ();
        if (query.is_empty && this.search_text.length > 0)
            apply_search_query (query);
    }

    private void on_search_activated () {
        if (this.clearing_search)
            return;
        if (this.search_source != 0) {
            Source.remove (this.search_source);
            this.search_source = 0;
        }
        apply_search_query (this.message_search.query ());
    }

    private void reset_message_search () {
        if (this.search_source != 0) {
            Source.remove (this.search_source);
            this.search_source = 0;
        }
        this.message_search.clear ();
        apply_search_query (new SearchQuery ());
    }

    private void on_search_stopped () {
        if (this.search_toggle_button.active)
            this.search_toggle_button.active = false;
        else
            reset_message_search ();
    }

    private bool in_search_mode () {
        return this.search_text.length > 0;
    }

    private void apply_search_query (SearchQuery query) {
        var key = query.key;
        if (this.search_text == key)
            return;

        this.search_query = query;
        this.search_text = key;
        this.search_tokens = query.highlight_tokens ();
        this.search_generation++;
        this.search_deeper_consumed = false;
        if (query.is_empty) {
            this.search_results = null;
            this.search_tokens = new GenericArray<string> ();
            set_search_deeper_bar (false);
            highlight_selected_folder ();
            redisplay_current_list ();
            return;
        }

        /* Defer search-mode UI until results are ready — unselecting the folder
         * mid-scan raced Camel and crashed on submit. */
        run_global_search.begin ();
    }

    private void enter_search_mode () {
        this.folder_list.unselect_all ();
        this.conversation_title.title = _("Search Results");
        this.conversation_title.subtitle = "";
        apply_offline_heading ();
        if (this.list_bin.child != this.list_pane)
            this.list_bin.child = this.list_pane;
    }

    private void clear_search_state () {
        if (this.search_source != 0) {
            Source.remove (this.search_source);
            this.search_source = 0;
        }
        this.search_results = null;
        this.search_threads = null;
        this.search_thread_generation++;
        this.search_query = new SearchQuery ();
        this.search_text = "";
        this.search_tokens = new GenericArray<string> ();
        this.search_generation++;
        this.search_deeper_consumed = false;
        set_search_deeper_bar (false);
        this.clearing_search = true;
        this.message_search.clear ();
        this.clearing_search = false;
    }

    private async void run_global_search () {
        var account = this.selected_account;
        var query_key = this.search_text;
        if (this.mail_session == null || account == null || query_key.length == 0)
            return;

        var generation = this.search_generation;
        var query = this.search_query;
        var results = new GenericArray<Message> ();
        var folders = folders_from_tree ();
        var seen = new HashTable<string, uint8> (str_hash, str_equal);
        var token = show_sync_status (_("Searching…"));
        set_search_busy (true, _("Searching…"));
        Utils.sync_log ("search begin “%s”".printf (query_key));

        try {
            /* Phase 1 — Letter headers (subject/from/to/preview). Paint as soon
             * as this pass ends so from:/to: never wait on bodies. */
            for (uint i = 0; i < folders.length; i++) {
                if (generation != this.search_generation || this.search_text != query_key)
                    return;

                var folder = folders[i];
                if (!searchable_folder (folder))
                    continue;

                Idle.add (run_global_search.callback);
                yield;
                if (generation != this.search_generation || this.search_text != query_key)
                    return;

                if (results.length >= SEARCH_LIMIT)
                    break;

                Utils.sync_log_detail ("search headers “%s”…".printf (folder.name));
                yield scan_folder_headers_for_search (
                    account,
                    folder,
                    results,
                    seen,
                    generation,
                    query_key
                );
                if (generation != this.search_generation || this.search_text != query_key)
                    return;
            }

            sort_messages_by_date (results);
            trim_search_results (results);
            if (generation != this.search_generation || this.search_text != query_key)
                return;

            this.search_results = results;
            enter_search_mode ();
            display_search_results (results);
            Utils.sync_log (
                "search headers done “%s” → %u hits".printf (query_key, results.length)
            );

            if (!query_has_text_search (query) || results.length >= SEARCH_LIMIT)
                return;

            hide_sync_status (token);
            token = show_sync_status (_("Searching message bodies…"));
            set_search_busy (true, _("Searching message bodies…"));

            /* Phase 2 — local body-text index (cached MIME only). Yields inside
             * BodyTextIndex.scan_async so the list stays clickable. */
            for (uint i = 0; i < folders.length; i++) {
                if (generation != this.search_generation || this.search_text != query_key)
                    return;

                var folder = folders[i];
                if (!searchable_folder (folder))
                    continue;

                Idle.add (run_global_search.callback);
                yield;
                if (generation != this.search_generation || this.search_text != query_key)
                    return;

                var remaining = SEARCH_LIMIT > results.length
                    ? SEARCH_LIMIT - results.length
                    : 0;
                if (remaining == 0)
                    break;

                try {
                    Utils.sync_log_detail ("search bodies “%s”…".printf (folder.name));
                    var hits = yield this.mail_session.search_folder_local (
                        account,
                        folder,
                        query,
                        true,
                        remaining
                    );
                    if (generation != this.search_generation || this.search_text != query_key)
                        return;
                    uint added = 0;
                    for (uint j = 0; j < hits.length; j++) {
                        var hit = resolve_search_hit_message (account, folder, hits[j]);
                        /* IMAP stubs lack From/To — filter after RAM resolve. */
                        if (!SearchQuery.matches_header_filters (hit, query))
                            continue;
                        if (add_search_hit (results, seen, hit))
                            added++;
                    }
                    if (added > 0) {
                        sort_messages_by_date (results);
                        trim_search_results (results);
                        this.search_results = results;
                        display_search_results (results);
                        Utils.sync_log_detail (
                            "search bodies “%s” +%u (total %u)".printf (
                                folder.name,
                                added,
                                results.length
                            )
                        );
                    }
                } catch (Error e) {
                    Utils.sync_log (
                        "search bodies “%s” failed: %s".printf (folder.name, e.message)
                    );
                }
            }

            Utils.sync_log ("search done “%s” → %u hits".printf (query_key, results.length));
        } finally {
            set_search_busy (false);
            hide_sync_status (token);
        }
    }

    private void set_search_busy (bool busy, string? tip = null) {
        this.search_busy = busy;
        this.conversation_sync_spinner.visible = busy;
        if (busy && tip != null && tip.length > 0)
            this.conversation_sync_spinner.tooltip_text = tip;
        else if (!busy)
            this.conversation_sync_spinner.tooltip_text = _("Updating…");
    }

    private static bool searchable_folder (Folder folder) {
        if (folder.is_virtual_view || folder.is_gmail_namespace)
            return false;
        if (folder.kind == FolderKind.JUNK || folder.kind == FolderKind.TRASH)
            return false;
        return true;
    }

    private static bool query_has_text_search (SearchQuery query) {
        for (uint i = 0; i < query.clauses.length; i++) {
            if (query.clauses[i].kind == SearchFilterKind.TEXT
                && query.clauses[i].folded.length > 0)
                return true;
        }
        return false;
    }

    private async void scan_folder_headers_for_search (
        Account account,
        Folder folder,
        GenericArray<Message> results,
        HashTable<string, uint8> seen,
        uint generation,
        string query_key
    ) {
        var ram = this.message_cache.get (message_cache_key (account, folder));
        if (ram != null && ram.length > 0) {
            for (uint j = 0; j < ram.length; j++) {
                if (generation != this.search_generation || this.search_text != query_key)
                    return;
                if (message_matches_search (ram[j]))
                    add_search_hit (results, seen, ram[j]);
                if (results.length >= SEARCH_LIMIT)
                    return;
                if (j % 80 != 79)
                    continue;
                Idle.add (scan_folder_headers_for_search.callback);
                yield;
            }
            return;
        }

        /* Large / not-in-RAM: stream Letter disk index — no full-file split. */
        var path = MailSession.header_list_cache_file (
            account.source_uid ?? account.uid,
            folder.full_name
        );
        if (!FileUtils.test (path, FileTest.IS_REGULAR))
            return;

        DataInputStream? input = null;
        try {
            input = new DataInputStream (File.new_for_path (path).read (null));
        } catch (Error e) {
            Utils.sync_log ("search disk “%s” open failed: %s".printf (folder.name, e.message));
            return;
        }

        var outgoing = folder.kind == FolderKind.SENT
            || folder.kind == FolderKind.DRAFTS
            || folder.kind == FolderKind.OUTBOX;
        uint line_n = 0;
        try {
            string? line = input.read_line (null);
            if (line == null || line != "letter-headers-v1")
                return;
            while ((line = input.read_line (null)) != null) {
                if (generation != this.search_generation || this.search_text != query_key)
                    return;
                line_n++;
                if (line.length == 0) {
                    if (line_n % 120 == 0) {
                        Idle.add (scan_folder_headers_for_search.callback);
                        yield;
                    }
                    continue;
                }
                if (!disk_header_line_maybe_matches (line, this.search_query)) {
                    if (line_n % 120 == 0) {
                        Idle.add (scan_folder_headers_for_search.callback);
                        yield;
                    }
                    continue;
                }
                var parts = line.split ("\t", 11);
                var message = message_from_header_cache_parts (folder, parts, outgoing);
                if (message != null && message_matches_search (message))
                    add_search_hit (results, seen, message);
                if (results.length >= SEARCH_LIMIT)
                    return;
                if (line_n % 120 != 0)
                    continue;
                Idle.add (scan_folder_headers_for_search.callback);
                yield;
            }
        } catch (Error e) {
            Utils.sync_log ("search disk “%s” failed: %s".printf (folder.name, e.message));
        }
    }

    private static bool disk_header_line_maybe_matches (string line, SearchQuery query) {
        if (query.is_empty)
            return true;
        var folded = line.casefold ();
        var has_text = false;
        var text_ok = false;
        for (uint i = 0; i < query.clauses.length; i++) {
            var clause = query.clauses[i];
            if (clause.folded.length == 0)
                continue;
            if (clause.kind == SearchFilterKind.FROM || clause.kind == SearchFilterKind.TO) {
                if (!folded.contains (clause.folded))
                    return false;
                continue;
            }
            if (clause.kind != SearchFilterKind.TEXT)
                continue;
            has_text = true;
            var hit = SearchQuery.folded_matches_haystack (folded, clause.folded, false);
            if (query.match_any) {
                if (hit)
                    text_ok = true;
            } else if (!hit) {
                return false;
            } else {
                text_ok = true;
            }
        }
        return !has_text || text_ok;
    }

    private Message resolve_search_hit_message (
        Account account,
        Folder folder,
        Message camel_hit
    ) {
        var ram = this.message_cache.get (message_cache_key (account, folder));
        if (ram != null) {
            for (uint i = 0; i < ram.length; i++) {
                if (ram[i].uid == camel_hit.uid)
                    return ram[i];
            }
        }
        return camel_hit;
    }

    private static bool add_search_hit (
        GenericArray<Message> results,
        HashTable<string, uint8> seen,
        Message message
    ) {
        var key = "%s\n%s".printf (message.folder_full_name ?? "", message.uid);
        if (seen.contains (key))
            return false;
        seen.set (key, 1);
        results.add (message);
        return true;
    }

    private static void sort_messages_by_date (GenericArray<Message> messages) {
        messages.sort ((a, b) => {
            if (a.date < b.date)
                return 1;
            if (a.date > b.date)
                return -1;
            return 0;
        });
    }

    private static void trim_search_results (GenericArray<Message> results) {
        while (results.length > SEARCH_LIMIT)
            results.remove_index (results.length - 1);
    }

    private void display_search_results (GenericArray<Message> messages) {
        for (uint i = 0; i < messages.length; i++)
            messages[i].show_folder = true;

        /* Flat list: one row per real hit. The reader hydrates the thread on
         * click from RAM / Letter disk headers. */
        var conversations = Conversation.as_singles (messages);

        var listed = listed_conversations (conversations);
        this.conversation_title.title = _("Search Results");
        this.conversation_title.subtitle = ngettext (
            "%d match",
            "%d matches",
            (int) listed.length
        ).printf ((int) listed.length);
        apply_offline_heading ();
        set_search_deeper_bar (listed.length > 0);

        if (listed.length == 0) {
            this.message_store.remove_all ();
            var multi_text = this.search_query.text_clause_count > 1;
            string detail;
            if (multi_text && !this.search_query.match_any) {
                detail = _(
                    "No message contains every word. Try “Match any word”, or search earlier messages already downloaded on this device."
                );
            } else {
                detail = _(
                    "No cached messages match. Search earlier messages already on this device, or download more of the mailbox in Preferences."
                );
            }
            show_search_empty_placeholder (_("No Matches"), detail, multi_text && !this.search_query.match_any);
            return;
        }

        clear_search_empty_actions ();
        show_conversation_list (listed);
    }

    private void set_search_deeper_bar (bool visible) {
        if (this.search_deeper_bar == null)
            return;
        this.search_deeper_bar.reveal_child = visible
            && this.search_text.length > 0
            && !this.search_deeper_consumed;
    }

    private void show_search_empty_placeholder (string title, string description, bool offer_match_any) {
        this.search_match_any_button.visible = offer_match_any;
        this.search_deeper_button.visible = !this.search_deeper_consumed;
        this.conversation_page.paintable = null;
        this.conversation_page.icon_name = Utils.icon ("mail-unread-symbolic");
        this.conversation_page.title = title;
        this.conversation_page.description = Markup.escape_text (description);
        this.conversation_page.child = (offer_match_any || !this.search_deeper_consumed)
            ? this.search_actions
            : null;
        show_list_placeholder ();
        show_reader_empty ();
    }

    private void clear_search_empty_actions () {
        if (this.conversation_page.child == this.search_actions)
            this.conversation_page.child = null;
    }

    private void on_search_match_any () {
        if (this.search_query.is_empty)
            return;
        this.search_query.match_any = true;
        this.search_text = this.search_query.key;
        this.search_tokens = this.search_query.highlight_tokens ();
        this.search_generation++;
        run_global_search.begin ();
    }

    private async void deepen_local_search () {
        var account = this.selected_account;
        var query_key = this.search_text;
        if (this.mail_session == null || account == null || query_key.length == 0)
            return;
        if (this.search_busy || this.search_deeper_consumed)
            return;

        this.search_deeper_consumed = true;
        set_search_deeper_bar (false);

        var generation = this.search_generation;
        var token = show_sync_status (_("Indexing more local messages…"));
        set_search_busy (true, _("Indexing more local messages…"));
        uint indexed = 0;
        try {
            var folders = folders_from_tree ();
            for (uint i = 0; i < folders.length; i++) {
                if (generation != this.search_generation || this.search_text != query_key)
                    return;
                var folder = folders[i];
                if (!searchable_folder (folder))
                    continue;
                try {
                    indexed += yield this.mail_session.index_more_cached_bodies (
                        account,
                        folder,
                        400,
                        this.idle_cancellable
                    );
                } catch (Error e) {
                    Utils.sync_log (
                        "search deepen “%s” failed: %s".printf (folder.name, e.message)
                    );
                }
                Idle.add (deepen_local_search.callback);
                yield;
            }
            Utils.sync_log ("search deepen indexed +%u bodies".printf (indexed));
        } finally {
            hide_sync_status (token);
            set_search_busy (false);
        }

        if (generation != this.search_generation || this.search_text != query_key)
            return;
        if (indexed == 0) {
            var toast = new Adw.Toast (
                _("No more downloaded bodies to index. Widen the download window in Preferences, or open older folders.")
            ) {
                timeout = 5,
            };
            this.toast_overlay.add_toast (toast);
            return;
        }

        /* Re-run the same query so the new body index feeds into results. */
        this.search_generation++;
        run_global_search.begin ();
    }

    private GenericArray<Message> related_thread_messages (GenericArray<Message> hits) {
        var extras = new GenericArray<Message> ();
        var account = this.selected_account;
        if (account == null || hits.length == 0)
            return extras;

        var hashes = new HashTable<string, uint8> (str_hash, str_equal);
        var keys = new HashTable<string, uint8> (str_hash, str_equal);
        var skip = new HashTable<string, uint8> (str_hash, str_equal);
        for (uint i = 0; i < hits.length; i++) {
            remember_thread_keys (hits[i], hashes, keys);
            skip.set (message_flag_key (hits[i]), 1);
        }

        var folders = folders_from_tree ();
        for (int pass = 0; pass < 2; pass++) {
            for (uint i = 0; i < folders.length; i++) {
                var folder = folders[i];
                if (folder.kind == FolderKind.JUNK || folder.kind == FolderKind.TRASH
                    || folder.is_virtual_view)
                    continue;
                var cached = headers_for_folder_scan (account, folder);
                if (cached == null)
                    continue;
                for (uint j = 0; j < cached.length; j++) {
                    var message = cached[j];
                    var id = message_flag_key (message);
                    if (skip.contains (id))
                        continue;
                    if (!message_shares_thread (message, hashes, keys))
                        continue;
                    skip.set (id, 1);
                    extras.add (message);
                    remember_thread_keys (message, hashes, keys);
                }
            }
        }

        return extras;
    }

    private static void remember_thread_keys (
        Message message,
        HashTable<string, uint8> hashes,
        HashTable<string, uint8> keys
    ) {
        if (message.msgid_hash != 0)
            hashes.set (message.msgid_hash.to_string (), 1);
        var refs = message.msgid_refs;
        if (refs != null) {
            for (uint i = 0; i < refs.length; i++) {
                if (refs[i] != 0)
                    hashes.set (refs[i].to_string (), 1);
            }
        }
        if (message.conversation_key != null && message.conversation_key.length > 0)
            keys.set (message.conversation_key, 1);
    }

    private static bool message_shares_thread (
        Message message,
        HashTable<string, uint8> hashes,
        HashTable<string, uint8> keys
    ) {
        if (message.conversation_key != null && message.conversation_key.length > 0
            && keys.contains (message.conversation_key))
            return true;
        if (message.msgid_hash != 0 && hashes.contains (message.msgid_hash.to_string ()))
            return true;
        var refs = message.msgid_refs;
        if (refs == null)
            return false;
        for (uint i = 0; i < refs.length; i++) {
            if (refs[i] != 0 && hashes.contains (refs[i].to_string ()))
                return true;
        }
        return false;
    }

    /* In search results the list row holds a single message; the reader shows
     * the thread that message belongs to (hydrated on click). */
    private async void hydrate_search_thread (Message hit, uint generation) {
        var extras = yield collect_thread_siblings_async (hit);
        if (generation != this.search_thread_generation
            || this.search_results == null
            || this.open_message_uid != hit.uid)
            return;

        var primary = new GenericArray<Message> ();
        primary.add (hit);
        var threads = Conversation.group (primary, extras);
        if (threads.length == 0)
            return;
        var thread = threads[0];
        if (thread.messages.length <= 1)
            return;

        thread.list_folder = null;
        for (uint i = 0; i < thread.messages.length; i++)
            thread.messages[i].show_folder = true;
        thread.refresh ();

        if (this.search_threads == null)
            this.search_threads = new HashTable<string, Conversation> (str_hash, str_equal);
        this.search_threads.set (message_flag_key (hit), thread);

        if (this.open_message == null
            || this.open_message_uid != hit.uid
            || (this.open_message.folder_full_name ?? "") != (hit.folder_full_name ?? ""))
            return;
        this.open_conversation = thread;
        fill_thread_list (thread, hit);
        update_message_actions ();
    }

    private async GenericArray<Message> collect_thread_siblings_async (Message hit) {
        var extras = new GenericArray<Message> ();
        var account = this.selected_account;
        if (account == null)
            return extras;

        var hashes = new HashTable<string, uint8> (str_hash, str_equal);
        var keys = new HashTable<string, uint8> (str_hash, str_equal);
        var skip = new HashTable<string, uint8> (str_hash, str_equal);
        remember_thread_keys (hit, hashes, keys);
        skip.set (message_flag_key (hit), 1);

        var folders = folders_from_tree ();
        for (int pass = 0; pass < 2; pass++) {
            for (uint i = 0; i < folders.length; i++) {
                var folder = folders[i];
                if (folder.kind == FolderKind.JUNK || folder.kind == FolderKind.TRASH
                    || folder.is_virtual_view)
                    continue;
                var cached = headers_for_folder_scan (account, folder);
                if (cached == null)
                    continue;
                for (uint j = 0; j < cached.length; j++) {
                    var message = cached[j];
                    var id = message_flag_key (message);
                    if (skip.contains (id))
                        continue;
                    if (!message_shares_thread (message, hashes, keys))
                        continue;
                    skip.set (id, 1);
                    extras.add (message);
                    remember_thread_keys (message, hashes, keys);
                    if (j % 200 == 199) {
                        Idle.add (collect_thread_siblings_async.callback);
                        yield;
                    }
                }
                Idle.add (collect_thread_siblings_async.callback);
                yield;
            }
        }
        return extras;
    }

    private Conversation reader_conversation_for (Conversation listed, Message message) {
        if (this.search_threads == null || this.search_results == null)
            return listed;
        var thread = this.search_threads.get (message_flag_key (message));
        if (thread == null || !thread.contains (message.uid, message.folder_full_name))
            return listed;
        return thread;
    }

    private static Message? newest_search_hit (
        Conversation conversation,
        HashTable<string, uint8> hit_keys
    ) {
        Message? best = null;
        for (uint i = 0; i < conversation.messages.length; i++) {
            var message = conversation.messages[i];
            if (!hit_keys.contains (message_flag_key (message)))
                continue;
            if (best == null || message.date > best.date)
                best = message;
        }
        return best;
    }

    private Message? pick_listed_open (Conversation conversation) {
        if (this.search_results != null && this.search_results.length > 0) {
            var hit_keys = new HashTable<string, uint8> (str_hash, str_equal);
            for (uint i = 0; i < this.search_results.length; i++)
                hit_keys.set (message_flag_key (this.search_results[i]), 1);
            var hit = newest_search_hit (conversation, hit_keys);
            if (hit != null)
                return hit;
        }

        if (viewing_bookmarks ()) {
            if (this.open_conversation == conversation && this.open_message != null
                && conversation.contains (this.open_message.uid, this.open_message.folder_full_name)) {
                if (this.open_message.flagged)
                    return this.open_message;
                return conversation.pick_flagged (this.open_message)
                    ?? conversation.pick_flagged ()
                    ?? this.open_message;
            }
            return conversation.pick_flagged () ?? conversation.pick_open ();
        }

        return conversation.pick_open ();
    }
}
