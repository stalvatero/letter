/* Mail.Window — folder header lists: storing, merging, high-water marks, server alignment, outbox and send hooks. */

public partial class Mail.Window {
    private GenericArray<Message> extra_thread_messages (Account account, Folder current) {
        var extras = new GenericArray<Message> ();

        var primary = headers_for_folder_scan (account, current);
        if (primary == null || primary.length == 0)
            return extras;

        /* Match related UIDs only (same approach as search related_thread_messages).
         * Scan other folders from RAM or Letter disk headers so Archive siblings
         * still join Inbox threads when conversation-view is on. */
        var hashes = new HashTable<string, uint8> (str_hash, str_equal);
        var keys = new HashTable<string, uint8> (str_hash, str_equal);
        var skip = new HashTable<string, uint8> (str_hash, str_equal);
        for (uint i = 0; i < primary.length; i++) {
            remember_thread_keys (primary[i], hashes, keys);
            skip.set (message_flag_key (primary[i]), 1);
        }

        var folders = folders_from_tree ();
        for (int pass = 0; pass < 2; pass++) {
            for (uint i = 0; i < folders.length; i++) {
                var folder = folders[i];
                if (folder.full_name == current.full_name)
                    continue;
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

    private void store_folder_messages (
        Account account,
        Folder folder,
        GenericArray<Message> messages,
        HashTable<string, uint8>? known_uids = null,
        bool persist_disk = true,
        bool accept_empty = false,
        bool accept_server_shrink = false,
        bool announce_arrivals = true
    ) {
        if (messages.length > 0)
            first_mail_seen (account);
        var key = message_cache_key (account, folder);
        var previous = this.message_cache.get (key);
        var known = known_uids;
        if (known == null) {
            known = new HashTable<string, uint8> (str_hash, str_equal);
            if (previous != null) {
                for (uint i = 0; i < previous.length; i++)
                    known.set (previous[i].uid, 1);
            }
        }
        /* Always drop locally-hidden (archived/moved pending flush) so Camel
         * summaries and disk header caches cannot resurrect them. */
        var visible = visible_messages (account, folder, messages);
        var graph_authoritative = (accept_empty || accept_server_shrink)
            && account.backend_name == "letter-graph";
        /* Graph MERGE-SAFE (Regole Globali R4):
         * - accept_empty (Empty Trash/Spam / peer emptied): wipe optimistic and
         *   do not resurrect local_only — that fixed Trash/Inbox ghosts.
         * - authoritative non-empty: keep pending/local_only/optimistic until
         *   Graph shows the same msgid (or flush retires them). Wiping them
         *   here caused the Archive flash (paint → Graph before flush → empty). */
        if (graph_authoritative && accept_empty) {
            this.optimistic_dest_headers.remove (key);
            this.grouped_list_cache.remove (key);
        } else {
            /* Keep optimistic local headers when a disk/Camel/Graph list replaces
             * RAM before the move has been flushed (I4 / F5 / sync). */
            if (previous != null)
                visible = merge_pending_local_headers (previous, visible);
            visible = ensure_optimistic_dest_headers (account, folder, visible);
        }
        if (account.backend_name == "letter-graph") {
            if (previous != null)
                preserve_local_thread_refs (previous, visible);
            visible = dedupe_graph_headers_by_msgid (visible);
            visible = drop_resolved_local_sends (visible);
        }
        /* Scale-based shrink guard. accept_empty is a finished server walk
         * that returned no UIDs (Empty Trash / emptied elsewhere) — must
         * replace the list, not merge the old index back. accept_server_shrink
         * is a finished authoritative refresh (other client / Important). */
        if (accept_empty
            && previous != null
            && previous.length > 0
            && visible.length == 0) {
            Utils.sync_log (
                "header cache accept empty “%s” (cleared %u)".printf (
                    folder.name,
                    previous.length
                )
            );
        } else if (previous != null
            && HeaderListPolicy.ram_cache_refuses_shrink (
                previous.length,
                visible.length,
                header_high_water (account, folder),
                MailCache.HEADER_LIST_LARGE,
                (uint) LARGE_HEADER_GAP,
                accept_server_shrink
            )) {
            var kept = previous.length;
            visible = merge_header_lists_keep (previous, visible);
            Utils.sync_log (
                "RAM header cache skip shrink “%s” (keep %u, reject %u)".printf (
                    folder.name,
                    kept,
                    messages.length
                )
            );
        } else if (accept_server_shrink
            && previous != null
            && visible.length < previous.length) {
            Utils.sync_log (
                "header cache accept shrink “%s” (%u ← %u)".printf (
                    folder.name,
                    visible.length,
                    previous.length
                )
            );
        }
        var before_retired = visible.length;
        if (this.mail_session != null)
            visible = this.mail_session.without_retired_moves (account, folder, visible);
        var retired_drop = visible.length < before_retired;
        /* Tip-merge / local-archive appends land at the end; keep newest-first
         * so Archive (and every large list) is not scrolled “alla rinfusa”. */
        sort_messages_by_date (visible);
        this.message_cache.set (key, visible);
        touch_message_cache_key (key);
        /* Authoritative shrink must lower the watermark or the next tip will
         * still think Letter owns the pre-delete high-water. */
        if (accept_server_shrink || accept_empty) {
            clear_header_high_water (account, folder);
            note_header_high_water (account, folder, visible.length);
        } else {
            note_header_high_water (account, folder, visible.length);
        }
        int total;
        int unread;
        message_counts (visible, out total, out unread);
        /* An empty *local* summary must not wipe server-derived tree badges
         * (common for Trash on first open before align). Keep prior counts.
         * accept_empty is a finished server walk that returned no UIDs. */
        if (accept_empty || graph_authoritative
            || visible.length > 0 || (folder.total <= 0 && folder.unread <= 0)) {
            apply_folder_counts_from_list (account, folder, total, unread, visible.length);
            refresh_folder_badge (folder);
        }
        if (is_current_folder (folder) && this.search_text.length == 0)
            display_messages (account, folder, visible);
        else
            queue_conversation_refresh ();
        maybe_harvest_sent_recipients (account, folder, visible);
        sync_bookmarks_folder ();
        sync_important_markers ();
        if (announce_arrivals && known.length > 0)
            notify_new_arrivals (account, folder, visible, known);
        /* Finished Graph until-done: remember totalItemCount so msgid dedupe
         * (local count under Graph total) does not force a full re-walk. */
        if (persist_disk && account.backend_name == "letter-graph"
            && (accept_empty || accept_server_shrink)
            && folder.server_total >= 0) {
            var close = folder.server_total == 0
                || (int) visible.length + LARGE_HEADER_GAP >= folder.server_total;
            /* A finished delta used to record totalItemCount here while the
             * list still held a few hundred headers. That froze Archive. */
            if (accept_empty || close)
                save_graph_synced_total (account, folder, folder.server_total);
        }
        if (accept_empty && visible.length == 0)
            clear_header_high_water (account, folder);
        if (persist_disk && accept_empty && visible.length == 0) {
            /* Write now. A debounced save of the previous list, or a
             * click before the 1.5s timer, would put the old index back. */
            persist_empty_header_list_now (account, folder);
        } else if (retired_drop || (persist_disk && accept_server_shrink)
            || (persist_disk && graph_authoritative)) {
            /* Retired moves, finished Important, and authoritative server
             * shrinks (other client / Empty Trash) write now so the next
             * open cannot resurrect the longer index. */
            persist_trusted_header_list_now (account, folder, visible);
        } else if (persist_disk) {
            /* Never overwrite a larger on-disk header list with a Camel/Graph
             * partial — that dropped Archive from ~6k back to ~2.7k across
             * restarts while body cache (GiB) still looked full. */
            var prev_n = previous != null ? previous.length : 0;
            var disk_n = disk_header_list_count (account, folder);
            var floor = uint.max (prev_n, disk_n);
            var water = header_high_water (account, folder);
            var catastrophic = floor >= MailCache.HEADER_LIST_LARGE
                && visible.length + LARGE_HEADER_GAP < floor
                && (water == 0 || visible.length + LARGE_HEADER_GAP < water);
            if (catastrophic) {
                Utils.sync_log_detail (
                    "disk header cache skip shrink “%s” (%u ← floor %u ram %u disk %u, watermark %u)".printf (
                        folder.name,
                        visible.length,
                        floor,
                        prev_n,
                        disk_n,
                        water
                    )
                );
            } else if (visible.length == 0
                && !accept_empty
                && (folder.total > 0 || folder.unread > 0 || folder.server_total > 0)) {
                /* Hydrate/partial must not persist “empty” over a STATUS count
                 * (Hotmail Trash wrote 0 while until-done was still walking). */
                Utils.sync_log_detail (
                    "disk header cache skip empty write “%s” (tree total %d)".printf (
                        folder.name,
                        int.max (folder.total, folder.server_total)
                    )
                );
            } else if (account.backend_name == "letter-graph"
                && visible.length > (previous != null ? previous.length : 0)) {
                /* Graph until-done chunks: write now so a quit mid-Archive
                 * keeps the grown index (debounce used to re-save the old
                 * count and the next launch re-walked from the head). */
                persist_trusted_header_list_now (account, folder, visible);
            } else {
                queue_header_list_cache_save (account, folder, visible);
            }
        }
        enforce_message_cache_ceiling ();
    }

    /* Drop persisted optimistic / pre-move rows that Graph totalItemCount
     * already says are gone — otherwise open paints a ghost until align. */
    private GenericArray<Message> scrub_graph_disk_headers (
        Account account,
        Folder folder,
        GenericArray<Message> disk
    ) {
        var list = dedupe_graph_headers_by_msgid (disk);
        if (folder.server_total < 0)
            return list;
        if (folder.server_total == 0) {
            if (list.length == 0)
                return list;
            Utils.sync_log (
                "graph disk scrub “%s” — drop %u (server_total 0)".printf (
                    folder.name, list.length
                )
            );
            return new GenericArray<Message> ();
        }
        if ((int) list.length <= folder.server_total)
            return list;
        var kept = new GenericArray<Message> ();
        for (uint i = 0; i < list.length; i++) {
            if (list[i].local_only)
                continue;
            kept.add (list[i]);
        }
        if (kept.length == list.length)
            return list;
        Utils.sync_log (
            "graph disk scrub “%s” — drop local_only (%u → %u, server %d)".printf (
                folder.name, list.length, kept.length, folder.server_total
            )
        );
        return kept;
    }

    /* Graph move mints a new id; Letter may briefly hold both the optimistic
     * pre-move UID and the server id (same Message-ID). Keep the newest
     * non-local_only row so the heading matches the conversation list. */
    private static GenericArray<Message> dedupe_graph_headers_by_msgid (
        GenericArray<Message> messages
    ) {
        if (messages.length < 2)
            return messages;
        var best = new HashTable<string, Message> (str_hash, str_equal);
        var order = new GenericArray<string> ();
        for (uint i = 0; i < messages.length; i++) {
            var message = messages[i];
            if (message.msgid_hash == 0) {
                order.add ("uid:" + (message.uid ?? "%u".printf (i)));
                best.set (order[order.length - 1], message);
                continue;
            }
            var key = message.msgid_hash.to_string ();
            var prior = best.get (key);
            if (prior == null) {
                best.set (key, message);
                order.add (key);
                continue;
            }
            var prefer = message;
            if (prior.local_only && !message.local_only)
                prefer = message;
            else if (!prior.local_only && message.local_only)
                prefer = prior;
            else if (message.date >= prior.date)
                prefer = message;
            else
                prefer = prior;
            best.set (key, prefer);
        }
        if (order.length == messages.length)
            return messages;
        var out = new GenericArray<Message> ();
        for (uint i = 0; i < order.length; i++)
            out.add (best.get (order[i]));
        return out;
    }

    /* Keep every prior header; append UIDs present only in incoming (tips).
     * Overlay attachment/seen/flagged from the tip onto matching prior UIDs so
     * F5 can promote paperclips without replacing the whole large list. */
    private static GenericArray<Message> merge_header_lists_keep (
        GenericArray<Message> previous,
        GenericArray<Message> incoming
    ) {
        var have = new HashTable<string, Message> (str_hash, str_equal);
        var result = new GenericArray<Message> ();
        for (uint i = 0; i < previous.length; i++) {
            result.add (previous[i]);
            if (previous[i].uid != null && previous[i].uid.length > 0)
                have.set (previous[i].uid, previous[i]);
        }
        for (uint i = 0; i < incoming.length; i++) {
            var uid = incoming[i].uid;
            if (uid == null || uid.length == 0)
                continue;
            var prior = have.get (uid);
            if (prior != null) {
                if (incoming[i].has_attachment)
                    prior.has_attachment = true;
                prior.seen = incoming[i].seen;
                prior.flagged = incoming[i].flagged;
                if (incoming[i].msgid_hash != 0)
                    prior.msgid_hash = incoming[i].msgid_hash;
                if (incoming[i].conversation_key != null
                    && incoming[i].conversation_key.length > 0)
                    prior.conversation_key = incoming[i].conversation_key;
                if (incoming[i].to != null && incoming[i].to.length > 0)
                    prior.to = incoming[i].to;
                if (incoming[i].outgoing) {
                    prior.outgoing = true;
                    if (prior.to != null && prior.to.length > 0)
                        prior.list_address = prior.to;
                }
                continue;
            }
            have.set (uid, incoming[i]);
            result.add (incoming[i]);
        }
        return result;
    }

    /* Re-attach optimistic move/draft headers missing from a disk/Camel list. */
    private static GenericArray<Message> merge_pending_local_headers (
        GenericArray<Message> previous,
        GenericArray<Message> incoming
    ) {
        var have = new HashTable<string, uint8> (str_hash, str_equal);
        for (uint i = 0; i < incoming.length; i++) {
            if (incoming[i].uid != null && incoming[i].uid.length > 0)
                have.set (incoming[i].uid, 1);
        }

        for (uint i = 0; i < previous.length; i++) {
            var message = previous[i];
            if (!message.local_only && !message.is_placeholder)
                continue;
            if (message.uid == null || message.uid.length == 0 || have.contains (message.uid))
                continue;
            /* Server Sent/Drafts row already landed — drop local-sent-* twin. */
            if (incoming_has_outgoing_send (incoming, previous, message))
                continue;
            have.set (message.uid, 1);
            incoming.add (message);
        }
        return incoming;
    }

    private static bool incoming_has_outgoing_send (
        GenericArray<Message> incoming,
        GenericArray<Message> locals,
        Message candidate
    ) {
        for (uint i = 0; i < incoming.length; i++) {
            if (candidate.msgid_hash != 0
                && candidate.msgid_hash == incoming[i].msgid_hash
                && !incoming[i].is_placeholder)
                return true;
            if (Conversation.server_replaces_local (candidate, incoming[i], locals, incoming))
                return true;
        }
        return false;
    }

    /* Graph sendMail (forwards) assigns a new conversationId and the header
     * tip does not carry References. The local-sent row still points at the
     * parent Message-ID; keep that link on the server row, including across
     * a later full refresh that builds new header objects. */
    private static void preserve_local_thread_refs (
        GenericArray<Message> previous,
        GenericArray<Message> incoming
    ) {
        var by_uid = new HashTable<string, Message> (str_hash, str_equal);
        for (uint i = 0; i < previous.length; i++) {
            var uid = previous[i].uid;
            if (uid != null && uid.length > 0)
                by_uid.set (uid, previous[i]);
        }
        for (uint i = 0; i < incoming.length; i++) {
            var uid = incoming[i].uid;
            if (uid == null || uid.length == 0)
                continue;
            var prior = by_uid.get (uid);
            if (prior != null)
                copy_thread_refs_if_empty (prior, incoming[i]);
        }
        for (uint i = 0; i < previous.length; i++) {
            var local = previous[i];
            if (local.uid == null || !local.uid.has_prefix ("local-sent-"))
                continue;
            if (local.msgid_refs == null || local.msgid_refs.length == 0)
                continue;
            for (uint j = 0; j < incoming.length; j++) {
                var other = incoming[j];
                if (!Conversation.server_replaces_local (local, other, previous, incoming))
                    continue;
                copy_thread_refs_if_empty (local, other);
                break;
            }
        }
    }

    private static void copy_thread_refs_if_empty (Message from, Message into) {
        if (into.msgid_refs != null && into.msgid_refs.length > 0)
            return;
        if (from.msgid_refs == null || from.msgid_refs.length == 0)
            return;
        uint64[] refs = new uint64[from.msgid_refs.length];
        for (uint i = 0; i < from.msgid_refs.length; i++)
            refs[i] = from.msgid_refs[i];
        into.msgid_refs = refs;
    }

    /* local-sent-* after the Graph Sent row arrives — keep the server UID. */
    private static GenericArray<Message> drop_resolved_local_sends (
        GenericArray<Message> messages
    ) {
        if (messages.length < 2)
            return messages;
        var drop = new HashTable<string, uint8> (str_hash, str_equal);
        for (uint i = 0; i < messages.length; i++) {
            var local = messages[i];
            if (!local.is_placeholder)
                continue;
            for (uint j = 0; j < messages.length; j++) {
                if (i == j)
                    continue;
                var other = messages[j];
                if (other.is_placeholder)
                    continue;
                if (!Conversation.server_replaces_local (local, other, messages))
                    continue;
                if (local.uid != null)
                    drop.set (local.uid, 1);
                break;
            }
        }
        if (drop.size () == 0)
            return messages;
        var kept = new GenericArray<Message> ();
        for (uint i = 0; i < messages.length; i++) {
            var uid = messages[i].uid;
            if (uid != null && drop.contains (uid))
                continue;
            kept.add (messages[i]);
        }
        return kept;
    }

    private bool folder_skips_body_prefetch (Folder folder) {
        /* Preferences body window applies to every real folder (Inbox, Archive,
         * Sent, Trash, Junk, custom). Only skip virtual UI nodes. */
        return folder.is_virtual_view || folder.is_gmail_namespace;
    }

    /* Objective scale: known headers (RAM, disk index, high-water, tree hint).
     * Used for list UX and shrink protection — not folder kind/name. */
    private uint folder_known_header_scale (Account account, Folder folder) {
        uint n = 0;
        var cached = this.message_cache.get (message_cache_key (account, folder));
        if (cached != null)
            n = cached.length;
        n = uint.max (n, disk_header_list_count (account, folder));
        n = uint.max (n, header_high_water (account, folder));
        if (folder.total > 0)
            n = uint.max (n, (uint) folder.total);
        return n;
    }

    private bool folder_is_large (Account account, Folder folder) {
        return folder_known_header_scale (account, folder) >= MailCache.HEADER_LIST_LARGE;
    }

    /* Special-use roles in the tree (sync rank, watch_new_mail under Archive…).
     * Distinct from folder_is_large (header count). */
    private static bool folder_is_bulk_storage (Folder folder) {
        return MailCache.folder_is_heavy (folder)
            || folder.kind == FolderKind.SENT;
    }

    private void note_header_high_water (Account account, Folder folder, uint count) {
        if (count == 0)
            return;
        /* Always consult disk first — otherwise the first in-memory note can
         * overwrite a higher persisted watermark with a partial list. */
        var prev = header_high_water (account, folder);
        if (count > prev) {
            this.header_count_high_water.set (message_cache_key (account, folder), count);
            save_header_high_water (account, folder, count);
        }
    }

    private uint header_high_water (Account account, Folder folder) {
        var key = message_cache_key (account, folder);
        if (this.header_count_high_water.contains (key))
            return this.header_count_high_water.get (key);
        var disk = load_header_high_water (account, folder);
        if (disk > 0)
            this.header_count_high_water.set (key, disk);
        return disk;
    }

    private static string header_high_water_file (Account account, Folder folder) {
        return MailCache.header_list_cache_file (
            account.source_uid ?? account.uid,
            folder.full_name
        ) + ".highwater";
    }

    private static uint load_header_high_water (Account account, Folder folder) {
        var path = header_high_water_file (account, folder);
        if (!FileUtils.test (path, FileTest.IS_REGULAR))
            return 0;
        string contents;
        try {
            FileUtils.get_contents (path, out contents);
        } catch (Error e) {
            return 0;
        }
        return (uint) int.parse (contents.strip ());
    }

    private static void save_header_high_water (Account account, Folder folder, uint count) {
        var path = header_high_water_file (account, folder);
        var dir = Path.get_dirname (path);
        try {
            File.new_for_path (dir).make_directory_with_parents ();
        } catch (Error e) {
            if (!(e is IOError.EXISTS)) {
                debug ("Could not write header high-water: %s", e.message);
                return;
            }
        }
        try {
            FileUtils.set_contents (path, "%u\n".printf (count));
        } catch (Error e) {
            debug ("Could not write header high-water: %s", e.message);
        }
    }

    private void clear_header_high_water (Account account, Folder folder) {
        this.header_count_high_water.set (message_cache_key (account, folder), 0);
        save_header_high_water (account, folder, 0);
    }

    /* Empty Trash / a finished server walk at zero. Cancels a pending save of
     * the previous list so that snapshot cannot land after this write. */
    private void persist_empty_header_list_now (Account account, Folder folder) {
        var key = message_cache_key (account, folder);
        var existing = this.header_cache_save_sources.get (key);
        if (existing != 0) {
            Source.remove (existing);
            this.header_cache_save_sources.remove (key);
        }
        clear_header_high_water (account, folder);
        save_header_list_cache (
            account.source_uid ?? account.uid,
            folder.full_name,
            folder.name,
            new GenericArray<Message> ()
        );
    }

    /* Finished Gmail Important refresh. Cancels a pending save of the longer
     * list and lowers the high-water to the list just accepted. */
    private void persist_trusted_header_list_now (
        Account account,
        Folder folder,
        GenericArray<Message> messages
    ) {
        var key = message_cache_key (account, folder);
        var existing = this.header_cache_save_sources.get (key);
        if (existing != 0) {
            Source.remove (existing);
            this.header_cache_save_sources.remove (key);
        }
        save_header_list_cache (
            account.source_uid ?? account.uid,
            folder.full_name,
            folder.name,
            messages,
            true
        );
        this.header_count_high_water.set (key, messages.length);
        save_header_high_water (account, folder, messages.length);
    }

    private static bool folder_is_incoming_watch (Folder folder) {
        if (folder.is_virtual_view || folder.is_gmail_namespace)
            return false;
        if (folder_is_bulk_storage (folder))
            return false;
        return folder.watch_new_mail || folder.kind == FolderKind.INBOX;
    }

    private async void hydrate_folder_headers (Account account, Folder folder, Cancellable cancellable) {
        if (this.mail_session == null || folder.is_virtual_view)
            return;

        var key = message_cache_key (account, folder);
        var existing = this.message_cache.get (key);
        if (existing != null && existing.length > 0) {
            if (!yield headers_lag_camel_summary (account, folder, existing.length, cancellable))
                return;
            Utils.sync_log (
                "RAM header cache stale “%s” (%u) — rebuilding from Camel".printf (
                    folder.name,
                    existing.length
                )
            );
        } else {
            /* Prefer Letter's on-disk header list (instant) over walking Camel's
             * full summary — unless that list lags far behind Camel's local UIDs. */
            var from_disk = load_header_list_cache (account, folder);
            if (from_disk != null && from_disk.length > 0) {
                note_header_high_water (account, folder, from_disk.length);
                var live = this.message_cache.get (key);
                if (live != null && live.length > 0) {
                    if (this.mail_session.header_sync_busy) {
                        /* Keep disk/RAM list; Camel lag check waits for the lock. */
                        return;
                    }
                    if (!yield headers_lag_camel_summary (account, folder, live.length, cancellable))
                        return;
                } else {
                    store_folder_messages (account, folder, from_disk, null, false);
                    Utils.sync_log_detail ("disk header cache hit “%s” → %u headers".printf (
                        folder.name,
                        from_disk.length
                    ));
                    if (this.mail_session.header_sync_busy) {
                        /* Usable list is on screen; defer Camel rebuild. */
                        return;
                    }
                    if (!yield headers_lag_camel_summary (account, folder, from_disk.length, cancellable))
                        return;
                    Utils.sync_log_detail (
                        "disk header cache stale “%s” (%u) — rebuilding from Camel".printf (
                            folder.name,
                            from_disk.length
                        )
                    );
                }
            }
        }

        var t0 = Utils.sync_tick ();
        try {
            var prior = this.message_cache.get (key);
            var cached = yield this.mail_session.list_messages (
                account,
                folder,
                false,
                cancellable,
                is_current_folder (folder),
                prior
            );
            if (cancellable.is_cancelled () || !is_current_account (account))
                return;
            /* Incomplete Graph waves shrink Camel's local summary. Never replace
             * a larger Letter list with that partial walk — that emptied Archive
             * after a good disk/RAM align. */
            prior = this.message_cache.get (key);
            if (prior != null
                && prior.length >= MailCache.HEADER_LIST_LARGE
                && cached.length + LARGE_HEADER_GAP < prior.length) {
                Utils.sync_log_detail (
                    "disk hydrate “%s” skip Camel shrink (%u ← %u)".printf (
                        folder.name,
                        cached.length,
                        prior.length
                    )
                );
                return;
            }
            store_folder_messages (account, folder, cached);
            Utils.sync_log_detail ("disk hydrate “%s” %s → %u headers".printf (
                folder.name,
                Utils.sync_ms (t0),
                cached.length
            ));
        } catch (Error e) {
            if (e is IOError.CANCELLED)
                return;
            Utils.sync_log ("disk hydrate “%s” FAILED %s: %s".printf (
                folder.name,
                Utils.sync_ms (t0),
                e.message
            ));
            debug ("Mailbox headers %s: %s", folder.name, e.message);
        }
    }

    /* True when Letter's header list is far behind Camel's local UID summary. */
    private async bool headers_lag_camel_summary (
        Account account,
        Folder folder,
        uint header_count,
        Cancellable? cancellable
    ) {
        if (this.mail_session == null)
            return false;
        try {
            var camel_total = yield this.mail_session.local_uid_count (account, folder, cancellable);
            if (cancellable != null && cancellable.is_cancelled ())
                return false;
            /* Drafts / Sent grow by one on compose save — the bulk incompleteness
             * heuristic would miss a single new UID and leave the list stale. */
            var lag = false;
            if (folder.kind == FolderKind.DRAFTS || folder.kind == FolderKind.SENT)
                lag = camel_total > (int) header_count;
            else
                lag = folder_summary_looks_incomplete (camel_total, header_count);
            if (!lag)
                return false;
            folder.total = int.max (folder.total, camel_total);
            refresh_folder_badge (folder);
            return true;
        } catch (Error e) {
            if (!(e is IOError.CANCELLED))
                debug ("Camel uid count %s: %s", folder.name, e.message);
            return false;
        }
    }

    private async void align_folder_with_server (
        Account account,
        Folder folder,
        Cancellable cancellable,
        bool high = false,
        uint refresh_timeout_seconds = 0
    ) {
        if (this.mail_session == null)
            return;

        var key = message_cache_key (account, folder);
        var cached = this.message_cache.get (key);
        var known = snapshot_uids (cached);
        var current = is_current_folder (folder);
        var t0 = Utils.sync_tick ();
        this.camel_align_until_done =
            refresh_timeout_seconds == MailCache.REFRESH_INFO_FORCE_UNTIL_DONE;
        var budget = refresh_timeout_seconds == MailCache.REFRESH_INFO_SKIP
            ? "skip"
            : (refresh_timeout_seconds == 0 ? "default" : "%us".printf (refresh_timeout_seconds));
        Utils.sync_log_detail ("align “%s” begin (watch=%s high=%s budget=%s had=%u)".printf (
            folder.name,
            current ? "current" : "bg",
            high ? "yes" : "no",
            budget,
            cached != null ? cached.length : 0
        ));
        try {
            var messages = yield this.mail_session.list_messages (
                account,
                folder,
                true,
                cancellable,
                current,
                cached,
                high,
                refresh_timeout_seconds
            );
            if (cancellable.is_cancelled () || !is_current_account (account))
                return;
            /* Same array reference ⇒ UID set unchanged; flags may still have
             * been refreshed in-place by merge. Keep badges/UI cache-first. */
            if (messages == cached) {
                touch_message_cache_key (key);
                int total;
                int unread;
                message_counts (cached, out total, out unread);
                apply_folder_counts_from_list (account, folder, total, unread, cached.length);
                refresh_folder_badge (folder);
                if (current && this.search_text.length == 0)
                    queue_conversation_refresh ();
                Utils.sync_log_detail ("align “%s” unchanged %s (flags/badges refreshed)".printf (
                    folder.name,
                    Utils.sync_ms (t0)
                ));
                return;
            }
            /* Finished + backend authoritative = source of truth (other clients win).
             * Camel: summary caught up. letter-imap: finished folder-sync walk.
             * letter-graph: any finished walk (!incomplete) is Graph truth —
             * totalItemCount and the message list agree; do not require the
             * Camel “summary caught up” bit (always false on Graph). */
            var accept_authoritative =
                refresh_timeout_seconds != MailCache.REFRESH_INFO_SKIP
                && !this.mail_session.last_list_refresh_incomplete
                && !this.mail_session.last_list_refresh_failed
                && (account.backend_name == "letter-graph"
                    || this.mail_session.last_list_refresh_authoritative);
            /* Graph: empty list while totalItemCount > 0 is a glitch / race —
             * never treat as authoritative empty (keeps badge, blanks the list). */
            if (accept_authoritative
                && messages.length == 0
                && account.backend_name == "letter-graph"
                && folder.server_total > 0) {
                Utils.sync_log_detail (
                    "align “%s” empty vs Graph total %d — not authoritative".printf (
                        folder.name,
                        folder.server_total
                    )
                );
                accept_authoritative = false;
            }
            var accept_empty = accept_authoritative && messages.length == 0;
            var accept_important = messages.length > 0
                && HeaderListPolicy.trust_gmail_important_refresh (
                    account.kind,
                    folder.kind,
                    this.mail_session.last_list_refresh_authoritative
                );
            store_folder_messages (
                account,
                folder,
                messages,
                known,
                true,
                accept_empty,
                accept_authoritative || accept_important
            );
            var stored = this.message_cache.get (key);
            if (account.backend_name == "letter-graph"
                && stored != null
                && !this.mail_session.last_list_refresh_incomplete
                && !this.mail_session.last_list_refresh_failed)
                note_graph_catalog_floor (
                    account,
                    folder,
                    messages.length,
                    stored.length
                );
            Utils.sync_log_detail ("align “%s” ok %s → %u headers (stored %u)".printf (
                folder.name,
                Utils.sync_ms (t0),
                messages.length,
                stored != null ? stored.length : 0
            ));
            this.mail_session.release_transient_memory ();
            this.last_align_error = null;
        } catch (Error e) {
            if (Utils.is_cancelled_error (e))
                return;
            this.last_align_error = e.message;
            Utils.sync_log ("align “%s” FAILED %s: %s".printf (folder.name, Utils.sync_ms (t0), e.message));
            debug ("Mailbox sync %s: %s", folder.name, e.message);
        }
    }

    /* Align failed (or finished with no list): never leave the full-page
     * “Aligning local cache” spinner up after folder sync says finished. */
    private void present_folder_sync_failure (Account account, Folder folder, string? raw_message) {
        if (!is_current_account (account) || !is_current_folder (folder))
            return;
        var error_message = raw_message != null ? Utils.readable_sync_error (raw_message) : null;
        var cached = this.message_cache.get (message_cache_key (account, folder));
        if (cached != null && cached.length > 0) {
            display_messages (account, folder, cached);
            if (error_message != null && error_message.length > 0)
                show_toast (_("Could not refresh “%s”: %s").printf (folder.name, error_message));
            return;
        }
        var detail = (error_message != null && error_message.length > 0)
            ? error_message
            : _("Sync finished without a message list.");
        show_conversation_placeholder (
            _("Could not load “%s”").printf (folder.name),
            detail
        );
        show_toast (_("Could not refresh “%s”: %s").printf (folder.name, detail));
    }

    private bool begin_camel_align_slice (Folder folder, bool user_force) {
        /* A second slice waits. Send and the sync timer cancel a long
         * until-done themselves; Graph until-done persists each chunk. */
        if (this.camel_align_busy) {
            Utils.sync_log_detail (
                "camel align refuse begin “%s” — already busy on “%s” (no mid-slice cancel)".printf (
                    folder.name,
                    this.camel_align_name ?? "?"
                )
            );
            return false;
        }

        this.camel_align_busy = true;
        this.camel_align_name = folder.name;
        this.camel_align_full_name = folder.full_name;
        this.camel_align_user_force = user_force;
        this.camel_align_had_headers = 0;
        var account = this.selected_account;
        if (account != null) {
            var cached = this.message_cache.get (message_cache_key (account, folder));
            if (cached != null)
                this.camel_align_had_headers = cached.length;
        }
        this.camel_align_cancellable = new Cancellable ();
        var why = user_force ? "Update Folder" : this.sync_log_name;
        Utils.sync_log_detail (
            "camel align begin “%s” (%s, exclusive, had=%u)".printf (
                folder.name,
                why,
                this.camel_align_had_headers
            )
        );
        return true;
    }

    private void end_camel_align_slice () {
        if (!this.camel_align_busy)
            return;
        var why = this.camel_align_user_force ? "Update Folder" : this.sync_log_name;
        Utils.sync_log_detail (
            "camel align end “%s” (%s)".printf (
                this.camel_align_name ?? "?",
                why
            )
        );
        this.camel_align_busy = false;
        this.camel_align_name = null;
        this.camel_align_full_name = null;
        this.camel_align_cancellable = null;
        this.camel_align_user_force = false;
        this.camel_align_until_done = false;
    }

    /* Run a parked timer/F5 mail-check once Graph is free (settle or yield). */
    private void flush_parked_mail_check () {
        if (!this.mail_check_parked && !this.mail_check_wanted)
            return;
        if (this.camel_align_busy)
            return;
        var force = this.mail_check_parked_force_tree || this.mail_check_wanted;
        this.mail_check_parked = false;
        this.mail_check_parked_force_tree = false;
        this.mail_check_wanted = false;
        if (this.tearing_down)
            return;
        Utils.sync_log_detail (
            "mail check flush after camel align (%s)".printf (
                force ? "F5/manual" : "timer"
            )
        );
        schedule_mail_check.begin (force);
    }

    private void ensure_outbox_store () {
        var app = get_application () as Application;
        if (app == null || this.mail_session == null)
            return;
        if (app.outbox != null) {
            sync_outbox_folder ();
            return;
        }

        var store = new OutboxStore (this.mail_session);
        app.outbox = store;
        store.changed.connect (on_outbox_changed);
        store.item_sent.connect (on_outbox_item_sent);
        store.item_needs_attention.connect (on_outbox_needs_attention);
        store.start ();
        sync_outbox_folder ();
    }

    private void on_outbox_changed () {
        sync_outbox_folder ();
    }

    private void on_outbox_item_sent (PendingMail item) {
        dismiss_outbox_attention_toast (item.id);
        show_send_toast (_("Sent “%s”").printf (item.display_subject));
        sync_outbox_folder ();
    }

    private void on_outbox_needs_attention (PendingMail item, string message) {
        dismiss_send_lifecycle_toast ();
        dismiss_outbox_attention_toast (item.id);
        var toast = new Adw.Toast (
            Markup.escape_text (
                _("Could not send “%s”: %s").printf (item.display_subject, message)
            )
        ) {
            timeout = 0,
            priority = Adw.ToastPriority.HIGH,
            button_label = _("Outbox"),
        };
        toast.button_clicked.connect (() => {
            select_outbox_folder ();
        });
        toast.dismissed.connect (() => {
            if (this.outbox_attention_toasts.get (item.id) == toast)
                this.outbox_attention_toasts.remove (item.id);
        });
        this.outbox_attention_toasts.set (item.id, toast);
        this.toast_overlay.add_toast (toast);
        sync_outbox_folder ();
    }

    private void dismiss_outbox_attention_toast (string id) {
        Adw.Toast? toast = this.outbox_attention_toasts.take (id);
        toast?.dismiss ();
    }

    private void open_pending_compose (PendingMail item, bool from_outbox) {
        var app = get_application () as Application;
        if (app?.outbox == null || this.mail_session == null)
            return;

        Account? account = null;
        for (uint i = 0; i < app.accounts.items.get_n_items (); i++) {
            var a = app.accounts.items.get_item (i) as Account;
            if (a == null)
                continue;
            var uid = a.source_uid ?? a.uid;
            if (uid == item.account_uid) {
                account = a;
                break;
            }
        }
        if (account == null)
            account = this.selected_account;

        var attachments = app.outbox.load_outbox_attachments (item);
        var content = new MessageContent () {
            uid = item.id,
            subject = item.subject,
            to = item.to,
            cc = item.cc,
            bcc = item.bcc,
            html = item.html,
            plain_text = item.plain,
            message_id = item.reply_message_id,
            in_reply_to = item.reply_in_reply_to,
            attachments = attachments,
            high_priority = item.high_priority,
        };
        var compose = new ComposeWindow (
            app,
            this.mail_session,
            app.accounts,
            account,
            item.to,
            item.cc,
            item.subject,
            content,
            item.is_forward,
            item.bcc,
            true
        );
        compose.adopt_compose_id (item.id);
        if (from_outbox)
            app.outbox.delete_outbox_item (item.id);
        var thread = app.outbox.thread_content_for (item);
        if (thread != null)
            compose.set_thread_parent (thread);
        if (attachments.length > 0)
            compose.attach_pending_files (attachments);
        compose.present ();
    }

    private void on_send_starting () {
        this.send_in_progress = true;
        /* A long header walk has already saved each finished Graph page.
         * Cut it so the message can leave; the walk continues from that page.
         * A short tip is left running — send waits a moment for it. */
        if (this.camel_align_busy && this.camel_align_until_done
            && !this.camel_align_user_force
            && this.camel_align_cancellable != null
            && !this.camel_align_cancellable.is_cancelled ()) {
            this.sync_yielded_for_send = true;
            Utils.sync_log (
                "send interrupts header sync “%s” — page checkpoint kept".printf (
                    this.camel_align_name ?? "?"
                )
            );
            this.camel_align_cancellable.cancel ();
        } else if (this.camel_align_busy) {
            Utils.sync_log_detail (
                "send waiting — camel align “%s”".printf (
                    this.camel_align_name ?? "?"
                )
            );
        }
        this.send_status_token = show_sync_status (_("Sending…"));
    }

    private void on_send_finished () {
        var resume = this.sync_yielded_for_send;
        this.sync_yielded_for_send = false;
        this.send_in_progress = false;
        hide_sync_status (this.send_status_token);
        this.send_status_token = 0;
        if (this.tearing_down)
            return;
        if (resume) {
            if (this.mail_check_parked || this.mail_check_wanted)
                flush_parked_mail_check ();
            else
                schedule_mail_check.begin (false);
            return;
        }
        if (this.mail_check_parked || this.mail_check_wanted)
            flush_parked_mail_check ();
    }

    /* Preference window, not the 1500 tip. Newest-first: the index of the
     * first message older than body-cache-days, or the whole list when the
     * preference is “download all”. */
    private int body_prefetch_max_index (Account account, Folder folder) {
        var listed = this.message_cache.get (message_cache_key (account, folder));
        if (listed == null || listed.length == 0)
            return (int) MailCache.BODY_PREFETCH_TIP;
        return preference_body_horizon (listed, body_cache_days ());
    }

    private static int preference_body_horizon (GenericArray<Message> listed, int days) {
        if (days <= 0)
            return (int) listed.length;
        var cutoff = new DateTime.now_local ().add_days (-days).to_unix ();
        for (int i = 0; i < (int) listed.length; i++) {
            var date = listed[i].date;
            if (date > 0 && date < cutoff)
                return i;
        }
        return (int) listed.length;
    }

    private GenericArray<Folder> reuse_sidebar_folders (
        GenericArray<Folder> incoming,
        GenericArray<string> added
    ) {
        var current = folders_from_tree (false);
        var by_name = new HashTable<string, Folder> (str_hash, str_equal);
        for (uint i = 0; i < current.length; i++)
            by_name.set (current[i].full_name, current[i]);

        var resolved = new GenericArray<Folder> ();
        for (uint i = 0; i < incoming.length; i++) {
            var next = incoming[i];
            var existing = by_name.get (next.full_name);
            if (existing != null) {
                existing.name = next.name;
                existing.indent = next.indent;
                existing.flags = next.flags;
                existing.has_children = next.has_children;
                existing.watch_new_mail = next.watch_new_mail;
                var trust_graph = this.selected_account != null
                    && this.selected_account.backend_name == "letter-graph";
                if (next.server_total >= 0)
                    existing.server_total = next.server_total;
                if (next.server_unread >= 0)
                    existing.server_unread = next.server_unread;
                if (trust_graph) {
                    /* Graph totals may shrink after Outlook moves — never ratchet. */
                    if (next.total >= 0)
                        existing.total = next.total;
                    if (next.unread >= 0)
                        existing.unread = next.unread;
                } else {
                    if (next.total >= 0)
                        existing.total = int.max (next.total, existing.server_total);
                    if (next.unread >= 0)
                        existing.unread = next.server_unread >= 0
                            ? int.max (next.unread, next.server_unread)
                            : next.unread;
                }
                resolved.add (existing);
            } else {
                added.add (next.full_name);
                resolved.add (next);
            }
        }
        return resolved;
    }

    private int body_cache_days () {
        var days = this.settings.get_int ("body-cache-days");
        if (days > 0)
            days = days.clamp (60, 365);
        return days;
    }

    private void queue_conversation_refresh () {
        if (!this.conversation_view || this.search_text.length > 0 || this.selected_folder == null)
            return;

        var folder = this.selected_folder;
        if (showing_this_folder (folder) && open_folder_list_is_large ()) {
            if (this.conversation_grouping
                && this.conversation_grouping_folder == folder.full_name) {
                this.conversation_grouping_dirty = true;
                return;
            }
            schedule_quiet_regroup ();
            return;
        }

        if (this.conversation_index_source != 0)
            Source.remove (this.conversation_index_source);

        this.conversation_index_source = Timeout.add (200, () => {
            this.conversation_index_source = 0;
            redisplay_current_list ();
            return Source.REMOVE;
        });
    }

    private bool open_folder_list_is_large () {
        var account = this.selected_account;
        var folder = this.selected_folder;
        if (account == null || folder == null)
            return false;
        var cache = this.message_cache.get (message_cache_key (account, folder));
        return cache != null && cache.length >= MailCache.HEADER_LIST_LARGE;
    }

    /* One regroup of a list that is already showing. Further header slices
     * wait for this one; the next runs at most a few seconds later and reads
     * the latest cache. */
    private void schedule_quiet_regroup () {
        if (this.conversation_index_source != 0)
            return;

        var now = get_monotonic_time ();
        var wait_us = this.conversation_regroup_not_before - now;
        if (wait_us < 200 * 1000)
            wait_us = 200 * 1000;
        var ms = (uint) (wait_us / 1000);
        if (ms < 200)
            ms = 200;
        if (ms > 4000)
            ms = 4000;

        this.conversation_index_source = Timeout.add (ms, () => {
            this.conversation_index_source = 0;
            this.conversation_apply_quiet = true;
            redisplay_current_list ();
            this.conversation_apply_quiet = false;
            return Source.REMOVE;
        });
    }
}
