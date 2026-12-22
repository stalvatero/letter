/* Mail.Window — sync cursors, sync order, header alignment, body prefetch, startup refresh, message loading. */

public partial class Mail.Window {
    /* 0 inbox tree, 1 sent tree, 2 every other real folder, 3 trash and junk.
     * The group is the nearest ancestor role, not the folder's own name. */
    private static int sync_folder_group (GenericArray<Folder> folders, uint index) {
        uint idx = index;
        for (int guard = 0; guard < 64; guard++) {
            var folder = folders[idx];
            switch (folder.kind) {
                case FolderKind.INBOX:
                    return 0;
                case FolderKind.SENT:
                case FolderKind.ARCHIVE:
                case FolderKind.ALL:
                    /* Archive / All Mail with Sent — I1 must fill them before
                     * “other” so a cold click is cache-first, not empty. */
                    return 1;
                case FolderKind.TRASH:
                case FolderKind.JUNK:
                    return 3;
                default:
                    break;
            }
            if (folder.indent <= 0)
                return 2;
            bool found = false;
            for (int i = (int) idx - 1; i >= 0; i--) {
                if (folders[i].indent < folder.indent) {
                    idx = (uint) i;
                    found = true;
                    break;
                }
            }
            if (!found)
                return 2;
        }
        return 2;
    }

    private bool is_letter_imap_account (Account? account = null) {
        /* Name kept for call-site churn; means any Letter-owned engine. */
        return is_letter_engine_account (account);
    }

    private bool is_letter_engine_account (Account? account = null) {
        var a = account ?? this.selected_account;
        return a != null && Account.is_letter_engine_backend (a.backend_name);
    }

    /* full_cascade: letter-graph I1 (and its resume) walks Inbox → Sent/
     * Archive → other → Trash/Junk. Everything else (letter-graph I3, every
     * letter-imap pass) is the Inbox tree plus the open folder; Archive,
     * Sent and peer labels sync on click (I4) or Update Folder. A resumed
     * I1 must use the order its cursor was written with. */
    private GenericArray<Folder> sync_folder_order (bool full_cascade, string tag) {
        var source = folders_from_tree (false);
        var graph_full = full_cascade
            && this.selected_account != null
            && this.selected_account.backend_name == "letter-graph";
        if (is_letter_imap_account () && !graph_full) {
            var slim = new GenericArray<Folder> ();
            var seen = new HashTable<string, uint8> (str_hash, str_equal);
            Folder? open = this.selected_folder;
            for (uint i = 0; i < source.length; i++) {
                var folder = source[i];
                if (folder.is_virtual_view || folder.is_gmail_namespace)
                    continue;
                /* Group 0 = Inbox or descendant (indent / path), not flat labels. */
                if (sync_folder_group (source, i) != 0)
                    continue;
                if (seen.contains (folder.full_name))
                    continue;
                slim.add (folder);
                seen.set (folder.full_name, 1);
            }
            if (open != null
                && !open.is_virtual_view
                && !open.is_gmail_namespace
                && !seen.contains (open.full_name)) {
                slim.add (open);
                seen.set (open.full_name, 1);
            }
            Utils.sync_log (
                "%s order (inbox-tree scout tip): %u folder(s)".printf (tag, slim.length)
            );
            return slim;
        }

        var groups = new GenericArray<Folder>[4];
        for (int g = 0; g < 4; g++)
            groups[g] = new GenericArray<Folder> ();
        for (uint i = 0; i < source.length; i++) {
            var folder = source[i];
            if (folder.is_virtual_view || folder.is_gmail_namespace)
                continue;
            groups[sync_folder_group (source, i)].add (folder);
        }
        var ordered = new GenericArray<Folder> ();
        for (int g = 0; g < 4; g++) {
            for (uint i = 0; i < groups[g].length; i++)
                ordered.add (groups[g][i]);
        }
        Utils.sync_log (
            "%s order: inbox=%u sent/archive=%u other=%u trash/junk=%u".printf (
                tag,
                groups[0].length,
                groups[1].length,
                groups[2].length,
                groups[3].length
            )
        );
        return ordered;
    }

    private async bool refresh_sync_tree (SyncSession s, string tag) {
        var account = s.account;
        note_background_status (_("Checking folders…"));
        Utils.sync_log ("%s — refresh folder tree".printf (tag));
        GenericArray<Folder> folders;
        try {
            folders = yield this.mail_session.list_folders (account, s.cancellable, true);
        } catch (Error e) {
            if (!s.alive || Utils.is_cancelled_error (e))
                return false;
            Utils.sync_log ("%s — refresh folder tree failed: %s".printf (tag, e.message));
            /* Keep cached sidebar; drop any full-page align spinner left from open. */
            if (this.selected_folder != null)
                present_folder_sync_failure (account, this.selected_folder, e.message);
            else
                show_toast (_("Could not refresh folders: %s").printf (Utils.readable_sync_error (e.message)));
            return false;
        }
        if (!s.alive || !is_current_account (account) || folders.length == 0)
            return false;
        var added = new GenericArray<string> ();
        var resolved = reuse_sidebar_folders (folders, added);
        apply_folder_tree (resolved);
        remember_folder_tree (account, resolved);
        mark_inbox_tree_on_sidebar ();
        this.folder_tree_needs_refresh = false;
        Utils.sync_log (
            "%s — tree %s (%u folders)".printf (
                tag,
                added.length == 0 ? "unchanged" : "updated",
                resolved.length
            )
        );
        return true;
    }

    /* R1: queued moves and flags reach the server before Letter reads it.
     * Callers hold the header lane so no align runs meanwhile. */
    private async void flush_pending_before_sync (Account account, Folder? scope, string tag) {
        if (scope != null) {
            Utils.sync_log ("%s — scoped flush for “%s”".printf (tag, scope.name));
            yield this.mail_session.flush_pending_local_changes_for_folder (account, scope);
            return;
        }
        Utils.sync_log ("%s — flush pending moves/flags".printf (tag));
        yield this.mail_session.flush_pending_local_changes_async ();
    }

    /* Send goes before every header flow, and an opened message before the
     * background ones (P0). Update Folder waits for nobody. */
    private async void wait_for_foreground (SyncSession s, SyncMode mode) {
        if (mode == SyncMode.UPDATE)
            return;
        var logged = false;
        while (s.alive && !this.tearing_down
            && (this.send_in_progress || this.body_fetch_active)) {
            if (!logged) {
                Utils.sync_log_detail ("%s waits — %s".printf (
                    mode.label (),
                    this.send_in_progress ? "send in progress" : "opening a message"
                ));
                logged = true;
            }
            Timeout.add (300, wait_for_foreground.callback);
            yield;
        }
    }

    /* Hold the account's header lane for one piece of work (a flush or one
     * align slice). Release with s.lane.release (). False: session gone. */
    private async bool take_header_lane (SyncSession s, SyncMode mode) {
        while (s.alive && !this.tearing_down) {
            yield wait_for_foreground (s, mode);
            if (!s.alive || this.tearing_down)
                return false;
            if (!yield s.lane.acquire (mode.priority ()))
                return false;
            if (!s.alive || this.tearing_down) {
                s.lane.release ();
                return false;
            }
            /* A send or an open started while this waiter queued: go behind it. */
            if (mode != SyncMode.UPDATE && (this.send_in_progress || this.body_fetch_active)) {
                s.lane.release ();
                continue;
            }
            return true;
        }
        return false;
    }

    /* An opened message and search go ahead of background body downloads. */
    private async void wait_for_body_fetch (SyncSession s, string tag) {
        if (!this.body_fetch_active && !this.search_busy)
            return;
        var why = this.body_fetch_active ? "open body" : "search";
        Utils.sync_log_detail ("%s bodies paused — %s".printf (tag, why));
        while (s.alive && !this.tearing_down && (this.body_fetch_active || this.search_busy)) {
            Timeout.add (200, wait_for_body_fetch.callback);
            yield;
        }
    }

    private async void wait_if_sending (SyncSession s) {
        while (this.send_in_progress && s.alive && !this.tearing_down) {
            Timeout.add (300, wait_if_sending.callback);
            yield;
        }
    }

    /* The session for the account on screen; a new one after a switch. */
    private SyncSession? current_sync () {
        var account = this.selected_account;
        if (account == null)
            return null;
        if (this.sync != null && this.sync.alive && accounts_are_same (this.sync.account, account))
            return this.sync;
        this.sync?.retire ();
        this.sync = new SyncSession (account);
        return this.sync;
    }

    private void request_folder_sync (Folder folder) {
        if (folder.is_virtual_view || folder.is_gmail_namespace || folder.is_local_outbox)
            return;
        var account = this.selected_account;
        if (this.mail_session == null || account == null || account.kind == AccountKind.LOCAL || !account.has_mail)
            return;
        if (!network_is_available ())
            return;
        var s = current_sync ();
        if (s == null)
            return;
        var serial = ++s.folder_serial;
        Utils.sync_log ("folder sync — cache “%s”".printf (folder.name));
        run_folder_sync.begin (s, folder, serial);
    }

    /* I4: scoped flush, then this folder's headers, then its bodies first in
     * the body lane. Waits at most one slice of a running walk. */
    private async void run_folder_sync (SyncSession s, Folder folder, uint serial) {
        var account = s.account;
        const string TAG = "folder sync";
        s.folder_syncs++;
        try {
            if (!yield take_header_lane (s, SyncMode.FOLDER))
                return;
            if (serial != s.folder_serial || !is_current_folder (folder)) {
                s.lane.release ();
                return;
            }
            /* R4.1 — only jobs from/to this folder; the timer flushes the rest. */
            yield flush_pending_before_sync (account, folder, TAG);
            s.lane.release ();
            if (!s.alive || serial != s.folder_serial || !is_current_folder (folder))
                return;
            var result = yield align_folder_headers (s, account, folder, SyncMode.FOLDER, serial);
            if (!s.alive || serial != s.folder_serial || !is_current_folder (folder))
                return;
            if (result == AlignResult.DONE || result == AlignResult.OPEN)
                queue_folder_bodies (s, folder, true);
            Utils.sync_log ("folder sync finished “%s” (%s)".printf (folder.name, result.to_string ()));
        } finally {
            s.folder_syncs--;
        }
    }

    private async AlignResult align_folder_headers (
        SyncSession s,
        Account account,
        Folder folder,
        SyncMode mode,
        uint folder_serial = 0
    ) {
        /* Only what the user asked for counts as activity for the Graph
         * body worker; a background walk must not hold body downloads. */
        var letter_graph = account.backend_name == "letter-graph";
        GraphBodyWorker? body_worker = null;
        if (letter_graph && (mode == SyncMode.FOLDER || mode == SyncMode.UPDATE)
            && this.mail_session is RoutingMailBackend) {
            body_worker = ((RoutingMailBackend) this.mail_session).graph_body_worker (account);
            body_worker?.begin_interactive ();
        }
        try {
            return yield align_folder_headers_inner (s, account, folder, mode, letter_graph, folder_serial);
        } finally {
            body_worker?.end_interactive ();
        }
    }

    /* Primary mailbox retention (Online Archive) removes the oldest mail.
     * When Letter holds more headers than totalItemCount, drop rows older
     * than the oldest message still on the server. Newer rows stay; the
     * delta tip still picks up a head that moved. */
    private async void trim_graph_retention_tail (
        SyncSession s,
        Account account,
        Folder folder,
        GenericArray<Message> cached,
        string tag
    ) {
        if (!(this.mail_session is RoutingMailBackend))
            return;
        GraphFolderEdge? edge = null;
        try {
            edge = yield ((RoutingMailBackend) this.mail_session).graph_folder_edges (
                account,
                folder,
                s.cancellable
            );
        } catch (Error e) {
            if (!(e is IOError.CANCELLED) && !Utils.is_cancelled_error (e))
                Utils.sync_log (
                    "%s tail “%s” failed: %s".printf (tag, folder.name, e.message)
                );
            return;
        }
        if (edge == null || !s.alive)
            return;
        string? local_newest = null;
        int64 local_newest_date = 0;
        var kept = new GenericArray<Message> ();
        uint dropped = 0;
        for (uint i = 0; i < cached.length; i++) {
            var message = cached[i];
            if (message.date > local_newest_date) {
                local_newest_date = message.date;
                local_newest = message.uid;
            }
            if (!message.local_only
                && message.uid != edge.oldest_id
                && message.date > 0
                && message.date < edge.oldest_unix) {
                dropped++;
                continue;
            }
            kept.add (message);
        }
        if (dropped == 0)
            return;
        var head_same = local_newest != null && local_newest == edge.newest_id;
        Utils.sync_log (
            "graph tail “%s” — drop %u older than server tail (local %u → %u, Graph %d, head %s)".printf (
                folder.name,
                dropped,
                cached.length,
                kept.length,
                folder.server_total,
                head_same ? "same" : "moved"
            )
        );
        store_folder_messages (account, folder, kept, null, true, false, true);
    }

    private async AlignResult align_folder_headers_inner (
        SyncSession s,
        Account account,
        Folder folder,
        SyncMode mode,
        bool letter_graph,
        uint folder_serial
    ) {
        var tag = mode.label ();
        var user_force = mode == SyncMode.UPDATE;
        if (letter_graph && this.mail_session is RoutingMailBackend) {
            try {
                yield ((RoutingMailBackend) this.mail_session).refresh_graph_folder_counts (
                    account,
                    folder,
                    s.cancellable
                );
            } catch (Error e) {
                if (!(e is IOError.CANCELLED) && !Utils.is_cancelled_error (e))
                    Utils.sync_log (
                        "%s folder GET “%s” failed: %s".printf (tag, folder.name, e.message)
                    );
            }
            if (!s.alive)
                return AlignResult.CANCELLED;
        }
        var cached = this.message_cache.get (message_cache_key (account, folder));
        var warm = cached != null && cached.length > 0;
        /* Online Archive drops the oldest mail from the primary mailbox.
         * A surplus against totalItemCount is that tail, not a reason to
         * page the folder again. A page cursor still in progress is a
         * first walk: leave it alone. */
        if (letter_graph && warm && folder.server_total > 0
            && (int) cached.length > folder.server_total
            && !user_force
            && !graph_next_link_exists (account, folder)) {
            yield trim_graph_retention_tail (s, account, folder, cached, tag);
            if (!s.alive)
                return AlignResult.CANCELLED;
            cached = this.message_cache.get (message_cache_key (account, folder));
            warm = cached != null && cached.length > 0;
        }
        /* Graph: a finished catalog plus a delta checkpoint stays incremental.
         * IMAP still uses LARGE_HEADER_GAP slop. */
        var graph_already_walked = letter_graph
            && warm
            && folder.server_total >= 0
            && graph_folder_caught_up (account, folder, cached);
        var lag_status = is_letter_imap_account (account)
            && folder.server_total > 0
            && !graph_already_walked
            && (cached == null
                || cached.length == 0
                || (letter_graph
                    ? (int) cached.length < folder.server_total
                    : (int) cached.length + LARGE_HEADER_GAP < folder.server_total));
        /* Letter’s index is far ahead of STATUS — another client deleted mail
         * (or Empty Trash). Force until-done so the finished walk can replace
         * the cache; tip-merge alone never drops vanished UIDs.
         * Graph surplus is the Online Archive tail, cut above. */
        var server_shrunk = is_letter_imap_account (account)
            && !letter_graph
            && folder.server_total >= 0
            && warm
            && (int) cached.length > folder.server_total + LARGE_HEADER_GAP;
        /* asctime Date (Findomestic etc.) used to store unix=0 — re-walk once. */
        var undated_repair = is_letter_imap_account (account)
            && warm
            && header_list_needs_date_repair (cached);
        /* Update Folder always until-done (product rule). */
        var force_full = lag_status || server_shrunk || undated_repair || user_force;
        var graph_has_resume = letter_graph && graph_next_link_exists (account, folder);
        var graph_has_delta = letter_graph && graph_delta_link_exists (account, folder);
        var background = mode == SyncMode.STARTUP || mode == SyncMode.TIMER;
        /* With a saved @odata.deltaLink, I1/I3 tip is an incremental delta
         * round (upserts + @removed) — prefer that over until-done from
         * totalItemCount lag/shrink noise. Without .graph-delta, keep the
         * legacy soft tip that ignores Online Archive / msgid-dedupe skew. */
        var graph_soft_i1_i3 = letter_graph
            && warm
            && !user_force
            && !graph_has_resume
            && background;
        var graph_headers_short = letter_graph
            && cached != null
            && folder.server_total > 0
            && (int) cached.length + LARGE_HEADER_GAP < folder.server_total
            && !graph_catalog_capped (account, folder, cached)
            && !graph_dedupe_gap_sealed (account, folder, cached.length);
        if (graph_soft_i1_i3 && (lag_status || server_shrunk) && !undated_repair
            && !graph_headers_short) {
            Utils.sync_log_detail (
                graph_has_delta
                    ? "%s headers “%s” delta tip (checkpoint — lag/shrink via Graph delta, local %u Graph %d)".printf (
                        tag,
                        folder.name,
                        cached.length,
                        folder.server_total
                    )
                    : "%s headers “%s” soft tip (Graph warm — lag/shrink ignored on I1/I3, local %u Graph %d)".printf (
                        tag,
                        folder.name,
                        cached.length,
                        folder.server_total
                    )
            );
            force_full = false;
        }
        if (server_shrunk && force_full) {
            Utils.sync_log_detail (
                "%s headers “%s” server shrunk (STATUS %d ← Letter %u) — until-done".printf (
                    tag,
                    folder.name,
                    folder.server_total,
                    cached.length
                )
            );
        }
        /* letter-imap folder click: tip first so a cold 32k Trash paints the
         * newest heads before the until-done walk. Startup scout still goes
         * straight to until-done when lag_status (Importanti catch-up).
         * letter-graph I4 cold click / I1 cold folder: tip first so the list
         * paints and disk gets headers; then escalate until-done (chunked).
         * Update Folder skips tip and goes straight to until-done chunks.
         * letter-graph I3 (timer/F5) on a warm caught-up folder: tip only
         * (Regole Globali R3.2 / R3.3). */
        var graph_folder_until_done = letter_graph && user_force;
        var imap_open_tip_first = is_letter_imap_account (account)
            && !letter_graph
            && !user_force
            && mode == SyncMode.FOLDER;
        var graph_open_tip_first = letter_graph
            && !user_force
            && !warm
            && (mode == SyncMode.FOLDER || mode == SyncMode.STARTUP);
        /* Warm Graph lag on folder click: tip first, then escalate. */
        var graph_warm_tip_first = letter_graph
            && !user_force
            && warm
            && force_full
            && !graph_has_resume
            && mode == SyncMode.FOLDER;
        /* Empty on server + empty Letter: brief tip (SELECT→EXISTS 0), not a
         * full until-done queued behind Inbox. */
        var imap_empty_fast = is_letter_imap_account (account)
            && !letter_graph
            && !user_force
            && !warm
            && folder.server_total == 0;
        var use_tip = !graph_folder_until_done
            && !graph_has_resume
            && ((warm && !force_full)
                || imap_open_tip_first
                || graph_open_tip_first
                || graph_warm_tip_first
                || imap_empty_fast);
        var timeout = use_tip
            ? MailCache.REFRESH_INFO_BRIEF
            : MailCache.REFRESH_INFO_FORCE_UNTIL_DONE;
        var slice_mode = use_tip ? "tip" : "until-done";
        if (undated_repair)
            Utils.sync_log_detail ("%s headers “%s” undated-repair until-done".printf (
                tag,
                folder.name
            ));
        /* Startup/timer scout: tip merge only — do not escalate a warm
         * letter-imap mailbox into a full walk every interval. Folder click
         * and Update Folder still escalate. */
        var imap_scout_tip = is_letter_imap_account (account)
            && !letter_graph
            && !user_force
            && !force_full
            && background;
        var letter_imap = is_letter_imap_account (account) && !letter_graph;
        var first_pass = true;
        while (true) {
            if (mode == SyncMode.FOLDER && folder_serial != s.folder_serial)
                return AlignResult.CANCELLED;
            if (!yield take_header_lane (s, mode))
                return AlignResult.CANCELLED;
            if (mode == SyncMode.FOLDER && folder_serial != s.folder_serial) {
                s.lane.release ();
                return AlignResult.CANCELLED;
            }
            /* A queued move into or out of this folder would come back with
             * the server list. Push it first; if it still waits (offline, or
             * the server refuses it for now), skip the folder this time. */
            if (first_pass && this.mail_session.folder_has_pending_mutations (account, folder)) {
                yield this.mail_session.flush_pending_local_changes_for_folder (account, folder);
                if (this.mail_session.folder_has_pending_mutations (account, folder)) {
                    s.lane.release ();
                    Utils.sync_log (
                        "%s headers “%s” skipped — queued moves/flags still waiting".printf (
                            tag,
                            folder.name
                        )
                    );
                    return AlignResult.PENDING;
                }
            }
            var until_done = timeout == MailCache.REFRESH_INFO_FORCE_UNTIL_DONE;
            s.lane.begin_slice (folder, mode, until_done, user_force);
            var slice = s.lane.slice_cancellable;
            /* Per-folder “Updating…” only for explicit Update Folder — startup
             * and timer walks keep the generic “Checking folders…” line. */
            if (user_force)
                note_background_status (_("Updating “%s”…").printf (folder.name));
            Utils.sync_log_detail ("%s headers “%s” (%s)".printf (tag, folder.name, slice_mode));
            var error_text = yield align_folder_with_server (
                account,
                folder,
                slice,
                user_force,
                timeout
            );
            var cut = slice.is_cancelled ();
            var yielded_for = s.lane.yielded_for;
            var outcome = this.mail_session.list_outcome (account, folder);
            s.lane.release ();
            if (!s.alive || this.tearing_down)
                return AlignResult.CANCELLED;
            if (cut) {
                if (yielded_for == null)
                    return AlignResult.CANCELLED;
                /* Send or an opened message went first. Every finished page is
                 * saved; take the lane again (behind them) and go on. */
                Utils.sync_log (
                    "%s headers “%s” yields to %s — continues from the saved page".printf (
                        tag,
                        folder.name,
                        yielded_for
                    )
                );
                relieve_after_folder_align (account, folder);
                first_pass = false;
                continue;
            }
            if (outcome.failed || error_text != null) {
                relieve_after_folder_align (account, folder);
                present_folder_sync_failure (account, folder, error_text);
                return AlignResult.FAILED;
            }
            if (!outcome.incomplete) {
                relieve_after_folder_align (account, folder);
                return AlignResult.DONE;
            }
            if (first_pass && warm && imap_scout_tip) {
                Utils.sync_log_detail (
                    "%s headers “%s” tip done (letter-imap scout — no until-done)".printf (
                        tag,
                        folder.name
                    )
                );
                relieve_after_folder_align (account, folder);
                return AlignResult.DONE;
            }
            /* Warm Graph already caught up (!force_full): tip may still report
             * more pages (folder > 300). Do not escalate — that re-downloaded
             * Sent/Archive from the head every launch after msgid-dedupe migrate. */
            if (first_pass && use_tip && letter_graph && !force_full
                && !graph_address_header_repair ()) {
                Utils.sync_log_detail (
                    "%s headers “%s” tip done (letter-graph warm — no until-done)".printf (
                        tag,
                        folder.name
                    )
                );
                relieve_after_folder_align (account, folder);
                return AlignResult.DONE;
            }
            if (first_pass && use_tip) {
                Utils.sync_log_detail (
                    "%s headers “%s” tip unfinished — saved pages kept, continuing".printf (
                        tag,
                        folder.name
                    )
                );
                timeout = MailCache.REFRESH_INFO_FORCE_UNTIL_DONE;
                slice_mode = "until-done";
                first_pass = false;
                continue;
            }
            /* letter-imap until-done is sliced (~2k headers); letter-graph
             * until-done is chunked (~3 Graph pages). Keep going: other
             * flows get the lane between two slices. */
            if ((letter_imap || letter_graph)
                && timeout == MailCache.REFRESH_INFO_FORCE_UNTIL_DONE) {
                first_pass = false;
                continue;
            }
            /* Cursor stays on this folder. Finished pages are already
             * saved; the rest of this delta is still open. */
            Utils.sync_log_detail (
                "%s headers “%s” delta still open — retry this folder on the next pass".printf (
                    tag,
                    folder.name
                )
            );
            relieve_after_folder_align (account, folder);
            return AlignResult.OPEN;
        }
    }

    /* I2 — body lane. Bodies never hold a header flow or the timer: they run
     * here, one folder at a time, the folder on screen first. */
    private void queue_folder_bodies (SyncSession s, Folder folder, bool front) {
        if (!s.alive || folder_skips_body_prefetch (folder))
            return;
        s.queue_bodies (folder, front);
        if (!s.bodies_running)
            run_body_lane.begin (s);
    }

    private async void run_body_lane (SyncSession s) {
        s.bodies_running = true;
        try {
            while (s.alive && !this.tearing_down && s.body_queue.length > 0) {
                var folder = s.body_queue[0];
                s.body_queue.remove_index (0);
                var open = is_current_folder (folder);
                yield prefetch_folder_bodies (s, folder, !open);
            }
        } finally {
            s.bodies_running = false;
        }
    }

    /* background: a folder not on screen — waits for idle header work and,
     * on Graph, for the body worker's idle window; gives way as soon as the
     * folder on screen is queued. Otherwise it is the open folder: stops if
     * the user leaves it. */
    private async void prefetch_folder_bodies (SyncSession s, Folder folder, bool background) {
        var account = s.account;
        var cancellable = s.bodies_cancellable;
        const string TAG = "bodies";
        if (folder_skips_body_prefetch (folder))
            return;
        if (background) {
            /* Headers first (P0): a walk in progress keeps the network. */
            while (s.alive && !this.tearing_down && s.header_work ()) {
                if (front_of_body_queue_is_open (s)) {
                    s.queue_bodies (folder, false);
                    return;
                }
                Timeout.add_seconds (1, prefetch_folder_bodies.callback);
                yield;
            }
        }
        /* Graph BodyWorker: the open folder runs as soon as no user-driven
         * header work is running; other folders wait until the mailbox has
         * been idle ≥30s. */
        if (account.backend_name == "letter-graph"
            && this.mail_session is RoutingMailBackend) {
            var worker = ((RoutingMailBackend) this.mail_session).graph_body_worker (account);
            if (worker != null && !worker.may_prefetch (!background)) {
                Utils.sync_log_detail (
                    "%s “%s” — BodyWorker wait (idle ≥%us)".printf (
                        TAG,
                        folder.name,
                        GraphBodyWorker.IDLE_SECONDS
                    )
                );
                while (s.alive && !this.tearing_down
                    && !cancellable.is_cancelled ()
                    && !worker.may_prefetch (!background)) {
                    if (background && front_of_body_queue_is_open (s)) {
                        s.queue_bodies (folder, false);
                        return;
                    }
                    if (!background && !is_current_folder (folder))
                        return;
                    Timeout.add_seconds (1, prefetch_folder_bodies.callback);
                    yield;
                }
                if (!s.alive || this.tearing_down || cancellable.is_cancelled ())
                    return;
            }
        }
        var key = message_cache_key (account, folder);
        var listed = this.message_cache.get (key);
        /* Header align may have dropped unpinned RAM (disk index kept).
         * Body walk still needs the list — rehydrate before giving up. */
        if (listed == null || listed.length == 0) {
            var disk = load_header_list_cache (account, folder);
            if (disk != null && disk.length > 0) {
                this.message_cache.set (key, disk);
                touch_message_cache_key (key);
                listed = disk;
                Utils.sync_log_detail (
                    "%s “%s” — rehydrated %u headers from disk".printf (
                        TAG,
                        folder.name,
                        disk.length
                    )
                );
            }
        }
        if (listed == null || listed.length == 0) {
            Utils.sync_log_detail (
                "%s “%s” skipped — no header list yet".printf (TAG, folder.name)
            );
            return;
        }
        Utils.sync_log_detail ("%s “%s”".printf (TAG, folder.name));
        var days = body_cache_days ();
        var max_index = body_prefetch_max_index (account, folder);
        if (max_index == 0 && days > 0 && listed.length > 0) {
            /* Newest header is already outside body-cache-days — still pull a
             * small newest tip (no date filter) so first setup is not empty. */
            max_index = (int) uint.min (listed.length, MailCache.PREFETCH_NETWORK_CHUNK) - 1;
            if (max_index < 0)
                max_index = 0;
            days = 0;
            Utils.sync_log_detail (
                "%s “%s” — preference window empty, tip %d newest".printf (
                    TAG,
                    folder.name,
                    max_index + 1
                )
            );
        }
        uint total_fetched = 0;
        while (!cancellable.is_cancelled () && s.alive && !this.tearing_down) {
            if (!background && !is_current_folder (folder))
                return;
            if (background && front_of_body_queue_is_open (s)) {
                s.queue_bodies (folder, false);
                return;
            }
            yield wait_if_sending (s);
            yield wait_for_body_fetch (s, TAG);
            if (!s.alive)
                return;
            if (Utils.process_rss_above_soft_ceiling ()) {
                this.mail_session.relieve_memory_pressure ();
                if (Utils.process_rss_above_soft_ceiling ()) {
                    /* The next pass tries bodies again. */
                    var rss_mb = Utils.process_rss_bytes () / (1024.0 * 1024.0);
                    Utils.sync_log_detail (
                        "%s “%s” stopped — memory still %.0f MiB".printf (
                            TAG,
                            folder.name,
                            rss_mb
                        )
                    );
                    return;
                }
            }
            uint fetched = 0;
            try {
                fetched = yield this.mail_session.prefetch_recent (
                    account,
                    folder,
                    listed,
                    days,
                    cancellable,
                    max_index
                );
            } catch (Error e) {
                if (!(e is IOError.CANCELLED) && !Utils.is_cancelled_error (e))
                    Utils.sync_log ("%s “%s” failed: %s".printf (TAG, folder.name, e.message));
                return;
            }
            total_fetched += fetched;
            if (fetched < MailCache.PREFETCH_NETWORK_CHUNK) {
                Utils.sync_log_detail (
                    "%s “%s” done (fetched %u this wave)".printf (
                        TAG,
                        folder.name,
                        total_fetched
                    )
                );
                if (account.backend_name == "letter-graph"
                    && days > 0
                    && this.mail_session is RoutingMailBackend) {
                    ((RoutingMailBackend) this.mail_session).prune_graph_stale_bodies (
                        account,
                        folder,
                        listed,
                        days
                    );
                }
                /* letter-imap: index .eml already on disk that prefetch skipped
                 * (no MIME on the probe path). Quiet — search deepen still
                 * covers the rest on demand. */
                if (is_letter_imap_account (account)
                    && !cancellable.is_cancelled ()
                    && s.alive) {
                    try {
                        var indexed = yield this.mail_session.index_more_cached_bodies (
                            account,
                            folder,
                            120,
                            cancellable
                        );
                        if (indexed > 0) {
                            Utils.sync_log (
                                "%s index idle “%s” +%u".printf (TAG, folder.name, indexed)
                            );
                        }
                    } catch (Error e) {
                        if (!(e is IOError.CANCELLED)) {
                            Utils.sync_log (
                                "%s index idle “%s” failed: %s".printf (TAG, folder.name, e.message)
                            );
                        }
                    }
                }
                return;
            }
        }
    }

    private bool front_of_body_queue_is_open (SyncSession s) {
        return s.body_queue.length > 0 && is_current_folder (s.body_queue[0]);
    }

    /* I1 headers, folder by folder, from the account's cursor. Returns true
     * when every folder is done; bodies then follow in the body lane. */
    private async bool run_header_walk (
        SyncSession s,
        GenericArray<Folder> ordered,
        bool resume,
        string tag
    ) {
        var account = s.account;
        uint index = 0;
        if (resume && !load_sync_cursor (account, out index))
            index = 0;
        if (index > ordered.length)
            index = ordered.length;
        Utils.sync_log (
            "%s — headers from %u/%u".printf (tag, index, ordered.length)
        );
        var all = folders_from_tree (false);
        for (uint i = index; i < ordered.length; i++) {
            if (!s.alive || this.tearing_down)
                return false;
            var folder = ordered[i];
            int group = 2;
            for (uint n = 0; n < all.length; n++) {
                if (all[n].full_name == folder.full_name) {
                    group = sync_folder_group (all, n);
                    break;
                }
            }
            var step = group == 0 ? 4 : group == 1 ? 5 : group == 3 ? 7 : 6;
            Utils.sync_log_detail (
                "%s step %d — “%s” (%u/%u)".printf (tag, step, folder.name, i + 1, ordered.length)
            );
            var result = yield align_folder_headers (s, account, folder, SyncMode.STARTUP);
            switch (result) {
                case AlignResult.DONE:
                    save_sync_cursor (account, i + 1);
                    /* The folder on screen gets its bodies now, not after
                     * the whole cascade. */
                    if (is_current_folder (folder))
                        queue_folder_bodies (s, folder, true);
                    continue;
                case AlignResult.CANCELLED:
                    save_sync_cursor (account, i);
                    return false;
                case AlignResult.FAILED:
                    /* Retry once on the next pass; a folder that keeps
                     * failing is passed over so the rest still syncs. */
                    var fails = s.folder_failures.get (folder.full_name) + 1;
                    s.folder_failures.set (folder.full_name, fails);
                    if (fails >= 2 && network_is_available ()) {
                        Utils.sync_log (
                            "%s headers “%s” failed %u times — passed over this session".printf (
                                tag,
                                folder.name,
                                fails
                            )
                        );
                        save_sync_cursor (account, i + 1);
                        continue;
                    }
                    break;
                default:
                    /* PENDING or OPEN: the next pass starts here again. */
                    break;
            }
            save_sync_cursor (account, i);
            Utils.sync_log (
                "%s headers stopped at “%s” (%s) — cursor kept".printf (
                    tag,
                    folder.name,
                    result.to_string ()
                )
            );
            return false;
        }
        clear_sync_cursor (account);
        for (uint i = 0; i < ordered.length; i++)
            queue_folder_bodies (s, ordered[i], false);
        return true;
    }

    /* Same folders as the timer order, with the folder on screen moved to the front. */
    private GenericArray<Folder> scheduled_sync_order () {
        var ordered = sync_folder_order (false, "scheduled sync");
        var open = this.selected_folder;
        if (open == null || open.is_virtual_view)
            return ordered;
        uint found = ordered.length;
        for (uint i = 0; i < ordered.length; i++) {
            if (ordered[i].full_name == open.full_name) {
                found = i;
                break;
            }
        }
        if (found == 0 || found >= ordered.length)
            return ordered;
        var next = new GenericArray<Folder> ();
        next.add (ordered[found]);
        for (uint i = 0; i < ordered.length; i++) {
            if (i != found)
                next.add (ordered[i]);
        }
        Utils.sync_log (
            "scheduled sync — open folder “%s” first".printf (open.name)
        );
        return next;
    }

    /* I1: tree, R1 flush, full cascade (or its resume from the cursor).
     * The account counts as started only when the walk finished, so an
     * interrupted I1 resumes on the next timer or selection. */
    private async void startup_refresh (SyncSession s, bool resume_only = false) {
        const string TAG = "startup sync";
        var account = s.account;
        if (!resume_only) {
            this.calendar_view?.sync_with_mail ();
            this.contacts_view?.flush_pending_changes ();
        }
        if (this.mail_session == null || account.kind == AccountKind.LOCAL || !account.has_mail)
            return;
        if (s.walk_running || !s.alive)
            return;

        s.walk_running = true;
        if (!resume_only)
            this.mailbox_bootstrapping = false;
        push_background_status (_("Checking folders…"));
        try {
            if (!resume_only) {
                Utils.sync_log ("startup sync step 1 — cache_first (lists already on screen)");
                if (!yield refresh_sync_tree (s, TAG))
                    return;
                watch_new_mail_folders.begin ();
                if (!yield take_header_lane (s, SyncMode.STARTUP))
                    return;
                yield flush_pending_before_sync (account, null, TAG);
                s.lane.release ();
                if (!s.alive)
                    return;
                check_background_accounts.begin ();
            } else {
                Utils.sync_log ("startup sync — resume interrupted walk");
            }
            var ordered = sync_folder_order (true, TAG);
            if (!yield run_header_walk (s, ordered, true, TAG))
                return;
            var session_key = account.source_uid ?? account.uid;
            if (session_key != null && session_key.length > 0)
                this.startup_sync_done_accounts.set (session_key, 1);
            Utils.sync_log ("startup sync finished");
        } finally {
            s.walk_running = false;
            pop_background_status ();
        }
    }

    private void mark_inbox_tree_on_sidebar () {
        uint heavy_indent = 0;
        var under_heavy = false;

        for (int i = 0; this.folder_list.get_row_at_index (i) != null; i++) {
            var row = this.folder_list.get_row_at_index (i) as FolderRow;
            if (row == null)
                continue;

            var folder = row.folder;
            if (under_heavy && folder.indent <= heavy_indent)
                under_heavy = false;

            if (folder_is_heavy_watch_root (folder)) {
                folder.watch_new_mail = false;
                under_heavy = true;
                heavy_indent = folder.indent;
                continue;
            }

            if (under_heavy) {
                folder.watch_new_mail = false;
                continue;
            }

            folder.watch_new_mail = folder_watches_new_mail (folder);
        }
    }

    private static bool folder_is_heavy_watch_root (Folder folder) {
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

    private static bool folder_watches_new_mail (Folder folder) {
        if (folder.is_virtual_view || folder.is_gmail_namespace)
            return false;
        return true;
    }

    private void restore_folder_selection () {
        FolderRow? inbox = null;
        FolderRow? first = null;

        for (int i = 0; this.folder_list.get_row_at_index (i) != null; i++) {
            var row = this.folder_list.get_row_at_index (i) as FolderRow;
            if (row == null)
                continue;

            if (first == null)
                first = row;
            if (row.folder.kind == FolderKind.INBOX) {
                inbox = row;
                break;
            }
        }

        var row = inbox ?? first;
        if (row == null)
            return;

        this.folder_list.select_row (row);
        on_folder_activated (row);
    }

    private void on_folder_activated (Gtk.ListBoxRow row) {
        var folder_row = row as FolderRow;
        if (folder_row == null)
            return;

        this.selected_folder = folder_row.folder;
        if (is_searching)
            clear_search_state ();

        this.conversation_title.title = folder_row.folder.name;
        this.conversation_title.subtitle = folder_counts_label (folder_row.folder);
        apply_offline_heading ();
        var keep_uid = this.pending_select_uid;
        this.pending_select_uid = null;
        clear_list_focus ();
        if (keep_uid == null) {
            this.open_message_uid = null;
            this.open_content = null;
            this.open_message = null;
            cancel_mark_seen ();
            set_message_actions_enabled (false);
            show_reader_empty ();
        } else {
            this.open_message_uid = keep_uid;
            this.open_content = null;
            this.open_message = find_cached_message (this.selected_account, folder_row.folder, keep_uid);
            cancel_mark_seen ();
        }

        /* Paint optimistic moves synchronously so the destination is never
         * empty while the async disk/Camel path catches up. */
        paint_optimistic_destination (folder_row.folder);
        load_messages.begin (folder_row.folder);
    }

    private void paint_optimistic_destination (Folder folder) {
        var account = this.selected_account;
        if (account == null)
            return;
        var key = message_cache_key (account, folder);
        var pending = this.optimistic_dest_headers.get (key);
        if (pending == null || pending.length == 0)
            return;

        var cache = ensure_optimistic_dest_headers (
            account, folder, this.message_cache.get (key)
        );
        if (cache == null || cache.length == 0)
            return;
        Utils.sync_log (
            "optimistic dest paint “%s” (%u headers, %u pending)".printf (
                folder.name,
                cache.length,
                pending.length
            )
        );
        display_messages (account, folder, cache);
    }

    private async void load_messages (Folder folder) {
        var account = this.selected_account;
        if (this.mail_session == null || account == null)
            return;

        this.display_messages_generation++;
        var cache_key = message_cache_key (account, folder);
        if (folder.is_local_outbox) {
            show_outbox_messages ();
            return;
        }
        if (folder.is_bookmarks_view) {
            show_bookmarked_messages ();
            return;
        }
        if (folder.is_gmail_namespace) {
            this.message_store.remove_all ();
            this.open_conversation = null;
            this.open_message = null;
            this.open_content = null;
            this.open_message_uid = null;
            set_message_actions_enabled (false);
            show_reader_empty ();
            show_conversation_placeholder (
                _("Gmail Labels"),
                _("“[Gmail]” groups labels such as Important and Starred. Open one of those folders to read mail.")
            );
            return;
        }
        var cached = this.message_cache.get (cache_key);
        var tree_total = folder.total;
        var tree_unread = folder.unread;
        /* Cache-first: always show what we already have. Never cover a non-empty
         * list with the full-page “Aligning local cache” spinner — deep sync /
         * watermark gaps continue in the background. */
        if (cached == null || cached.length == 0) {
            var from_disk = load_header_list_cache (account, folder);
            if (from_disk != null && account.backend_name == "letter-graph")
                from_disk = scrub_graph_disk_headers (account, folder, from_disk);
            if (from_disk != null && from_disk.length > 0) {
                note_header_high_water (account, folder, from_disk.length);
                store_folder_messages (account, folder, from_disk, null, false);
                cached = this.message_cache.get (cache_key) ?? from_disk;
                Utils.sync_log_detail ("open folder disk prime “%s” → %u headers".printf (
                    folder.name,
                    cached.length
                ));
            } else if (from_disk != null && from_disk.length == 0) {
                /* Empty on-disk index is not “authoritative empty” when the
                 * tree/Graph already reports mail (Hotmail Inbox: totalItemCount
                 * 1 + empty AQMk header file → “1 message” + Nessun messaggio). */
                var server_says_mail = folder.server_total > 0
                    || folder.total > 0
                    || folder.unread > 0;
                if (server_says_mail) {
                    Utils.sync_log (
                        "open folder skip empty disk prime “%s” (tree %d/%d)".printf (
                            folder.name,
                            folder.unread,
                            int.max (folder.total, folder.server_total)
                        )
                    );
                } else {
                    store_folder_messages (account, folder, from_disk, null, false, true);
                    cached = this.message_cache.get (cache_key) ?? from_disk;
                    Utils.sync_log_detail ("open folder disk prime “%s” → 0 headers".printf (folder.name));
                }
            }
        } else {
            /* RAM stub after live folder-changed / eviction must not win over
             * a much larger on-disk index. */
            var disk_n = disk_header_list_count (account, folder);
            if (disk_n >= MailCache.HEADER_LIST_LARGE
                && cached.length + LARGE_HEADER_GAP < disk_n) {
                var from_disk = load_header_list_cache (account, folder);
                if (from_disk != null && from_disk.length > cached.length) {
                    Utils.sync_log (
                        "open folder repair “%s” RAM %u ← disk %u".printf (
                            folder.name,
                            cached.length,
                            from_disk.length
                        )
                    );
                    store_folder_messages (account, folder, from_disk, null, false);
                    /* Use the merged RAM list — from_disk alone drops local_only. */
                    cached = this.message_cache.get (cache_key) ?? from_disk;
                }
            }
        }
        /* Pending optimistic moves outlive RAM stubs / disk repair. */
        cached = ensure_optimistic_dest_headers (account, folder, cached);
        if (cached != null && cached.length > 0) {
            touch_message_cache_key (cache_key);
            display_messages (account, folder, cached);
            maybe_harvest_sent_recipients (account, folder, cached);
            /* High-water is sync metadata only — never inflate folder.total /
             * the heading above the rows actually in the list (that made large
             * folders look full while scrolling into empty ListView space). */
        } else if (cached != null && folder.total <= 0 && folder.unread <= 0) {
            /* Known empty. A stale tree count must not cover it. */
            touch_message_cache_key (cache_key);
            display_messages (account, folder, cached);
        } else if (folder_waiting_for_cache (folder)
            && !this.optimistic_dest_headers.contains (cache_key)) {
            show_folder_cache_align_loading (folder);
        } else if (!this.optimistic_dest_headers.contains (cache_key)) {
            show_conversation_loading (
                _("Loading Messages"),
                _("Reading the local list for “%s”…").printf (folder.name)
            );
        }

        /* Cache is already on screen. A click after the first open syncs
         * this folder (headers, then its bodies) ahead of the background wave. */
        if (this.folder_clicks_sync)
            request_folder_sync (folder);

        try {
            yield this.mail_session.follow_folder (account, folder);
        } catch (Error e) {
            debug ("Could not watch “%s”: %s", folder.name, e.message);
        }

        if (!is_current_folder (folder))
            return;

        /* Cache-first: fill from disk/Camel local first. Rebuild Letter's header
         * list when it lags Camel's summary. No server refresh on open. */
        var hint_total = int.max (folder.total, tree_total);
        var hint_unread = int.max (folder.unread, tree_unread);
        cached = this.message_cache.get (cache_key);
        var need_hydrate = cached == null;
        if (!need_hydrate && cached.length > 0) {
            /* Don't block folder open on Camel when a header sync holds the
             * lock — the disk or RAM list is already on screen. */
            if (!this.mail_session.header_sync_busy) {
                need_hydrate = yield headers_lag_camel_summary (
                    account,
                    folder,
                    cached.length,
                    this.idle_cancellable ?? new Cancellable ()
                );
            }
        }
        if (need_hydrate) {
            /* letter-imap has no Camel local summary. An empty Letter index
             * with a STATUS total must wait for folder-sync tip — a parallel
             * hydrate FETCH raced the align and wrote 0 headers over Trash. */
            if (is_letter_imap_account (account)
                && (cached == null || cached.length == 0)
                && (hint_total > 0 || hint_unread > 0 || folder.server_total > 0)) {
                folder.total = int.max (folder.total, hint_total);
                folder.unread = int.max (folder.unread, hint_unread);
                refresh_folder_badge (folder);
                if (!this.optimistic_dest_headers.contains (cache_key))
                    show_folder_cache_align_loading (folder);
            } else {
                yield hydrate_folder_headers (
                    account,
                    folder,
                    this.idle_cancellable ?? new Cancellable ()
                );
                if (!is_current_folder (folder))
                    return;
                cached = ensure_optimistic_dest_headers (
                    account, folder, this.message_cache.get (cache_key)
                );
                if (cached != null && cached.length > 0)
                    display_messages (account, folder, cached);
                else if (hint_total > 0 || hint_unread > 0) {
                    folder.total = int.max (folder.total, hint_total);
                    folder.unread = int.max (folder.unread, hint_unread);
                    refresh_folder_badge (folder);
                    if (!this.optimistic_dest_headers.contains (cache_key))
                        show_folder_cache_align_loading (folder);
                }
            }
        }
        cached = ensure_optimistic_dest_headers (
            account, folder, this.message_cache.get (cache_key)
        );
        /* A finished align already stored an empty list and cleared the badge.
         * The pre-click hint must not put the aligning spinner back on top. */
        if (cached != null && cached.length == 0
            && folder.total <= 0 && folder.unread <= 0) {
            if (is_current_folder (folder) && this.search_text.length == 0)
                display_messages (account, folder, cached);
        } else if (cached != null && cached.length > 0) {
            if (is_current_folder (folder) && this.search_text.length == 0)
                display_messages (account, folder, cached);
        } else if ((cached == null || cached.length == 0)
            && (folder.total > 0 || folder.unread > 0 || hint_total > 0 || hint_unread > 0)
            && !folder.is_gmail_namespace
            && !this.optimistic_dest_headers.contains (cache_key)) {
            /* Include Inbox/watch folders — Graph totalItemCount with an empty
             * Letter index must not stay on “Nessun messaggio”. */
            if (folder.total <= 0 && hint_total > 0)
                folder.total = hint_total;
            if (folder.unread <= 0 && hint_unread > 0)
                folder.unread = hint_unread;
            show_folder_cache_align_loading (folder);
        }
        /* Do not bump folder.total to header high-water here — the list must
         * match the heading; deep sync catches the watermark in the background. */
    }

    private static bool network_is_available () {
        return NetworkMonitor.get_default ().network_available;
    }

    private bool folder_summary_looks_incomplete (int expected_total, uint local_count) {
        if (expected_total <= 0 || local_count >= (uint) expected_total)
            return false;
        var missing = expected_total - (int) local_count;
        return missing >= LARGE_HEADER_GAP
            || (expected_total > (int) local_count * 2 && missing > 100);
    }

    /* Enough undated rows that an asctime/INTERNALDATE parser fix should re-walk. */
    private static bool header_list_needs_date_repair (GenericArray<Message>? listed) {
        if (listed == null || listed.length == 0)
            return false;
        uint undated = 0;
        for (uint i = 0; i < listed.length; i++) {
            if (listed[i].date <= 0)
                undated++;
        }
        return undated >= 5
            || (listed.length >= 50 && undated * 20 >= listed.length);
    }
}
