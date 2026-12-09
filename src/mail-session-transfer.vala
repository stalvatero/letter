/* Mail.MailSession — transfer flush: chunked moves, vanished UID recovery, destination claims. */

public partial class Mail.MailSession {
    private void bump_transfer_pending (Account account, Folder folder, int delta) {
        var key = flag_flush_key (account, folder);
        uint n = 0;
        if (this.transfer_pending.contains (key))
            n = this.transfer_pending.get (key);
        if (delta > 0)
            n += (uint) delta;
        else if (n > 0)
            n--;
        if (n == 0)
            this.transfer_pending.remove (key);
        else
            this.transfer_pending.set (key, n);
    }

    private async void pump_transfer_flush () {
        if (this.transfer_flush_running)
            return;

        this.transfer_flush_running = true;
        this.flush_force = true;
        clear_expired_transfer_parks ();
        try {
            while (this.transfer_flush_queue.length > 0) {
                var idx = pick_runnable_transfer_job_index ();
                if (idx < 0) {
                    Utils.sync_log ("move flush wave idle — %u job(s) left".printf (
                        this.transfer_flush_queue.length
                    ));
                    break;
                }
                var job = this.transfer_flush_queue[(uint) idx];
                this.transfer_flush_queue.remove_index ((uint) idx);
                this.transfer_flush_current = job;
                this.transfer_flush_done = 0;
                try {
                    yield flush_folder_transfers (job);
                } finally {
                    this.transfer_flush_current = null;
                    this.transfer_flush_done = 0;
                }
            }
        } finally {
            this.transfer_flush_running = false;
            if (!has_blocking_local_flushes ())
                this.flush_force = false;
            /* Drop mid-flush snapshots (or clear) now that RAM matches reality. */
            persist_mutation_registry_now ();
            /* Flags often enqueue mid-move; keep the pump warm. */
            pump_flag_flush.begin ();
        }
    }

    /* Prefer light moves, then interactive Archive, then archive-subtree bulk. */
    private int pick_runnable_transfer_job_index () {
        int light = -1;
        int heavy_interactive = -1;
        int heavy_bulk = -1;
        for (uint i = 0; i < this.transfer_flush_queue.length; i++) {
            var job = this.transfer_flush_queue[i];
            if (transfer_job_is_parked (job))
                continue;
            if (folder_is_parkable_heavy (job.destination)) {
                if (transfer_job_is_bulk_archive_source (job)) {
                    if (heavy_bulk < 0)
                        heavy_bulk = (int) i;
                } else if (heavy_interactive < 0) {
                    heavy_interactive = (int) i;
                }
            } else if (light < 0) {
                light = (int) i;
            }
        }
        if (light >= 0)
            return light;
        if (heavy_interactive >= 0)
            return heavy_interactive;
        return heavy_bulk;
    }

    /* Archive-subtree reshuffles — lower priority than Inbox→Archive / Trash. */
    private static bool transfer_job_is_bulk_archive_source (TransferFlushJob job) {
        return job.from.is_archive_mailbox;
    }

    private async void flush_folder_transfers (TransferFlushJob job) {
        Camel.Folder source_folder;
        Camel.Folder dest_folder;
        try {
            source_folder = yield open_camel_folder (job.account, job.from, null);
            dest_folder = yield open_camel_folder (job.account, job.destination, null);
        } catch (Error e) {
            warning ("Could not move messages: %s", e.message);
            finish_transfer_job (job, 0, e.message);
            return;
        }

        /* Only drop UIDs already at the destination — never drop because Camel
         * cleared the source summary after a cancelled Graph call. */
        claim_uids_already_at_destination (job, dest_folder, 0);
        if (job.uids.length == 0) {
            Utils.sync_log ("move flush “%s” → “%s” nothing left to move".printf (
                job.from.name,
                job.destination.name
            ));
            bump_transfer_pending (job.account, job.from, -1);
            if (job.from.full_name != job.destination.full_name)
                bump_transfer_pending (job.account, job.destination, -1);
            return;
        }

        if (job.chunk_size == 0)
            job.chunk_size = TRANSFER_CHUNK_START;

        /* Chunked Graph moves. Pause only for send — not for open-body. */
        uint done = 0;
        this.transfer_flush_done = 0;
        var t0 = Utils.sync_tick ();
        var logged_send_pause = false;
        while (done < job.uids.length) {
            if (this.send_waiters > 0) {
                if (!logged_send_pause) {
                    Utils.sync_log ("move flush paused “%s” for send (%u/%u)".printf (
                        job.from.name,
                        done,
                        job.uids.length
                    ));
                    logged_send_pause = true;
                }
                Timeout.add (100, flush_folder_transfers.callback);
                yield;
                continue;
            }
            logged_send_pause = false;

            this.transfer_flush_done = done;
            schedule_mutation_registry_save ();

            /* Skip UIDs already confirmed at destination. */
            while (done < job.uids.length
                && message_at_destination (dest_folder, job.uids[done])) {
                rekey_body (job.account, job.from, job.uids[done], job.destination, job.uids[done]);
                done++;
            }
            if (done >= job.uids.length)
                break;

            var chunk_cap = job.chunk_size;
            if (chunk_cap < TRANSFER_CHUNK_MIN)
                chunk_cap = TRANSFER_CHUNK_MIN;
            var batch = new GenericArray<string> ();
            for (uint i = done; i < job.uids.length && batch.length < chunk_cap; i++) {
                var uid = job.uids[i];
                if (message_at_destination (dest_folder, uid))
                    break;
                /* Camel transfer needs a local summary row. After cancel we
                 * refresh source; if still missing, leave for later refresh. */
                if (source_folder.get_message_info (uid) == null)
                    break;
                batch.add (uid);
            }
            if (batch.length == 0) {
                var uid = job.uids[done];
                /* Prefer the local dest summary first — a full refresh_info on
                 * a large destination can exceed the brief budget and stall
                 * recovery after a cancelled transfer. */
                if (message_at_destination (dest_folder, uid)) {
                    rekey_body (job.account, job.from, uid, job.destination, uid);
                    Utils.sync_log ("move flush claimed at destination “%s” (%u/%u)".printf (
                        job.from.name,
                        done + 1,
                        job.uids.length
                    ));
                    done++;
                    job.stall_rounds = 0;
                    Idle.add (flush_folder_transfers.callback);
                    yield;
                    continue;
                }
                /* Dest summary is often stale after frozen transfers. Probe by
                 * id before waiting on Camel refresh — Graph may already have
                 * finished the move from a prior session. */
                {
                    var hit = yield try_fetch_uid_exists (dest_folder, uid, TRANSFER_DEST_PROBE_SECS);
                    if (hit == true) {
                        rekey_body (job.account, job.from, uid, job.destination, uid);
                        Utils.sync_log ("move flush claimed via fetch “%s” → “%s” (%u/%u)".printf (
                            job.from.name,
                            job.destination.name,
                            done + 1,
                            job.uids.length
                        ));
                        done++;
                        job.stall_rounds = 0;
                        Idle.add (flush_folder_transfers.callback);
                        yield;
                        continue;
                    }
                }
                if (source_folder.get_message_info (uid) == null) {
                    yield refresh_folder_info (source_folder, true, null, REFRESH_INFO_BRIEF);
                    if (message_at_destination (dest_folder, uid)) {
                        rekey_body (job.account, job.from, uid, job.destination, uid);
                        done++;
                        job.stall_rounds = 0;
                        Idle.add (flush_folder_transfers.callback);
                        yield;
                        continue;
                    }
                    if (source_folder.get_message_info (uid) == null) {
                        /* Server rule / other client / prior cancelled Graph move:
                         * UID left the source summary. Locate or drop — never spin. */
                        yield resolve_vanished_transfer_uid (
                            job,
                            done,
                            source_folder,
                            dest_folder,
                            true
                        );
                        if (transfer_job_is_parked (job))
                            return;
                        job.stall_rounds = 0;
                        Idle.add (flush_folder_transfers.callback);
                        yield;
                        continue;
                    }
                }
                continue;
            }

            for (uint i = 0; i < batch.length; i++) {
                if (source_folder.get_message_info (batch[i]) != null)
                    yield capture_local_body (job.account, job.from, batch[i], source_folder);
            }

#if HAVE_CAMEL_3_58
            GenericArray<weak string>? transferred = null;
#else
            GenericArray<string>? transferred = null;
#endif
            try {
                yield enter_camel (true);
                ulong parent_id = 0;
                uint timeout_id = 0;
                var timeout_secs = folder_is_heavy (job.destination)
                    ? TRANSFER_CHUNK_TIMEOUT_HEAVY_SECS
                    : TRANSFER_CHUNK_TIMEOUT_SECS;
                var timed = bound_cancellable (
                    null,
                    timeout_secs,
                    out parent_id,
                    out timeout_id
                );
                this.transfer_op_cancellable = timed;
                freeze_folders_for_transfer (source_folder, dest_folder);
                try {
                    var xfer_t0 = Utils.sync_tick ();
                    yield source_folder.transfer_messages_to (
                        batch,
                        dest_folder,
                        job.delete_original,
                        Priority.DEFAULT,
                        timed,
                        out transferred
                    );
                    Utils.sync_log ("move flush Graph transfer “%s” → “%s” chunk %u %s".printf (
                        job.from.name,
                        job.destination.name,
                        batch.length,
                        Utils.sync_ms (xfer_t0)
                    ));
                } finally {
                    thaw_folders_for_transfer (source_folder, dest_folder);
                    if (this.transfer_op_cancellable == timed)
                        this.transfer_op_cancellable = null;
                    unbind_cancellable (null, parent_id, timeout_id);
                    leave_camel (true);
                }
            } catch (Error e) {
                this.camel_epoch++;
                this.camel_busy = false;

                if (Utils.is_cancelled_error (e)) {
                    if (this.send_waiters > 0) {
                        Utils.sync_log ("move flush interrupted for send (%u/%u)".printf (
                            done,
                            job.uids.length
                        ));
                        Timeout.add (100, flush_folder_transfers.callback);
                        yield;
                        continue;
                    }

                    /* Graph may have committed even though Camel timed out.
                     * Prefer dest id probe over summary — large Archive
                     * summaries stay stale without an expensive refresh_info. */
                    var claimed = claim_batch_arrived (job, batch, done, dest_folder, transferred);
                    if (claimed == 0)
                        claimed = yield claim_batch_arrived_via_fetch (job, batch, done, dest_folder);
                    if (claimed == 0) {
                        yield refresh_folder_info (source_folder, true, null, REFRESH_INFO_BRIEF);
                        claimed = claim_batch_arrived (job, batch, done, dest_folder, transferred);
                        if (claimed == 0)
                            claimed = yield claim_batch_arrived_via_fetch (job, batch, done, dest_folder);
                    }
                    if (claimed > 0) {
                        done += claimed;
                        Utils.sync_log ("move flush after timeout: %u/%u of chunk at destination".printf (
                            claimed,
                            batch.length
                        ));
                        job.stall_rounds = 0;
                        Idle.add (flush_folder_transfers.callback);
                        yield;
                        continue;
                    }

                    /* Restore Camel source summary so the next attempt can see UIDs. */
                    if (source_folder.get_message_info (batch[0]) == null)
                        yield refresh_folder_info (source_folder, true, null, REFRESH_INFO_BRIEF);

                    if (source_folder.get_message_info (batch[0]) == null) {
                        yield resolve_vanished_transfer_uid (
                            job,
                            done,
                            source_folder,
                            dest_folder,
                            false
                        );
                        if (transfer_job_is_parked (job))
                            return;
                        /* resolve dropped, deferred, or claimed — continue wave. */
                        job.stall_rounds = 0;
                        Idle.add (flush_folder_transfers.callback);
                        yield;
                        continue;
                    }

                    job.stall_rounds++;
                    var left = job.uids.length > done ? job.uids.length - done : 0;
                    /* After a hang, shrink to one UID so later UIDs can make
                     * progress instead of re-timing out on the same batch. */
                    if (job.chunk_size > TRANSFER_CHUNK_MIN) {
                        Utils.sync_log ("move flush hang — shrink chunk %u → 1 (%u left)".printf (
                            job.chunk_size,
                            left
                        ));
                        job.chunk_size = TRANSFER_CHUNK_MIN;
                        job.stall_rounds = 0;
                        Timeout.add (500, flush_folder_transfers.callback);
                        yield;
                        continue;
                    }
                    if (source_folder.get_message_info (batch[0]) == null) {
                        /* After cancelled move: locate/claim only — never purge
                         * (Graph may still be settling). */
                        yield resolve_vanished_transfer_uid (
                            job,
                            done,
                            source_folder,
                            dest_folder,
                            false
                        );
                        if (transfer_job_is_parked (job))
                            return;
                        job.stall_rounds = 0;
                        Idle.add (flush_folder_transfers.callback);
                        yield;
                        continue;
                    }
                    if (job.stall_rounds <= 2) {
                        Utils.sync_log ("move flush timeout — retry uid (%u left)".printf (left));
                        Timeout.add (750, flush_folder_transfers.callback);
                        yield;
                        continue;
                    }

                    Utils.sync_log ("move flush stall — defer uid to end (%u left)".printf (left));
                    job.stall_rounds = 0;
                    defer_transfer_range (job, done, 1);
                    Timeout.add (job.uids.length < 2 ? 2000 : 250, flush_folder_transfers.callback);
                    yield;
                    continue;
                }

                if (is_missing_on_server (e)) {
                    /* Check dest summary / id probe first; a full dest refresh_info
                     * can exceed the brief budget on large folders. */
                    var claimed = claim_batch_arrived (job, batch, done, dest_folder, null);
                    if (claimed == 0)
                        claimed = yield claim_batch_arrived_via_fetch (job, batch, done, dest_folder);
                    if (claimed > 0) {
                        done += claimed;
                        Utils.sync_log ("move flush partial missing — arrived %u/%u".printf (
                            claimed,
                            batch.length
                        ));
                        job.stall_rounds = 0;
                        Idle.add (flush_folder_transfers.callback);
                        yield;
                        continue;
                    }

                    var gone_from_source = 0u;
                    for (uint i = 0; i < batch.length; i++) {
                        if (source_folder.get_message_info (batch[i]) == null)
                            gone_from_source++;
                    }

                    /* Gone from source and not at dest yet — locate carefully. */
                    if (gone_from_source > 0
                        && source_folder.get_message_info (batch[0]) == null) {
                        yield resolve_vanished_transfer_uid (
                            job,
                            done,
                            source_folder,
                            dest_folder,
                            true
                        );
                        if (transfer_job_is_parked (job))
                            return;
                        job.stall_rounds = 0;
                        Idle.add (flush_folder_transfers.callback);
                        yield;
                        continue;
                    }

                    /* Still in source: Graph ErrorItemNotFound is often a batch
                     * flake — must not spin. Shrink to 1 and back off. */
                    var left = job.uids.length > done ? job.uids.length - done : 0;
                    job.stall_rounds++;
                    if (job.chunk_size > TRANSFER_CHUNK_MIN) {
                        Utils.sync_log ("move flush missing flake — shrink chunk %u → 1 (%u left): %s".printf (
                            job.chunk_size,
                            left,
                            e.message ?? ""
                        ));
                        job.chunk_size = TRANSFER_CHUNK_MIN;
                        job.stall_rounds = 0;
                        Timeout.add (500, flush_folder_transfers.callback);
                        yield;
                        continue;
                    }
                    if (job.stall_rounds <= 3) {
                        Utils.sync_log ("move flush missing flake — retry uid (%u left): %s".printf (
                            left,
                            e.message ?? ""
                        ));
                        Timeout.add (1000, flush_folder_transfers.callback);
                        yield;
                        continue;
                    }

                    Utils.sync_log ("move flush missing flake — defer uid (%u left): %s".printf (
                        left,
                        e.message ?? ""
                    ));
                    job.stall_rounds = 0;
                    defer_transfer_range (job, done, 1);
                    Timeout.add (1500, flush_folder_transfers.callback);
                    yield;
                    continue;
                }

                warning ("Could not move messages: %s", e.message);
                finish_transfer_job (job, done, e.message);
                return;
            }

            for (uint i = 0; i < batch.length; i++) {
                var uid = batch[i];
                var new_uid = uid;
                if (transferred != null && i < transferred.length
                    && transferred[i] != null && transferred[i].length > 0)
                    new_uid = transferred[i];
                Message? message = null;
                var msg_index = done + i;
                if (job.messages != null && msg_index < job.messages.length)
                    message = job.messages[msg_index];
                note_transferred_uid (job, uid, new_uid, message);
            }

            job.stall_rounds = 0;
            if (job.chunk_size < TRANSFER_CHUNK_DEFAULT) {
                job.chunk_size = job.chunk_size * 2;
                if (job.chunk_size > TRANSFER_CHUNK_DEFAULT)
                    job.chunk_size = TRANSFER_CHUNK_DEFAULT;
            }
            done += batch.length;
            Utils.sync_log ("move flush “%s” → “%s” %u/%u (chunk %u) %s".printf (
                job.from.name,
                job.destination.name,
                done,
                job.uids.length,
                batch.length,
                Utils.sync_ms (t0)
            ));

            Idle.add (flush_folder_transfers.callback);
            yield;
        }

        apply_camel_counts (job.from, source_folder);
        apply_camel_counts (job.destination, dest_folder);
        bump_transfer_pending (job.account, job.from, -1);
        if (job.from.full_name != job.destination.full_name)
            bump_transfer_pending (job.account, job.destination, -1);
    }

    private static bool message_at_destination (Camel.Folder dest, string uid) {
        return dest.get_message_info (uid) != null;
    }

    /* After a timed-out Graph move, the dest summary is often stale on large
     * folders. get_message(uid) can still confirm the item landed. */
    private async uint claim_batch_arrived_via_fetch (
        TransferFlushJob job,
        GenericArray<string> batch,
        uint done,
        Camel.Folder dest
    ) {
        uint claimed = 0;
        for (uint i = 0; i < batch.length; i++) {
            var uid = batch[i];
            if (message_at_destination (dest, uid)) {
                rekey_body (job.account, job.from, uid, job.destination, uid);
                claimed++;
                continue;
            }
            var hit = yield try_fetch_uid_exists (dest, uid, TRANSFER_DEST_PROBE_SECS);
            if (hit != true)
                break;
            rekey_body (job.account, job.from, uid, job.destination, uid);
            var msg_index = done + i;
            if (job.messages != null && msg_index < job.messages.length) {
                var message = job.messages[msg_index];
                if (message != null)
                    message.uid = uid;
            }
            Utils.sync_log ("move flush claimed via dest fetch “%s”".printf (job.destination.name));
            claimed++;
        }
        return claimed;
    }

    /* UID vanished from the source Camel summary (server rule, other client,
     * or a cancelled Graph move that already committed). Locate it in likely
     * folders. Only purge local data when @allow_purge and every probe
     * confirms absence — a single-folder ErrorItemNotFound is not enough. */
    private async void resolve_vanished_transfer_uid (
        TransferFlushJob job,
        uint index,
        Camel.Folder source_folder,
        Camel.Folder dest_folder,
        bool allow_purge
    ) {
        if (index >= job.uids.length)
            return;
        var uid = job.uids[index];
        var left = job.uids.length > index ? job.uids.length - index : 0;
        var remaining_after = left > 0 ? left - 1 : 0;

        if (message_at_destination (dest_folder, uid)) {
            rekey_body (job.account, job.from, uid, job.destination, uid);
            remove_transfer_uid_at (job, index);
            Utils.sync_log ("move flush locate: already at “%s” (%u left)".printf (
                job.destination.name,
                remaining_after
            ));
            return;
        }

        /* Dest id probe first — the usual landing place after a hung move. */
        var dest_hit = yield try_fetch_uid_exists (dest_folder, uid, TRANSFER_DEST_PROBE_SECS);
        if (dest_hit == true) {
            rekey_body (job.account, job.from, uid, job.destination, uid);
            remove_transfer_uid_at (job, index);
            Utils.sync_log ("move flush locate: fetched at “%s” (%u left)".printf (
                job.destination.name,
                remaining_after
            ));
            return;
        }

        bool confirmed_absent;
        bool reachable_unindexed;
        var found = yield seek_vanished_uid (
            job.account,
            job.from,
            job.destination,
            uid,
            source_folder,
            dest_folder,
            out confirmed_absent,
            out reachable_unindexed
        );
        if (found != null) {
            rekey_body (job.account, job.from, uid, found, uid);
            remove_transfer_uid_at (job, index);
            Utils.sync_log ("move flush locate: “%s” now in “%s” — drop from queue (%u left)".printf (
                job.from.name,
                found.name,
                remaining_after
            ));
            return;
        }

        if (confirmed_absent && allow_purge) {
            yield forget_vanished_transfer_uid (job.account, job.from, source_folder, uid);
            remove_transfer_uid_at (job, index);
            Utils.sync_log ("move flush locate: confirmed absent in all probed folders — drop (%u left)".printf (
                remaining_after
            ));
            return;
        }

        /* Not safe to purge: keep body. Defer this UID and keep draining the
         * rest of the job in the same wave (do not park the whole remainder). */
        if (folder_is_parkable_heavy (job.destination) && !allow_purge) {
            Utils.sync_log ("move flush locate: defer uid after cancel (%u left) — %s".printf (
                remaining_after,
                confirmed_absent
                    ? "absent after cancel"
                    : (reachable_unindexed ? "reachable unindexed" : "unconfirmed after cancel")
            ));
            defer_transfer_range (job, index, 1);
            return;
        }

        remove_transfer_uid_at (job, index);
        if (confirmed_absent && !allow_purge) {
            Utils.sync_log ("move flush locate: absent after cancel — keep local body (%u left)".printf (
                remaining_after
            ));
        } else if (reachable_unindexed) {
            Utils.sync_log ("move flush locate: still reachable by id, folder unknown — keep local body (%u left)".printf (
                remaining_after
            ));
        } else {
            Utils.sync_log ("move flush locate: unconfirmed — keep local body, skip move (%u left)".printf (
                remaining_after
            ));
        }
    }

    private void remove_transfer_uid_at (TransferFlushJob job, uint index) {
        if (index >= job.uids.length)
            return;
        var uids = new GenericArray<string> ();
        GenericArray<Message>? messages = null;
        if (job.messages != null)
            messages = new GenericArray<Message> ();
        for (uint i = 0; i < job.uids.length; i++) {
            if (i == index)
                continue;
            uids.add (job.uids[i]);
            if (messages != null && job.messages != null && i < job.messages.length)
                messages.add (job.messages[i]);
        }
        job.uids = uids;
        job.messages = messages;
        schedule_mutation_registry_save ();
    }

    private async void forget_vanished_transfer_uid (
        Account account,
        Folder from,
        Camel.Folder source_folder,
        string uid
    ) {
        var key = body_key (account, from, uid);
        forget_body_cache_key (key);
        yield drop_disk_body (source_folder, uid, null);
    }

    /* Walk likely folders once. Returns the folder when found; otherwise sets
     * confirmed_absent only if every get_message probe returned NOT_FOUND. */
    private async Folder? seek_vanished_uid (
        Account account,
        Folder from,
        Folder destination,
        string uid,
        Camel.Folder source_folder,
        Camel.Folder dest_folder,
        out bool confirmed_absent,
        out bool reachable_unindexed
    ) {
        confirmed_absent = false;
        reachable_unindexed = false;

        var candidates = yield transfer_locate_candidates (account, from, destination);
        var dest_full = dest_folder.get_full_name () ?? destination.full_name;

        /* Pass 1: local Camel summaries only (fast). */
        for (uint i = 0; i < candidates.length; i++) {
            var folder = candidates[i];
            try {
                var camel = folder.full_name == destination.full_name
                    ? dest_folder
                    : yield open_camel_folder (account, folder, null);
                if (camel.get_message_info (uid) != null)
                    return folder;
            } catch (Error e) {
                debug ("locate open “%s”: %s", folder.name, e.message);
            }
        }

        /* Pass 2: brief refresh on small likely targets (not Archive). */
        for (uint i = 0; i < candidates.length; i++) {
            var folder = candidates[i];
            if (folder_is_heavy (folder))
                continue;
            try {
                var camel = folder.full_name == destination.full_name
                    ? dest_folder
                    : yield open_camel_folder (account, folder, null);
                yield refresh_folder_info (camel, true, null, REFRESH_INFO_BRIEF);
                if (camel.get_message_info (uid) != null)
                    return folder;
            } catch (Error e) {
                debug ("locate refresh “%s”: %s", folder.name, e.message);
            }
        }

        /* Pass 3: folder-scoped get_message by id on source + every candidate.
         * NOT_FOUND in one folder is not global deletion on Graph. */
        bool any_unknown = false;
        bool any_hit = false;
        uint missing_probes = 0;
        uint total_probes = 0;

        var source_hit = yield try_fetch_uid_exists (source_folder, uid);
        total_probes++;
        if (source_hit == true) {
            any_hit = true;
            reachable_unindexed = true;
        } else if (source_hit == false) {
            missing_probes++;
        } else {
            any_unknown = true;
        }

        for (uint i = 0; i < candidates.length; i++) {
            var folder = candidates[i];
            if (folder.full_name == from.full_name)
                continue;

            Camel.Folder camel;
            if (folder.full_name == destination.full_name || folder.full_name == dest_full) {
                camel = dest_folder;
            } else {
                try {
                    camel = yield open_camel_folder (account, folder, null);
                } catch (Error e) {
                    debug ("locate fetch-open “%s”: %s", folder.name, e.message);
                    any_unknown = true;
                    continue;
                }
            }

            var probe_secs = (folder.full_name == destination.full_name
                || folder_is_heavy (folder))
                ? TRANSFER_DEST_PROBE_SECS
                : 8;
            var hit = yield try_fetch_uid_exists (camel, uid, probe_secs);
            total_probes++;
            if (hit == true)
                return folder;
            if (hit == false)
                missing_probes++;
            else
                any_unknown = true;
        }

        if (any_hit && !any_unknown) {
            /* Source get_message worked but no folder claimed it — keep body. */
            reachable_unindexed = true;
            return null;
        }

        confirmed_absent = !any_unknown && !any_hit
            && total_probes > 0
            && missing_probes == total_probes;
        return null;
    }

    private async bool? try_fetch_uid_exists (
        Camel.Folder camel_folder,
        string uid,
        uint timeout_secs = 8
    ) {
        ulong parent_id = 0;
        uint timeout_id = 0;
        var timed = bound_cancellable (null, timeout_secs > 0 ? timeout_secs : 8, out parent_id, out timeout_id);
        try {
            yield enter_camel (true);
            try {
                var mime = yield camel_folder.get_message (uid, Priority.DEFAULT, timed);
                return mime != null;
            } finally {
                leave_camel (true);
            }
        } catch (Error e) {
            if (is_missing_on_server (e) || error_text_means_missing (e.message))
                return false;
            if (Utils.is_cancelled_error (e))
                return null;
            Utils.sync_log ("locate probe get_message “%s”: %s".printf (
                camel_folder.get_full_display_name () ?? camel_folder.get_full_name () ?? "?",
                e.message
            ));
            return null;
        } finally {
            unbind_cancellable (null, parent_id, timeout_id);
        }
    }

    private async GenericArray<Folder> transfer_locate_candidates (
        Account account,
        Folder from,
        Folder destination
    ) {
        var out = new GenericArray<Folder> ();
        var seen = new HashTable<string, uint8> (str_hash, str_equal);

        if (destination.full_name != from.full_name) {
            seen.set (destination.full_name, 1);
            out.add (destination);
        }

        GenericArray<Folder> folders;
        try {
            folders = yield list_folders (account, null, false);
        } catch (Error e) {
            debug ("locate folder list: %s", e.message);
            return out;
        }

        Folder? trash = null;
        Folder? junk = null;
        Folder? archive = null;
        Folder? inbox = null;
        Folder? sent = null;
        for (uint i = 0; i < folders.length; i++) {
            switch (folders[i].kind) {
                case FolderKind.TRASH:
                    if (trash == null)
                        trash = folders[i];
                    break;
                case FolderKind.JUNK:
                    if (junk == null)
                        junk = folders[i];
                    break;
                case FolderKind.ARCHIVE:
                case FolderKind.ALL:
                    if (archive == null)
                        archive = folders[i];
                    break;
                case FolderKind.INBOX:
                    if (inbox == null)
                        inbox = folders[i];
                    break;
                case FolderKind.SENT:
                    if (sent == null)
                        sent = folders[i];
                    break;
                default:
                    break;
            }
        }

        Folder?[] priority = { trash, junk, archive, inbox, sent };
        for (uint i = 0; i < priority.length; i++) {
            var folder = priority[i];
            if (folder == null || folder.full_name == from.full_name)
                continue;
            if (seen.contains (folder.full_name))
                continue;
            seen.set (folder.full_name, 1);
            out.add (folder);
        }

        /* Siblings under the same parent (e.g. other Inbox children). */
        var slash = from.full_name.last_index_of_char ('/');
        var parent = slash > 0 ? from.full_name.substring (0, slash) : "";
        for (uint i = 0; i < folders.length && out.length < 16; i++) {
            var folder = folders[i];
            if (parent.length == 0)
                continue;
            if (folder.full_name == from.full_name)
                continue;
            if (!folder.full_name.has_prefix (parent + "/"))
                continue;
            if (folder.full_name.contains ("/")
                && folder.full_name.substring (parent.length + 1).contains ("/"))
                continue;
            if (seen.contains (folder.full_name))
                continue;
            seen.set (folder.full_name, 1);
            out.add (folder);
        }
        return out;
    }

    /* Drop leading UIDs that already live in dest (same Graph id across folders). */
    private void claim_uids_already_at_destination (
        TransferFlushJob job,
        Camel.Folder dest,
        uint from_index
    ) {
        if (from_index >= job.uids.length)
            return;

        var kept_uids = new GenericArray<string> ();
        GenericArray<Message>? kept_messages = null;
        if (job.messages != null)
            kept_messages = new GenericArray<Message> ();

        for (uint i = 0; i < from_index; i++) {
            kept_uids.add (job.uids[i]);
            if (kept_messages != null && job.messages != null && i < job.messages.length)
                kept_messages.add (job.messages[i]);
        }
        for (uint i = from_index; i < job.uids.length; i++) {
            var uid = job.uids[i];
            if (message_at_destination (dest, uid)) {
                rekey_body (job.account, job.from, uid, job.destination, uid);
                continue;
            }
            kept_uids.add (uid);
            if (kept_messages != null && job.messages != null && i < job.messages.length)
                kept_messages.add (job.messages[i]);
        }
        job.uids = kept_uids;
        job.messages = kept_messages;
    }

    /* How many leading UIDs of this batch are already at dest (prefix only). */
    private uint claim_batch_arrived (
        TransferFlushJob job,
        GenericArray<string> batch,
        uint done,
        Camel.Folder dest,
#if HAVE_CAMEL_3_58
        GenericArray<weak string>? transferred
#else
        GenericArray<string>? transferred
#endif
    ) {
        uint claimed = 0;
        for (uint i = 0; i < batch.length; i++) {
            var uid = batch[i];
            var new_uid = uid;
            if (transferred != null && i < transferred.length
                && transferred[i] != null && transferred[i].length > 0)
                new_uid = transferred[i];
            if (!message_at_destination (dest, uid) && !message_at_destination (dest, new_uid))
                break;
            Message? message = null;
            var msg_index = done + i;
            if (job.messages != null && msg_index < job.messages.length)
                message = job.messages[msg_index];
            note_transferred_uid (job, uid, new_uid, message);
            claimed++;
        }
        return claimed;
    }

    /* After repeated Graph timeouts, try other UIDs first instead of dropping. */
    private static void defer_transfer_range (TransferFlushJob job, uint index, uint count) {
        if (count == 0 || index >= job.uids.length)
            return;
        if (count > job.uids.length - index)
            count = job.uids.length - index;
        if (job.uids.length < 2 || count >= job.uids.length)
            return;

        var deferred_uids = new GenericArray<string> ();
        GenericArray<Message>? deferred_messages = null;
        if (job.messages != null)
            deferred_messages = new GenericArray<Message> ();

        for (uint i = 0; i < count; i++) {
            deferred_uids.add (job.uids[index + i]);
            if (deferred_messages != null && job.messages != null && index + i < job.messages.length)
                deferred_messages.add (job.messages[index + i]);
        }

        var uids = new GenericArray<string> ();
        GenericArray<Message>? messages = null;
        if (job.messages != null)
            messages = new GenericArray<Message> ();

        for (uint i = 0; i < job.uids.length; i++) {
            if (i >= index && i < index + count)
                continue;
            uids.add (job.uids[i]);
            if (messages != null && job.messages != null && i < job.messages.length)
                messages.add (job.messages[i]);
        }
        for (uint i = 0; i < deferred_uids.length; i++) {
            uids.add (deferred_uids[i]);
            if (messages != null && deferred_messages != null)
                messages.add (deferred_messages[i]);
        }

        job.uids = uids;
        job.messages = messages;
    }

    private void finish_transfer_job (TransferFlushJob job, uint done, string error) {
        bump_transfer_pending (job.account, job.from, -1);
        if (job.from.full_name != job.destination.full_name)
            bump_transfer_pending (job.account, job.destination, -1);

        var remaining = new GenericArray<string> ();
        for (uint i = done; i < job.uids.length; i++)
            remaining.add (job.uids[i]);
        if (remaining.length == 0) {
            schedule_mutation_registry_save ();
            return;
        }
        /* Never surface cancel/timeout as a user-visible transfer failure —
         * that un-hides archived mail and shows “operation cancelled”. */
        var down = error.down ();
        if (down.contains ("cancel") || down.contains ("annullat") || down.contains ("abgebrochen")) {
            Utils.sync_log ("move flush soft-fail (cancel) — requeue %u".printf (remaining.length));
            this.transfer_flush_queue.add (new TransferFlushJob () {
                account = job.account,
                from = job.from,
                destination = job.destination,
                uids = remaining,
                messages = null,
                delete_original = job.delete_original,
                chunk_size = job.chunk_size > 0 ? job.chunk_size : TRANSFER_CHUNK_START,
            });
            bump_transfer_pending (job.account, job.from, 1);
            if (job.from.full_name != job.destination.full_name)
                bump_transfer_pending (job.account, job.destination, 1);
            schedule_mutation_registry_save ();
            Timeout.add_seconds (3, () => {
                pump_transfer_flush.begin ();
                return Source.REMOVE;
            });
            return;
        }
        /* Item already gone on Graph — keep hides, do not toast. */
        if (error_text_means_missing (error)) {
            Utils.sync_log ("move flush soft-fail (missing) — drop %u without unhide".printf (remaining.length));
            schedule_mutation_registry_save ();
            return;
        }
        this.transfer_failed (job.account, job.from, remaining, error);
        schedule_mutation_registry_save ();
    }
}
