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

    private GenericArray<Folder> sync_folder_order (bool force_full_cascade = false) {
        var source = folders_from_tree (false);
        /* letter-graph I1 (startup): full cascade Inbox→Sent→Archive→other→
         * Trash/Junk (Regole Globali / New Identity). letter-graph I3 and
         * letter-imap timer: Inbox + real children only (+ open folder).
         * Peer labels (Gmail Importanti, Archivio SMS, …) and Archive/Sent
         * are I4 click tip / Update Folder — not the new-mail timer.
         * force_full_cascade: timer resume of an I1 cursor must use the same
         * order the cursor was written with — slim scout remaps index 5 from
         * Archivio to Posposto and aborts the Archive walk. */
        var graph_startup_full = this.selected_account != null
            && this.selected_account.backend_name == "letter-graph"
            && (force_full_cascade
                || this.startup_sync_active
                || this.sync_log_name == "startup sync");
        if (is_letter_imap_account () && !graph_startup_full) {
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
                "%s order (inbox-tree scout tip): %u folder(s)".printf (
                    this.sync_log_name,
                    slim.length
                )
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
                this.sync_log_name,
                groups[0].length,
                groups[1].length,
                groups[2].length,
                groups[3].length
            )
        );
        return ordered;
    }

    private async bool refresh_sync_tree (Account account, Cancellable cancellable) {
        note_background_status (_("Checking folders…"));
        Utils.sync_log ("%s — refresh folder tree".printf (this.sync_log_name));
        GenericArray<Folder> folders;
        try {
            folders = yield this.mail_session.list_folders (account, cancellable, true);
        } catch (Error e) {
            Utils.sync_log ("%s — refresh folder tree failed: %s".printf (this.sync_log_name, e.message));
            /* Keep cached sidebar; drop any full-page align spinner left from open. */
            if (this.selected_folder != null)
                present_folder_sync_failure (account, this.selected_folder, e.message);
            else
                show_toast (_("Could not refresh folders: %s").printf (Utils.readable_sync_error (e.message)));
            return false;
        }
        if (!is_current_account (account) || cancellable.is_cancelled () || folders.length == 0)
            return false;
        var added = new GenericArray<string> ();
        var resolved = reuse_sidebar_folders (folders, added);
        apply_folder_tree (resolved);
        remember_folder_tree (account, resolved);
        mark_inbox_tree_on_sidebar ();
        this.folder_tree_needs_refresh = false;
        Utils.sync_log (
            "%s — tree %s (%u folders)".printf (
                this.sync_log_name,
                added.length == 0 ? "unchanged" : "updated",
                resolved.length
            )
        );
        return true;
    }

    private async void flush_pending_before_sync (Folder? scope = null) {
        if (scope != null && this.selected_account != null) {
            Utils.sync_log (
                "%s — scoped flush for “%s”".printf (this.sync_log_name, scope.name)
            );
            yield this.mail_session.flush_pending_local_changes_for_folder (
                this.selected_account,
                scope
            );
            return;
        }
        Utils.sync_log ("%s — flush pending moves/flags".printf (this.sync_log_name));
        yield this.mail_session.flush_pending_local_changes_async ();
    }

    /* Startup and scheduled sync step aside while the clicked folder runs.
     * Not used from inside folder sync itself (that would wait on its own flag). */
    private async void wait_for_folder_sync () {
        if (this.folder_sync_pending_name == null && !this.folder_sync_active)
            return;
        Utils.sync_log (
            "%s paused — click on “%s”".printf (
                this.sync_log_name,
                this.folder_sync_pending_name ?? "?"
            )
        );
        while (!this.tearing_down
            && (this.folder_sync_pending_name != null || this.folder_sync_active)) {
            Timeout.add (200, wait_for_folder_sync.callback);
            yield;
        }
        if (!this.tearing_down)
            Utils.sync_log ("%s resume after click".printf (this.sync_log_name));
    }

    /* An opened message and search go ahead of background body downloads. */
    private async void wait_for_body_fetch () {
        if (!this.body_fetch_active && !this.search_busy)
            return;
        var why = this.body_fetch_active ? "open body" : "search";
        Utils.sync_log ("%s bodies paused — %s".printf (this.sync_log_name, why));
        while (!this.tearing_down && (this.body_fetch_active || this.search_busy)) {
            Timeout.add (200, wait_for_body_fetch.callback);
            yield;
        }
        if (!this.tearing_down)
            Utils.sync_log ("%s bodies resume".printf (this.sync_log_name));
    }

    private void request_folder_sync (Folder folder) {
        if (folder.is_virtual_view || folder.is_gmail_namespace || folder.is_local_outbox)
            return;
        var account = this.selected_account;
        if (this.mail_session == null || account == null || account.kind == AccountKind.LOCAL || !account.has_mail)
            return;
        if (!network_is_available ())
            return;
        this.folder_sync_pending_name = folder.full_name;
        var serial = ++this.folder_sync_serial;
        Utils.sync_log ("folder sync — cache “%s”".printf (folder.name));
        run_folder_sync.begin (folder, serial);
    }

    private async void run_folder_sync (Folder folder, uint serial) {
        var account = this.selected_account;
        if (this.mail_session == null || account == null)
            return;
        var logged_wait = false;
        var headers_already = false;
        while (!this.tearing_down && serial == this.folder_sync_serial) {
            if (this.camel_align_busy && this.camel_align_full_name == folder.full_name) {
                headers_already = true;
                Timeout.add (300, run_folder_sync.callback);
                yield;
                continue;
            }
            if (this.camel_align_busy) {
                if (!logged_wait) {
                    Utils.sync_log_detail (
                        "folder sync waits — headers “%s” still open (delta link)".printf (
                            this.camel_align_name ?? "?"
                        )
                    );
                    logged_wait = true;
                }
                Timeout.add (300, run_folder_sync.callback);
                yield;
                continue;
            }
            if (this.folder_sync_active && this.folder_sync_running_serial != serial) {
                Timeout.add (200, run_folder_sync.callback);
                yield;
                continue;
            }
            break;
        }
        if (this.tearing_down || serial != this.folder_sync_serial)
            return;

        this.folder_sync_active = true;
        this.folder_sync_running_serial = serial;
        var prev_log = this.sync_log_name;
        this.sync_log_name = "folder sync";
        try {
            /* I4 beat A — R4.1 scoped flush (from/dest = open folder) before
             * align. Timer / startup / F5 still use the full flush. */
            yield flush_pending_before_sync (folder);
            if (this.tearing_down || serial != this.folder_sync_serial
                || !is_current_account (account) || !is_current_folder (folder))
                return;
            var ok = headers_already;
            if (!headers_already)
                ok = yield align_folder_headers (account, folder);
            if (this.tearing_down || serial != this.folder_sync_serial || !is_current_account (account))
                return;
            if (!is_current_folder (folder))
                return;
            if (ok) {
                if (this.idle_cancellable == null)
                    this.idle_cancellable = new Cancellable ();
                yield prefetch_folder_bodies (account, folder, this.idle_cancellable, false);
            } else if (is_current_folder (folder)) {
                /* Tip/until-done returned false without painting — drop spinner. */
                present_folder_sync_failure (account, folder, this.last_align_error);
            }
            if (serial == this.folder_sync_serial && is_current_folder (folder))
                Utils.sync_log ("folder sync finished “%s”".printf (folder.name));
        } finally {
            if (this.folder_sync_running_serial == serial) {
                this.sync_log_name = prev_log;
                this.folder_sync_active = false;
                if (this.folder_sync_pending_name == folder.full_name && serial == this.folder_sync_serial)
                    this.folder_sync_pending_name = null;
            }
            if (!this.tearing_down && !this.send_in_progress)
                flush_parked_mail_check ();
        }
    }

    private async void wait_if_sending () {
        if (!this.send_in_progress || this.tearing_down)
            return;
        Utils.sync_log ("%s paused between folders — send in progress".printf (this.sync_log_name));
        while (this.send_in_progress && !this.tearing_down) {
            Timeout.add (300, wait_if_sending.callback);
            yield;
        }
        Utils.sync_log ("%s resume after send".printf (this.sync_log_name));
    }

    private async bool align_folder_headers (Account account, Folder folder, bool user_force = false) {
        /* A folder that already has its list gets the short tip. Pages already
         * received stay saved, so a tip cut at 15s continues from that page.
         * An empty folder goes straight to until-done. A silent server still
         * ends the slice (see the stall check in refresh_folder_info).
         * Letter IMAP: a tip-sized cache far behind STATUS (All Mail 16k vs
         * 2500) must until-done walk — otherwise the oldest visible row stays
         * stuck mid-decade. */
        var letter_graph = account.backend_name == "letter-graph";
        GraphBodyWorker? body_worker = null;
        if (letter_graph && this.mail_session is RoutingMailBackend) {
            body_worker = ((RoutingMailBackend) this.mail_session).graph_body_worker (account);
            body_worker?.begin_interactive ();
        }
        try {
            return yield align_folder_headers_inner (
                account, folder, user_force, letter_graph
            );
        } finally {
            body_worker?.end_interactive ();
        }
    }

    /* Primary mailbox retention (Online Archive) removes the oldest mail.
     * When Letter holds more headers than totalItemCount, drop rows older
     * than the oldest message still on the server. Newer rows stay; the
     * delta tip still picks up a head that moved. */
    private async void trim_graph_retention_tail (
        Account account,
        Folder folder,
        GenericArray<Message> cached
    ) {
        if (!(this.mail_session is RoutingMailBackend))
            return;
        GraphFolderEdge? edge = null;
        try {
            edge = yield ((RoutingMailBackend) this.mail_session).graph_folder_edges (
                account,
                folder,
                this.idle_cancellable
            );
        } catch (Error e) {
            if (!(e is IOError.CANCELLED) && !Utils.is_cancelled_error (e))
                Utils.sync_log (
                    "%s tail “%s” failed: %s".printf (this.sync_log_name, folder.name, e.message)
                );
            return;
        }
        if (edge == null)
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

    private async bool align_folder_headers_inner (
        Account account,
        Folder folder,
        bool user_force,
        bool letter_graph
    ) {
        if (letter_graph && this.mail_session is RoutingMailBackend) {
            try {
                yield ((RoutingMailBackend) this.mail_session).refresh_graph_folder_counts (
                    account,
                    folder,
                    this.idle_cancellable
                );
            } catch (Error e) {
                if (!(e is IOError.CANCELLED) && !Utils.is_cancelled_error (e))
                    Utils.sync_log (
                        "%s folder GET “%s” failed: %s".printf (
                            this.sync_log_name, folder.name, e.message
                        )
                    );
            }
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
            yield trim_graph_retention_tail (account, folder, cached);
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
        /* With a saved @odata.deltaLink, I1/I3 tip is an incremental delta
         * round (upserts + @removed) — prefer that over until-done from
         * totalItemCount lag/shrink noise. Without .graph-delta, keep the
         * legacy soft tip that ignores Online Archive / msgid-dedupe skew. */
        var graph_soft_i1_i3 = letter_graph
            && warm
            && !user_force
            && !graph_has_resume
            && (this.sync_log_name == "startup sync"
                || this.sync_log_name == "scheduled sync");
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
                        this.sync_log_name,
                        folder.name,
                        cached.length,
                        folder.server_total
                    )
                    : "%s headers “%s” soft tip (Graph warm — lag/shrink ignored on I1/I3, local %u Graph %d)".printf (
                        this.sync_log_name,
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
                    this.sync_log_name,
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
            && this.sync_log_name == "folder sync";
        var graph_open_tip_first = letter_graph
            && !user_force
            && !warm
            && (this.sync_log_name == "folder sync"
                || this.sync_log_name == "startup sync");
        /* Warm Graph lag on folder click: tip first, then escalate. */
        var graph_warm_tip_first = letter_graph
            && !user_force
            && warm
            && force_full
            && !graph_has_resume
            && this.sync_log_name == "folder sync";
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
        var mode = use_tip ? "tip" : "until-done";
        if (undated_repair)
            Utils.sync_log_detail ("%s headers “%s” undated-repair until-done".printf (
                this.sync_log_name,
                folder.name
            ));
        /* Startup/timer scout: tip merge only — do not escalate a warm
         * letter-imap mailbox into a full walk every interval. Folder click
         * and Update Folder still escalate. */
        var imap_scout_tip = is_letter_imap_account (account)
            && !letter_graph
            && !user_force
            && !force_full
            && (this.sync_log_name == "scheduled sync"
                || this.sync_log_name == "startup sync");
        var letter_imap = is_letter_imap_account (account) && !letter_graph;
        var first_pass = true;
        while (!this.tearing_down) {
            while (!begin_camel_align_slice (folder, user_force)) {
                if (this.tearing_down)
                    return false;
                Timeout.add (500, align_folder_headers_inner.callback);
                yield;
            }
            /* Per-folder “Updating…” only for explicit Update Folder — startup
             * and timer walks keep the generic “Checking folders…” line. */
            if (user_force)
                note_background_status (_("Updating “%s”…").printf (folder.name));
            Utils.sync_log_detail ("%s headers “%s” (%s)".printf (this.sync_log_name, folder.name, mode));
            this.last_align_error = null;
            yield align_folder_with_server (
                account,
                folder,
                this.camel_align_cancellable,
                user_force,
                timeout
            );
            var ok = this.camel_align_cancellable != null
                && !this.camel_align_cancellable.is_cancelled ();
            var incomplete = this.mail_session.last_list_refresh_incomplete;
            var failed = this.mail_session.last_list_refresh_failed
                || (this.last_align_error != null && this.last_align_error.length > 0);
            var fail_msg = this.last_align_error;
            end_camel_align_slice ();
            if (!ok || failed) {
                relieve_after_folder_align (account, folder);
                present_folder_sync_failure (account, folder, fail_msg);
                return false;
            }
            if (!incomplete) {
                relieve_after_folder_align (account, folder);
                return true;
            }
            if (first_pass && warm && imap_scout_tip) {
                Utils.sync_log_detail (
                    "%s headers “%s” tip done (letter-imap scout — no until-done)".printf (
                        this.sync_log_name,
                        folder.name
                    )
                );
                relieve_after_folder_align (account, folder);
                return true;
            }
            /* Warm Graph already caught up (!force_full): tip may still report
             * more pages (folder > 300). Do not escalate — that re-downloaded
             * Sent/Archive from the head every launch after msgid-dedupe migrate. */
            if (first_pass && use_tip && letter_graph && !force_full
                && !graph_address_header_repair ()) {
                Utils.sync_log_detail (
                    "%s headers “%s” tip done (letter-graph warm — no until-done)".printf (
                        this.sync_log_name,
                        folder.name
                    )
                );
                relieve_after_folder_align (account, folder);
                return true;
            }
            if (first_pass && use_tip) {
                Utils.sync_log_detail (
                    "%s headers “%s” tip unfinished — saved pages kept, continuing".printf (
                        this.sync_log_name,
                        folder.name
                    )
                );
                timeout = MailCache.REFRESH_INFO_FORCE_UNTIL_DONE;
                mode = "until-done";
                first_pass = false;
                continue;
            }
            /* letter-imap until-done is sliced (~2k headers); letter-graph
             * until-done is chunked (~3 Graph pages). Keep going either way
             * so Archive is not abandoned after the first slice. */
            if ((letter_imap || letter_graph)
                && timeout == MailCache.REFRESH_INFO_FORCE_UNTIL_DONE) {
                first_pass = false;
                Idle.add (align_folder_headers_inner.callback);
                yield;
                continue;
            }
            /* Cursor stays on this folder. Finished pages are already
             * saved; the rest of this delta is still open, so skipping
             * the folder would leave it unfinished. */
            Utils.sync_log_detail (
                "%s headers “%s” delta still open — retry this folder next launch".printf (
                    this.sync_log_name,
                    folder.name
                )
            );
            relieve_after_folder_align (account, folder);
            return false;
        }
        return false;
    }

    private async void prefetch_folder_bodies (
        Account account,
        Folder folder,
        Cancellable cancellable,
        bool yield_to_click
    ) {
        if (folder_skips_body_prefetch (folder))
            return;
        /* No per-folder “Downloading…” status — it lags the real work and
         * misleads during BodyWorker idle waits. Background bar stays on
         * “Checking folders…” until the walk pops. */
        /* Graph BodyWorker: selected-folder preference window runs as soon as
         * headers are not busy (I1/I3/I4 pass yield_to_click=true — do not
         * require !yield_to_click or Inbox waits 30s after every F5 tip).
         * Other folders wait until ≥30s idle after interactive work. */
        if (account.backend_name == "letter-graph"
            && this.mail_session is RoutingMailBackend) {
            var worker = ((RoutingMailBackend) this.mail_session).graph_body_worker (account);
            var open_pref = this.selected_folder != null
                && this.selected_folder.full_name == folder.full_name;
            if (worker != null && !worker.may_prefetch (open_pref)) {
                Utils.sync_log_detail (
                    "%s bodies “%s” — BodyWorker wait (idle ≥%us)".printf (
                        this.sync_log_name,
                        folder.name,
                        GraphBodyWorker.IDLE_SECONDS
                    )
                );
                while (!this.tearing_down
                    && !cancellable.is_cancelled ()
                    && is_current_account (account)
                    && worker != null
                    && !worker.may_prefetch (open_pref)) {
                    if (yield_to_click)
                        yield wait_for_folder_sync ();
                    Timeout.add_seconds (1, prefetch_folder_bodies.callback);
                    yield;
                }
                if (this.tearing_down || cancellable.is_cancelled ()
                    || !is_current_account (account))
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
                    "%s bodies “%s” — rehydrated %u headers from disk".printf (
                        this.sync_log_name,
                        folder.name,
                        disk.length
                    )
                );
            }
        }
        if (listed == null || listed.length == 0) {
            Utils.sync_log_detail (
                "%s bodies “%s” skipped — no header list yet".printf (
                    this.sync_log_name,
                    folder.name
                )
            );
            return;
        }
        Utils.sync_log_detail ("%s bodies “%s”".printf (this.sync_log_name, folder.name));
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
                "%s bodies “%s” — preference window empty, tip %d newest".printf (
                    this.sync_log_name,
                    folder.name,
                    max_index + 1
                )
            );
        }
        uint total_fetched = 0;
        while (!cancellable.is_cancelled () && is_current_account (account) && !this.tearing_down) {
            if (!yield_to_click && !is_current_folder (folder))
                return;
            yield wait_if_sending ();
            if (yield_to_click)
                yield wait_for_folder_sync ();
            yield wait_for_body_fetch ();
            if (Utils.process_rss_above_soft_ceiling ()) {
                this.mail_session.relieve_memory_pressure ();
                if (Utils.process_rss_above_soft_ceiling ()) {
                    /* Waiting here holds folder sync, and the mail check stays
                     * parked until it ends — so new mail never arrives. The
                     * cursor stays; the next check tries bodies again. */
                    var rss_mb = Utils.process_rss_bytes () / (1024.0 * 1024.0);
                    Utils.sync_log_detail (
                        "%s bodies “%s” stopped — memory still %.0f MiB".printf (
                            this.sync_log_name,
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
                if (!(e is IOError.CANCELLED))
                    Utils.sync_log ("%s bodies “%s” failed: %s".printf (this.sync_log_name, folder.name, e.message));
                return;
            }
            total_fetched += fetched;
            if (fetched < MailCache.PREFETCH_NETWORK_CHUNK) {
                Utils.sync_log_detail (
                    "%s bodies “%s” done (fetched %u this wave)".printf (
                        this.sync_log_name,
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
                    && is_current_account (account)) {
                    try {
                        var indexed = yield this.mail_session.index_more_cached_bodies (
                            account,
                            folder,
                            120,
                            cancellable
                        );
                        if (indexed > 0) {
                            Utils.sync_log (
                                "%s body index idle “%s” +%u".printf (
                                    this.sync_log_name,
                                    folder.name,
                                    indexed
                                )
                            );
                        }
                    } catch (Error e) {
                        if (!(e is IOError.CANCELLED)) {
                            Utils.sync_log (
                                "%s body index idle “%s” failed: %s".printf (
                                    this.sync_log_name,
                                    folder.name,
                                    e.message
                                )
                            );
                        }
                    }
                }
                return;
            }
        }
    }

    /* Headers of every real folder, then bodies. resume reads the cursor file.
     * Returns false when the wave stops early and the cursor stays put. */
    private async bool run_sync_walk (
        Account account,
        Cancellable cancellable,
        GenericArray<Folder> ordered,
        bool resume
    ) {
        string phase = "headers";
        uint index = 0;
        if (resume && !load_sync_cursor (account, out phase, out index)) {
            phase = "headers";
            index = 0;
        }
        if (index > ordered.length)
            index = ordered.length;
        Utils.sync_log (
            "%s resume %s at %u/%u".printf (this.sync_log_name, phase, index, ordered.length)
        );

        if (phase == "headers") {
            if (index < ordered.length) {
                Utils.sync_log (
                    "%s — headers (%u/%u)".printf (
                        this.sync_log_name,
                        ordered.length - index,
                        ordered.length
                    )
                );
            }
            for (uint i = index; i < ordered.length; i++) {
                if (this.tearing_down || cancellable.is_cancelled () || !is_current_account (account))
                    return false;
                yield wait_if_sending ();
                yield wait_for_folder_sync ();
                var folder = ordered[i];
                int group = 2;
                var all = folders_from_tree (false);
                for (uint n = 0; n < all.length; n++) {
                    if (all[n].full_name == folder.full_name) {
                        group = sync_folder_group (all, n);
                        break;
                    }
                }
                var step = group == 0 ? 4 : group == 1 ? 5 : group == 3 ? 7 : 6;
                Utils.sync_log_detail (
                    "%s step %d — “%s” (%u/%u)".printf (
                        this.sync_log_name,
                        step,
                        folder.name,
                        i + 1,
                        ordered.length
                    )
                );
                var ok = yield align_folder_headers (account, folder);
                if (!ok) {
                    save_sync_cursor (account, "headers", i);
                    Utils.sync_log (
                        "%s headers stopped at “%s” — cursor kept".printf (
                            this.sync_log_name,
                            folder.name
                        )
                    );
                    return false;
                }
                save_sync_cursor (account, "headers", i + 1);
            }
            phase = "bodies";
            index = 0;
            save_sync_cursor (account, "bodies", 0);
        }

        Utils.sync_log ("%s step 8 — bodies".printf (this.sync_log_name));
        for (uint i = index; i < ordered.length; i++) {
            if (this.tearing_down || cancellable.is_cancelled () || !is_current_account (account))
                return false;
            yield wait_for_folder_sync ();
            yield prefetch_folder_bodies (account, ordered[i], cancellable, true);
            save_sync_cursor (account, "bodies", i + 1);
        }

        clear_sync_cursor ();
        return true;
    }

    /* Same folders as startup sync, with the folder on screen moved to the front. */
    private GenericArray<Folder> scheduled_sync_order () {
        var ordered = sync_folder_order ();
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

    private async void startup_refresh (Cancellable cancellable) {
        this.calendar_view?.sync_with_mail ();
        this.contacts_view?.flush_pending_changes ();
        var account = this.selected_account;
        if (this.mail_session == null || account == null || account.kind == AccountKind.LOCAL || !account.has_mail)
            return;
        if (this.startup_sync_active)
            return;

        this.startup_sync_active = true;
        this.mailbox_bootstrapping = false;
        var finished = false;
        push_background_status (_("Checking folders…"));
        try {
            Utils.sync_log ("startup sync step 1 — cache_first (lists already on screen)");
            if (cancellable.is_cancelled () || this.tearing_down)
                return;

            if (!yield refresh_sync_tree (account, cancellable))
                return;
            if (!is_current_account (account) || cancellable.is_cancelled ())
                return;

            watch_new_mail_folders.begin ();
            yield flush_pending_before_sync ();
            if (!is_current_account (account) || cancellable.is_cancelled ())
                return;
            if (this.mail_session.has_blocking_local_flushes ()) {
                Utils.sync_log ("startup sync step 3 still running — headers wait");
                return;
            }

            var ordered = sync_folder_order ();
            if (!yield run_sync_walk (account, cancellable, ordered, true))
                return;
            finished = true;
            Utils.sync_log ("startup sync finished");
        } finally {
            this.startup_sync_active = false;
            this.mailbox_bootstrapping = false;
            pop_background_status ();
            if (!this.tearing_down && !this.send_in_progress
                && (finished || this.mail_check_parked || this.mail_check_wanted))
                flush_parked_mail_check ();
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
