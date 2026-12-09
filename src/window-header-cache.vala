/* Mail.Window — in-memory message cache and on-disk header list cache, Graph sync markers. */

public partial class Mail.Window {
    private static void message_counts (GenericArray<Message> messages, out int total, out int unread) {
        total = (int) messages.length;
        unread = 0;
        for (uint i = 0; i < messages.length; i++) {
            if (!messages[i].seen)
                unread++;
        }
    }

    private static string message_cache_key (Account account, Folder folder) {
        return "%s\n%s".printf (account.source_uid ?? account.uid, folder.full_name);
    }

    private void touch_message_cache_key (string key) {
        this.message_cache_touched.set (key, Utils.sync_tick ());
    }

    private static size_t estimate_message_bytes (Message message) {
        size_t n = 384;
        n += estimate_str_bytes (message.uid);
        n += estimate_str_bytes (message.subject);
        n += estimate_str_bytes (message.from);
        n += estimate_str_bytes (message.to);
        n += estimate_str_bytes (message.cc);
        n += estimate_str_bytes (message.preview);
        n += estimate_str_bytes (message.search_blob);
        n += estimate_str_bytes (message.from_blob);
        n += estimate_str_bytes (message.to_blob);
        n += estimate_str_bytes (message.conversation_key);
        if (message.msgid_refs != null && message.msgid_refs.length > 0)
            n += (size_t) message.msgid_refs.length * 8;
        return n;
    }

    /* string.length is int; a multi‑GiB corrupt preview can wrap negative and
     * sign-extend into size_t (~2^64), inverting the cache ceiling (#49). */
    private static size_t estimate_str_bytes (string? value) {
        if (value == null || value.length <= 0)
            return 0;
        return (size_t) value.length;
    }

    private size_t estimate_message_cache_bytes () {
        size_t total = 0;
        var keys = this.message_cache.get_keys ();
        foreach (var key in keys) {
            var messages = this.message_cache.get (key);
            if (messages == null)
                continue;
            total += 128 + key.length;
            for (uint i = 0; i < messages.length; i++)
                total += estimate_message_bytes (messages[i]);
        }
        return total;
    }

    private bool message_cache_key_is_pinned (string key) {
        var account = this.selected_account;
        if (account == null)
            return false;
        if (this.selected_folder != null
            && !this.selected_folder.is_virtual_view
            && message_cache_key (account, this.selected_folder) == key)
            return true;

        var folders = folders_from_tree (false);
        for (uint i = 0; i < folders.length; i++) {
            var folder = folders[i];
            if (message_cache_key (account, folder) != key)
                continue;
            /* Inbox tree + Sent + Archive: header RAM only (not MIME).
             * Reply threads and search extras need Archive siblings in RAM. */
            if (folder_is_incoming_watch (folder)
                || folder.kind == FolderKind.SENT
                || folder.is_archive_mailbox)
                return true;
        }
        return false;
    }

    /* After Update Folder / align: flush Camel MIME arenas and drop header
     * RAM for folders that are not selected / Inbox-tree / Sent / Archive.
     * Disk index and high-water stay; open folder rehydrates from disk. */
    private void relieve_after_folder_align (Account account, Folder folder) {
        if (this.mail_session != null)
            this.mail_session.relieve_memory_pressure ();
        var key = message_cache_key (account, folder);
        if (message_cache_key_is_pinned (key))
            return;
        if (!this.message_cache.contains (key))
            return;
        var messages = this.message_cache.get (key);
        this.message_cache.remove (key);
        this.message_cache_touched.remove (key);
        this.grouped_list_cache.remove (key);
        Utils.sync_log_detail (
            "message-cache drop after align “%s” (%u headers → disk)".printf (
                folder.name,
                messages != null ? messages.length : 0
            )
        );
    }

    private void enforce_message_cache_ceiling () {
        var ceiling = Utils.message_cache_ceiling_bytes ();
        var used = estimate_message_cache_bytes ();
        if (used <= ceiling)
            return;

        var keys = new GenericArray<string> ();
        foreach (var key in this.message_cache.get_keys ())
            keys.add (key);

        for (uint i = 0; i < keys.length; i++) {
            uint best = i;
            int64 best_t = cache_touch_time (keys[i]);
            for (uint j = i + 1; j < keys.length; j++) {
                int64 t = cache_touch_time (keys[j]);
                if (t < best_t) {
                    best = j;
                    best_t = t;
                }
            }
            if (best != i) {
                var tmp = keys[i];
                keys[i] = keys[best];
                keys[best] = tmp;
            }
        }

        uint evicted = 0;
        uint msgs = 0;
        for (uint i = 0; i < keys.length && used > ceiling; i++) {
            var key = keys[i];
            if (message_cache_key_is_pinned (key))
                continue;
            var messages = this.message_cache.get (key);
            if (messages == null)
                continue;
            size_t folder_bytes = 128 + key.length;
            for (uint j = 0; j < messages.length; j++)
                folder_bytes += estimate_message_bytes (messages[j]);
            this.message_cache.remove (key);
            this.message_cache_touched.remove (key);
            this.grouped_list_cache.remove (key);
            used = used > folder_bytes ? used - folder_bytes : 0;
            evicted++;
            msgs += messages.length;
        }

        if (evicted > 0) {
            Utils.sync_log (
                "message-cache eviction: dropped %u folders (%u headers), now ~%s / ceiling %s".printf (
                    evicted,
                    msgs,
                    format_byte_size (used),
                    format_byte_size (ceiling)
                )
            );
            sync_bookmarks_folder ();
        }
    }

    private int64 cache_touch_time (string key) {
        return this.message_cache_touched.get (key) ?? (int64) 0;
    }

    private static string format_byte_size (size_t bytes) {
        if (bytes >= 1024UL * 1024UL)
            return "%.0f MiB".printf (bytes / (1024.0 * 1024.0));
        if (bytes >= 1024UL)
            return "%.0f KiB".printf (bytes / 1024.0);
        return "%llu B".printf ((uint64) bytes);
    }

    private static bool header_list_cache_worth_saving (Folder folder, GenericArray<Message> messages) {
        return folder_is_bulk_storage (folder) || messages.length >= 200;
    }

    private void queue_header_list_cache_save (
        Account account,
        Folder folder,
        GenericArray<Message> messages
    ) {
        if (!header_list_cache_worth_saving (folder, messages))
            return;
        var key = message_cache_key (account, folder);
        var existing = this.header_cache_save_sources.get (key);
        if (existing != 0)
            Source.remove (existing);

        /* Capture snapshots — folder/account may change before the timer fires. */
        var account_uid = account.source_uid ?? account.uid;
        var folder_full = folder.full_name;
        var folder_name = folder.name;
        var snapshot = new GenericArray<Message> ();
        for (uint i = 0; i < messages.length; i++)
            snapshot.add (messages[i]);

        var source = Timeout.add (1500, () => {
            this.header_cache_save_sources.remove (key);
            save_header_list_cache (account_uid, folder_full, folder_name, snapshot);
            return Source.REMOVE;
        });
        this.header_cache_save_sources.set (key, source);
    }

    /* Count headers already on disk without a full parse (line count − banner). */
    private static uint disk_header_list_count (Account account, Folder folder) {
        var path = MailSession.header_list_cache_file (
            account.source_uid ?? account.uid,
            folder.full_name
        );
        if (!FileUtils.test (path, FileTest.IS_REGULAR))
            return 0;
        string contents;
        try {
            FileUtils.get_contents (path, out contents);
        } catch (Error e) {
            return 0;
        }
        if (!contents.has_prefix ("letter-headers-v1"))
            return 0;
        uint n = 0;
        var lines = contents.split ("\n");
        for (uint i = 1; i < lines.length; i++) {
            if (lines[i].length > 0)
                n++;
        }
        return n;
    }

    /* Debounced saves must not die with the window — flush on quit. */
    private void flush_header_list_cache_saves_now () {
        var keys = new GenericArray<string> ();
        foreach (var key in this.header_cache_save_sources.get_keys ())
            keys.add (key);
        for (uint i = 0; i < keys.length; i++) {
            var id = this.header_cache_save_sources.get (keys[i]);
            if (id != 0)
                Source.remove (id);
            this.header_cache_save_sources.remove (keys[i]);
        }
        /* Persist current RAM lists so the last good count survives restart. */
        var account = this.selected_account;
        if (account == null)
            return;
        var folders = folders_from_tree (false);
        for (uint i = 0; i < folders.length; i++) {
            var folder = folders[i];
            var cached = this.message_cache.get (message_cache_key (account, folder));
            if (cached == null || cached.length == 0)
                continue;
            if (!folder_is_bulk_storage (folder) && cached.length < 200)
                continue;
            var disk_n = disk_header_list_count (account, folder);
            if (cached.length == 0) {
                /* Explicit empty (Empty folder / cleared index) must win. */
            } else if (folder_is_large (account, folder)
                && disk_n > 0
                && cached.length + LARGE_HEADER_GAP < disk_n) {
                Utils.sync_log (
                    "quit header flush skip shrink “%s” (%u < disk %u)".printf (
                        folder.name,
                        cached.length,
                        disk_n
                    )
                );
                continue;
            }
            save_header_list_cache (
                account.source_uid ?? account.uid,
                folder.full_name,
                folder.name,
                cached
            );
        }
    }

    private static Message? message_from_header_cache_parts (
        Folder folder,
        string[] parts,
        bool outgoing
    ) {
        if (parts.length < 10 || parts[0].length == 0)
            return null;

        var flags = int.parse (parts[2]);
        var subject = header_cache_unescape (parts[4]);
        var from_raw = header_cache_unescape (parts[5]);
        var to_raw = header_cache_unescape (parts[6]);
        var cc_raw = parts.length > 7 ? header_cache_unescape (parts[7]) : "";
        var preview = Utils.sanitize_message_preview (
            parts.length > 8 ? header_cache_unescape (parts[8]) : null
        );
        var conversation_key = parts.length > 9 ? header_cache_unescape (parts[9]) : "";
        if (conversation_key.length == 0)
            conversation_key = null;
        var refs_raw = parts.length > 10 ? parts[10] : "";

        /* Graph once stored "Name <email>" in the index; strip for list UI
         * (Camel parity) while keeping raw for search + Sent harvest. */
        var from = Utils.display_address (from_raw);
        var to = Utils.display_address_list (to_raw);
        var cc = Utils.display_address_list (cc_raw);

        var from_blob = new StringBuilder ();
        Utils.append_search_part (from_blob, from);
        Utils.append_search_part (from_blob, from_raw);
        var to_blob = new StringBuilder ();
        Utils.append_search_part (to_blob, to);
        Utils.append_search_part (to_blob, to_raw);
        Utils.append_search_part (to_blob, cc);
        Utils.append_search_part (to_blob, cc_raw);
        var search = new StringBuilder ();
        Utils.append_search_part (search, subject);
        Utils.append_search_part (search, from_raw);
        Utils.append_search_part (search, to_raw);
        Utils.append_search_part (search, cc_raw);
        Utils.append_search_part (search, preview);

        var msg_outgoing = (flags & (1 << 4)) != 0 || outgoing;
        string? to_header = null;
        string? cc_header = null;
        if (to_raw.contains ("@"))
            to_header = to_raw;
        if (cc_raw.contains ("@"))
            cc_header = cc_raw;
        return new Message () {
            uid = parts[0],
            date = int64.parse (parts[1]),
            seen = (flags & (1 << 0)) != 0,
            flagged = (flags & (1 << 1)) != 0,
            important = (flags & (1 << 2)) != 0 || folder.kind == FolderKind.IMPORTANT,
            has_attachment = (flags & (1 << 3)) != 0,
            outgoing = msg_outgoing,
            local_only = (flags & (1 << 5)) != 0,
            msgid_hash = uint64.parse (parts[3]),
            subject = subject,
            from = from,
            to = to,
            cc = cc,
            to_header = to_header,
            cc_header = cc_header,
            preview = preview,
            conversation_key = conversation_key,
            msgid_refs = parse_msgid_refs (refs_raw),
            folder_name = folder.name,
            folder_full_name = folder.full_name,
            list_address = msg_outgoing && to.length > 0 ? to : from,
            from_blob = from_blob.str,
            to_blob = to_blob.str,
            search_blob = search.str,
        };
    }

    /* Corrupt previews (invalid UTF-8 ×6 amplification) made one Sent index
     * 400+ MiB; loading it OOMs before any log line (#49). Healthy indexes
     * for tens of thousands of headers stay well under this. */
    private const int64 HEADER_LIST_CACHE_MAX_BYTES = 48 * 1024 * 1024;

    private const int HEADER_LIST_LINE_MAX_BYTES = 8 * 1024;

    private static GenericArray<Message>? load_header_list_cache (Account account, Folder folder) {
        var account_uid = account.source_uid ?? account.uid;
        var path = MailSession.header_list_cache_file (account_uid, folder.full_name);
        if (!FileUtils.test (path, FileTest.IS_REGULAR))
            return null;

        try {
            var info = File.new_for_path (path).query_info (
                FileAttribute.STANDARD_SIZE,
                FileQueryInfoFlags.NONE
            );
            if (info.get_size () > HEADER_LIST_CACHE_MAX_BYTES) {
                Utils.sync_log (
                    "header list cache quarantine “%s” (%lld bytes > %lld); rebuild from Camel".printf (
                        folder.full_name,
                        info.get_size (),
                        HEADER_LIST_CACHE_MAX_BYTES
                    )
                );
                quarantine_header_list_cache (path);
                return null;
            }
        } catch (Error e) {
            debug ("Could not stat header list cache: %s", e.message);
        }

        string contents;
        try {
            FileUtils.get_contents (path, out contents);
        } catch (Error e) {
            debug ("Could not read header list cache: %s", e.message);
            return null;
        }

        var lines = contents.split ("\n");
        if (lines.length < 2 || lines[0] != "letter-headers-v1")
            return null;

        var outgoing = folder.kind == FolderKind.SENT
            || folder.kind == FolderKind.DRAFTS
            || folder.kind == FolderKind.OUTBOX;
        var messages = new GenericArray<Message> ();
        append_header_cache_lines (messages, folder, lines, outgoing, 1, lines.length);
        /* Valid file with no rows is a known empty folder. null means the
         * index is missing — the next open must not treat those the same. */
        return messages;
    }

    /* Parse off the main thread. The compositor ping is answered while
     * Archive's index is read, so KDE does not gray the window. */
    private async GenericArray<Message>? load_header_list_cache_paced (
        Account account,
        Folder folder,
        Cancellable cancellable
    ) {
        var path = MailSession.header_list_cache_file (
            account.source_uid ?? account.uid,
            folder.full_name
        );
        if (!FileUtils.test (path, FileTest.IS_REGULAR))
            return null;

        GenericArray<Message>? parsed = null;
        SourceFunc resume = load_header_list_cache_paced.callback;
        new Thread<void*> ("letter-header-index", () => {
            if (!cancellable.is_cancelled ())
                parsed = load_header_list_cache (account, folder);
            Idle.add (() => {
                resume ();
                return Source.REMOVE;
            });
            return null;
        });
        yield;
        if (cancellable.is_cancelled ())
            return null;
        return parsed;
    }

    private static void append_header_cache_lines (
        GenericArray<Message> messages,
        Folder folder,
        string[] lines,
        bool outgoing,
        int start,
        int end
    ) {
        for (int i = start; i < end; i++) {
            var line = lines[i];
            if (line.length == 0)
                continue;
            if (line.length > HEADER_LIST_LINE_MAX_BYTES) {
                line = trim_header_cache_line (line);
                if (line.length == 0)
                    continue;
            }
            var parts = line.split ("\t", 11);
            if (parts.length > 8 && parts[8].length > Utils.MESSAGE_PREVIEW_INPUT_MAX_BYTES)
                parts[8] = parts[8].substring (0, Utils.MESSAGE_PREVIEW_INPUT_MAX_BYTES);
            var message = message_from_header_cache_parts (folder, parts, outgoing);
            if (message != null)
                messages.add (message);
        }
    }

    private static string graph_next_link_path (Account account, Folder folder) {
        return MailSession.header_list_cache_file (
            account.source_uid ?? account.uid,
            folder.full_name
        ) + ".graph-next";
    }

    private static string graph_delta_link_path (Account account, Folder folder) {
        return MailSession.header_list_cache_file (
            account.source_uid ?? account.uid,
            folder.full_name
        ) + ".graph-delta";
    }

    private static string graph_catalog_ceiling_path (Account account, Folder folder) {
        return MailSession.header_list_cache_file (
            account.source_uid ?? account.uid,
            folder.full_name
        ) + ".graph-ceiling";
    }

    /* Plain /messages paging already stopped, still under totalItemCount. */
    private static bool graph_catalog_capped (
        Account account,
        Folder folder,
        GenericArray<Message>? cached
    ) {
        if (cached == null)
            return false;
        var path = graph_catalog_ceiling_path (account, folder);
        if (!FileUtils.test (path, FileTest.IS_REGULAR))
            return false;
        string contents;
        try {
            FileUtils.get_contents (path, out contents);
        } catch (Error e) {
            return false;
        }
        var ceiling = int.parse (contents.strip ());
        return ceiling > 0
            && (int) cached.length + LARGE_HEADER_GAP >= ceiling;
    }

    /* Finished catalog whose stored list stays under totalItemCount because
     * several Graph ids share one Message-ID. Mirrors
     * GraphMailBackend.graph_dedupe_gap_sealed (that one also writes the
     * floor the first time). An open nextLink is a walk still in progress. */
    private static bool graph_dedupe_gap_sealed (
        Account account,
        Folder folder,
        uint have
    ) {
        if (have == 0 || folder.server_total < 0)
            return false;
        if (!graph_delta_link_exists (account, folder))
            return false;
        if (graph_next_link_exists (account, folder))
            return false;
        var floor = load_graph_floor (account, folder);
        if (floor >= 0)
            return (int) have + LARGE_HEADER_GAP >= floor;
        return (int) have * 2 >= folder.server_total;
    }

    /* After a finished Graph round, remember the deduped length. A raw list
     * that already matched totalItemCount may shrink here; that shorter
     * floor is the catalog, not a hole. Later deltas only raise the floor. */
    private static void note_graph_catalog_floor (
        Account account,
        Folder folder,
        uint raw,
        uint stored
    ) {
        if (stored == 0 || folder.server_total < 0)
            return;
        var raw_closed = (int) raw + LARGE_HEADER_GAP >= folder.server_total;
        var floor = load_graph_floor (account, folder);
        var synced = load_graph_synced_total (account, folder);
        var follow = floor >= 0
            && synced > 0
            && (int) stored + LARGE_HEADER_GAP >= floor;
        if (!raw_closed && !follow)
            return;
        if (floor < 0)
            Utils.sync_log (
                "graph headers “%s” dedupe gap sealed (local %u, Graph %d)".printf (
                    folder.name,
                    stored,
                    folder.server_total
                )
            );
        save_graph_synced_total (account, folder, folder.server_total);
        if (raw_closed || floor < 0 || (int) stored > floor)
            save_graph_floor (account, folder, (int) stored);
    }

    private static string graph_floor_path (Account account, Folder folder) {
        return MailSession.header_list_cache_file (
            account.source_uid ?? account.uid,
            folder.full_name
        ) + ".graph-floor";
    }

    private static int load_graph_floor (Account account, Folder folder) {
        var path = graph_floor_path (account, folder);
        if (!FileUtils.test (path, FileTest.IS_REGULAR))
            return -1;
        string contents;
        try {
            FileUtils.get_contents (path, out contents);
        } catch (Error e) {
            return -1;
        }
        return int.parse (contents.strip ());
    }

    private static void save_graph_floor (Account account, Folder folder, int count) {
        if (count < 0)
            return;
        var path = graph_floor_path (account, folder);
        var dir = Path.get_dirname (path);
        try {
            DirUtils.create_with_parents (dir, 0700);
            FileUtils.set_contents (path, "%d\n".printf (count));
        } catch (Error e) {
            warning ("Graph header floor save “%s”: %s", folder.name, e.message);
        }
    }

    private static string graph_synced_total_path (Account account, Folder folder) {
        return MailSession.header_list_cache_file (
            account.source_uid ?? account.uid,
            folder.full_name
        ) + ".graph-synced";
    }

    private static bool graph_next_link_exists (Account account, Folder folder) {
        return FileUtils.test (graph_next_link_path (account, folder), FileTest.IS_REGULAR);
    }

    private static bool graph_delta_link_exists (Account account, Folder folder) {
        return FileUtils.test (graph_delta_link_path (account, folder), FileTest.IS_REGULAR);
    }

    private static int load_graph_synced_total (Account account, Folder folder) {
        var path = graph_synced_total_path (account, folder);
        if (!FileUtils.test (path, FileTest.IS_REGULAR))
            return -1;
        string contents;
        try {
            FileUtils.get_contents (path, out contents);
        } catch (Error e) {
            return -1;
        }
        return int.parse (contents.strip ());
    }

    private static void save_graph_synced_total (Account account, Folder folder, int total) {
        if (total < 0)
            return;
        var path = graph_synced_total_path (account, folder);
        var dir = Path.get_dirname (path);
        try {
            DirUtils.create_with_parents (dir, 0700);
            FileUtils.set_contents (path, "%d\n".printf (total));
        } catch (Error e) {
            warning ("Graph synced-total save “%s”: %s", folder.name, e.message);
        }
    }

    /* True when a finished Graph walk already matched this totalItemCount
     * (msgid dedupe may leave local count slightly under Graph), or when a
     * .graph-delta checkpoint means incremental tips see remote deletes.
     * Also migrates pre-marker installs that have a large warm cache and no
     * nextLink. */
    private static bool graph_folder_caught_up (
        Account account,
        Folder folder,
        GenericArray<Message>? cached
    ) {
        if (cached == null || cached.length == 0 || folder.server_total < 0)
            return false;
        /* An open nextLink is a walk still in progress — including the delta
         * token round that follows a full header catalog. */
        if (graph_next_link_exists (account, folder))
            return false;
        if (graph_dedupe_gap_sealed (account, folder, cached.length))
            return true;
        var close = (int) cached.length + LARGE_HEADER_GAP >= folder.server_total;
        if (graph_delta_link_exists (account, folder)
            && (close || graph_catalog_capped (account, folder, cached)))
            return true;
        var synced = load_graph_synced_total (account, folder);
        if (synced >= folder.server_total && close)
            return true;
        if (synced >= 0)
            return false;
        var gap = folder.server_total - (int) cached.length;
        if (gap < 0)
            gap = -gap;
        if (gap > LARGE_HEADER_GAP * 2)
            return false;
        /* Drop a mid-rewalk nextLink left by an exact-lag until-done from the
         * head — local is already ≈ Graph total after msgid dedupe. */
        var next_path = graph_next_link_path (account, folder);
        if (FileUtils.test (next_path, FileTest.IS_REGULAR)) {
            FileUtils.unlink (next_path);
            Utils.sync_log (
                "graph nextLink drop “%s” — local %u ≈ Graph %d".printf (
                    folder.name,
                    cached.length,
                    folder.server_total
                )
            );
        }
        save_graph_synced_total (account, folder, folder.server_total);
        Utils.sync_log (
            "graph synced migrate “%s” — local %u ≈ Graph %d (msgid dedupe)".printf (
                folder.name,
                cached.length,
                folder.server_total
            )
        );
        return true;
    }

    private static void quarantine_header_list_cache (string path) {
        try {
            move_aside_cache_file (path, path + ".corrupt");
            var highwater = path + ".highwater";
            if (FileUtils.test (highwater, FileTest.IS_REGULAR))
                move_aside_cache_file (highwater, highwater + ".corrupt");
            var next = path + ".graph-next";
            if (FileUtils.test (next, FileTest.IS_REGULAR))
                move_aside_cache_file (next, next + ".corrupt");
            var delta = path + ".graph-delta";
            if (FileUtils.test (delta, FileTest.IS_REGULAR))
                move_aside_cache_file (delta, delta + ".corrupt");
            var synced = path + ".graph-synced";
            if (FileUtils.test (synced, FileTest.IS_REGULAR))
                move_aside_cache_file (synced, synced + ".corrupt");
            var floor = path + ".graph-floor";
            if (FileUtils.test (floor, FileTest.IS_REGULAR))
                move_aside_cache_file (floor, floor + ".corrupt");
        } catch (Error e) {
            warning ("Could not quarantine header list cache %s: %s", path, e.message);
            try {
                File.new_for_path (path).delete ();
            } catch (Error e2) {
                warning ("Could not delete oversized header list cache %s: %s", path, e2.message);
            }
        }
    }

    private static void move_aside_cache_file (string path, string dest) throws Error {
        var src = File.new_for_path (path);
        var dst = File.new_for_path (dest);
        if (dst.query_exists ())
            dst.delete ();
        src.move (dst, FileCopyFlags.OVERWRITE);
    }

    /* Keep uid/date/flags/… fields; drop an oversized preview so split stays cheap. */
    private static string trim_header_cache_line (string line) {
        var parts = line.split ("\t", 11);
        if (parts.length < 9)
            return line.substring (0, int.min (line.length, HEADER_LIST_LINE_MAX_BYTES));
        if (parts[8].length > Utils.MESSAGE_PREVIEW_MAX_BYTES)
            parts[8] = parts[8].substring (0, Utils.MESSAGE_PREVIEW_MAX_BYTES);
        var builder = new StringBuilder ();
        for (int i = 0; i < parts.length; i++) {
            if (i > 0)
                builder.append_c ('\t');
            builder.append (parts[i]);
        }
        return builder.str;
    }

    private static void save_header_list_cache (
        string account_uid,
        string folder_full_name,
        string folder_name,
        GenericArray<Message> messages,
        bool accept_shrink = false
    ) {
        var path = MailSession.header_list_cache_file (account_uid, folder_full_name);
        uint write_n = 0;
        for (uint i = 0; i < messages.length; i++) {
            if (messages[i].uid != null && messages[i].uid.length > 0)
                write_n++;
        }
        if (FileUtils.test (path, FileTest.IS_REGULAR)) {
            uint disk_n = 0;
            string existing;
            try {
                FileUtils.get_contents (path, out existing);
                if (existing.has_prefix ("letter-headers-v1")) {
                    var lines = existing.split ("\n");
                    for (uint i = 1; i < lines.length; i++) {
                        if (lines[i].length > 0)
                            disk_n++;
                    }
                }
            } catch (Error e) {
            }
            /* Never replace a larger index with a non-empty partial.
             * write_n == 0 is allowed (Empty folder / explicit clear).
             * accept_shrink is a finished Gmail Important refresh. */
            if (HeaderListPolicy.disk_cache_refuses_shrink (disk_n, write_n, accept_shrink)) {
                Utils.sync_log_detail (
                    "disk header cache refuse shrink “%s” (%u ← disk %u)".printf (
                        folder_name,
                        write_n,
                        disk_n
                    )
                );
                return;
            }
        }
        var dir = Path.get_dirname (path);
        try {
            File.new_for_path (dir).make_directory_with_parents ();
        } catch (Error e) {
            if (!(e is IOError.EXISTS)) {
                debug ("Could not create header list cache dir: %s", e.message);
                return;
            }
        }

        var builder = new StringBuilder ("letter-headers-v1\n");
        for (uint i = 0; i < messages.length; i++) {
            var message = messages[i];
            if (message.uid == null || message.uid.length == 0)
                continue;

            int flags = 0;
            if (message.seen)
                flags |= 1 << 0;
            if (message.flagged)
                flags |= 1 << 1;
            if (message.important)
                flags |= 1 << 2;
            if (message.has_attachment)
                flags |= 1 << 3;
            if (message.outgoing)
                flags |= 1 << 4;
            /* Optimistic moves / local drafts must survive RAM eviction. */
            if (message.local_only)
                flags |= 1 << 5;

            builder.append (message.uid);
            builder.append_c ('\t');
            builder.append (message.date.to_string ());
            builder.append_c ('\t');
            builder.append (flags.to_string ());
            builder.append_c ('\t');
            builder.append (message.msgid_hash.to_string ());
            builder.append_c ('\t');
            builder.append (header_cache_escape (message.subject));
            builder.append_c ('\t');
            builder.append (header_cache_escape (message.from));
            builder.append_c ('\t');
            /* List rows show the display name. The raw To/Cc (with the
             * mailbox) stays in this column so Sent harvest can suggest it. */
            builder.append (header_cache_escape (
                header_cache_address (message.to_header, message.to)
            ));
            builder.append_c ('\t');
            builder.append (header_cache_escape (
                header_cache_address (message.cc_header, message.cc)
            ));
            builder.append_c ('\t');
            builder.append (header_cache_escape (message.preview));
            builder.append_c ('\t');
            builder.append (header_cache_escape (message.conversation_key));
            builder.append_c ('\t');
            builder.append (format_msgid_refs (message.msgid_refs));
            builder.append_c ('\n');
        }

        try {
            FileUtils.set_contents (path, builder.str);
            Utils.sync_log_detail ("disk header cache wrote “%s” (%u headers)".printf (
                folder_name,
                messages.length
            ));
        } catch (Error e) {
            debug ("Could not write header list cache: %s", e.message);
        }
    }

    /* Prefer the hidden raw header. Display names alone have no mailbox. */
    private static string header_cache_address (string? stored, string? display) {
        if (stored != null && stored.strip ().length > 0)
            return stored;
        return display ?? "";
    }

    internal static string header_cache_escape (string? raw) {
        if (raw == null || raw.length == 0)
            return "";
        var text = Utils.replace_literal (raw, "\\", "\\\\");
        return Utils.replace_literal (Utils.replace_literal (text, "\t", "\\t"), "\n", "\\n");
    }

    internal static string header_cache_unescape (string raw) {
        var builder = new StringBuilder ();
        var escaped = false;
        unichar c;
        int index = 0;
        while (raw.get_next_char (ref index, out c)) {
            if (!escaped && c == '\\') {
                escaped = true;
                continue;
            }
            if (escaped) {
                if (c == 't')
                    builder.append_c ('\t');
                else if (c == 'n')
                    builder.append_c ('\n');
                else
                    builder.append_unichar (c);
                escaped = false;
                continue;
            }
            builder.append_unichar (c);
        }
        return builder.str;
    }

    private static uint64[] parse_msgid_refs (string raw) {
        if (raw.length == 0)
            return new uint64[0];
        var parts = raw.split (",");
        var refs = new uint64[parts.length];
        for (int i = 0; i < parts.length; i++)
            refs[i] = uint64.parse (parts[i]);
        return refs;
    }

    private static string format_msgid_refs (uint64[]? refs) {
        if (refs == null || refs.length == 0)
            return "";
        var builder = new StringBuilder ();
        for (int i = 0; i < refs.length; i++) {
            if (i > 0)
                builder.append_c (',');
            builder.append (refs[i].to_string ());
        }
        return builder.str;
    }

    private static string hide_key (Account account, Folder folder, string uid) {
        return "%s\n%s\n%s".printf (account.source_uid ?? account.uid, folder.full_name, uid);
    }

    private static string notification_token (Account account, Folder folder, Message message) {
        return "%s\x1f%s\x1f%s".printf (account.source_uid ?? account.uid, folder.full_name, message.uid);
    }

    private static bool parse_notification_token (
        string token,
        out string account_uid,
        out string folder_name,
        out string uid
    ) {
        account_uid = "";
        folder_name = "";
        uid = "";
        var parts = token.split ("\x1f", 3);
        if (parts.length < 3)
            return false;
        account_uid = parts[0];
        folder_name = parts[1];
        uid = parts[2];
        return account_uid.length > 0 && folder_name.length > 0 && uid.length > 0;
    }
}
