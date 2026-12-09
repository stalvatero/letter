/* Mail.MailSession — M365 folder types, deletes, empty folder, seen and flagged state, flag flush. */

public partial class Mail.MailSession {
    /* evolution-ews only hard-deletes / resolves "deleteditems" when the Camel
     * store summary has TYPE_TRASH (and TYPE_JUNK for Junk). Graph folder delta
     * sometimes leaves those bits unset (Flags=NOCHILDREN only) — then expunge
     * is a no-op and soft-delete cannot find Trash, so mail resurrects. */
    private async void ensure_m365_folder_types (Account account) throws Error {
        if (!backend_saves_sent_on_server (account))
            return;
        var uid = account.source_uid;
        if (uid == null || uid.length == 0)
            return;
        if (this.m365_folder_types_ok.get (uid))
            return;

        var tree_path = Path.build_filename (mail_cache_root (), uid, "folder-tree");
        if (!FileUtils.test (tree_path, FileTest.IS_REGULAR)) {
            this.m365_folder_types_ok.set (uid, true);
            return;
        }

        uint patched = 0;
        try {
            patched = patch_m365_folder_tree_types (tree_path);
        } catch (Error e) {
            warning ("Could not repair M365 folder types: %s", e.message);
            return;
        }

        /* Always reload once per account/session so an already-patched
         * folder-tree on disk replaces a stale in-memory summary (Flags
         * without TYPE_TRASH make Graph purge a silent no-op). */
        if (patched > 0)
            Utils.sync_log ("repaired %u M365 special-folder type flag(s) — reloading store".printf (patched));
        else
            Utils.sync_log ("reloading M365 store to apply special-folder type flags");

        unwatch_account_folders (uid);
        var service = ref_service (uid);
        if (service != null) {
            try {
                var offline = service as Camel.OfflineStore;
                if (offline != null && offline.get_online ())
                    yield offline.set_online (false, Priority.DEFAULT, null);
                else if (service.get_connection_status () == Camel.ServiceConnectionStatus.CONNECTED)
                    yield service.disconnect (true, Priority.DEFAULT, null);
            } catch (Error e) {
                debug ("Could not disconnect before M365 type reload: %s", e.message);
            }
            remove_service (service);
        }
        yield open_store (account, null, true);
        this.m365_folder_types_ok.set (uid, true);
    }

    private static uint patch_m365_folder_tree_types (string tree_path) throws Error {
        var key = new KeyFile ();
        key.load_from_file (tree_path, KeyFileFlags.NONE);
        var groups = key.get_groups ();
        uint patched = 0;
        foreach (unowned string group in groups) {
            if (group.has_prefix ("#"))
                continue;
            if (!key.has_key (group, "DisplayName"))
                continue;
            var display = key.get_string (group, "DisplayName");
            var kind = FolderKind.from_flags (0, display, display);
            uint32 type_bit = 0;
            switch (kind) {
                case FolderKind.INBOX:
                    type_bit = (uint32) Camel.FolderInfoFlags.TYPE_INBOX;
                    break;
                case FolderKind.OUTBOX:
                    type_bit = (uint32) Camel.FolderInfoFlags.TYPE_OUTBOX;
                    break;
                case FolderKind.TRASH:
                    type_bit = (uint32) Camel.FolderInfoFlags.TYPE_TRASH;
                    break;
                case FolderKind.JUNK:
                    type_bit = (uint32) Camel.FolderInfoFlags.TYPE_JUNK;
                    break;
                case FolderKind.SENT:
                    type_bit = (uint32) Camel.FolderInfoFlags.TYPE_SENT;
                    break;
                case FolderKind.DRAFTS:
                    type_bit = (uint32) Camel.FolderInfoFlags.TYPE_DRAFTS;
                    break;
                case FolderKind.ARCHIVE:
                case FolderKind.ALL:
                    type_bit = (uint32) Camel.FolderInfoFlags.TYPE_ARCHIVE;
                    break;
                default:
                    continue;
            }

            uint64 flags = 0;
            if (key.has_key (group, "Flags"))
                flags = key.get_uint64 (group, "Flags");
            var mask = (uint64) Folder.TYPE_MASK;
            if ((flags & mask) == type_bit)
                continue;
            flags = (flags & ~mask) | type_bit;
            key.set_uint64 (group, "Flags", flags);
            patched++;
        }
        if (patched > 0)
            key.save_to_file (tree_path);
        return patched;
    }

    public async void delete_message (Account account, Folder folder, string uid, Folder? trash, Cancellable? cancellable = null) throws Error {
        if (trash != null && folder.full_name != trash.full_name) {
            yield move_message (account, folder, uid, trash, cancellable);
            return;
        }

        yield ensure_m365_folder_types (account);
        if (backend_saves_sent_on_server (account) && folder.kind == FolderKind.JUNK) {
            var uids = new GenericArray<string> ();
            uids.add (uid);
            yield hard_delete_m365_junk (account, folder, uids, cancellable);
            if (folder.kind == FolderKind.DRAFTS)
                draft_removed (account, folder, uid);
            return;
        }

        /* Hard-delete (already in Trash, Drafts after send, or no Trash). */
        var camel_folder = yield open_camel_folder (account, folder, cancellable);
        camel_folder.set_message_flags (uid, Camel.MessageFlags.DELETED, Camel.MessageFlags.DELETED);
        drop_body (account, folder, uid);
        try {
            /* Graph Trash expunge wipes the whole folder — sync-only for one UID. */
            var do_expunge = !backend_saves_sent_on_server (account)
                || folder.kind != FolderKind.TRASH;
            yield push_deleted_and_expunge (camel_folder, folder.name, 1, true, do_expunge, cancellable);
        } catch (Error e) {
            warning ("Could not expunge deleted message: %s", e.message);
            throw e;
        }
        apply_camel_counts (folder, camel_folder);
        if (folder.kind == FolderKind.DRAFTS)
            draft_removed (account, folder, uid);
    }

    /* Mark deleted in the local Camel store only — server push waits for the
     * normal folder sync interval (routine soft-delete / flags). Draft revision
     * replace uses purge_replaced_draft instead so Microsoft 365 sees it now. */
    public async void delete_message_local (Account account, Folder folder, string uid) throws Error {
        var camel_folder = yield open_camel_folder (account, folder, null);
        camel_folder.set_message_flags (uid, Camel.MessageFlags.DELETED, Camel.MessageFlags.DELETED);
        drop_body (account, folder, uid);
        apply_camel_counts (folder, camel_folder);
        if (folder.kind == FolderKind.DRAFTS)
            draft_removed (account, folder, uid);
        /* Queue DELETED so the soft-deleted UID disappears on the server too. */
        var uids = new GenericArray<string> ();
        uids.add (uid);
        enqueue_flag_flush (account, folder, uids);
    }

    public async void delete_uids (Account account, Folder folder, GenericArray<string> uids, Folder? trash) throws Error {
        if (uids.length == 0)
            return;
        if (trash != null && folder.full_name != trash.full_name) {
            enqueue_move_messages (account, folder, trash, uids, null);
            return;
        }

        yield ensure_m365_folder_types (account);
        if (backend_saves_sent_on_server (account) && folder.kind == FolderKind.JUNK) {
            yield hard_delete_m365_junk (account, folder, uids, null);
            return;
        }

        var camel_folder = yield open_camel_folder (account, folder, null);
        camel_folder.freeze ();
        try {
            for (uint i = 0; i < uids.length; i++) {
                camel_folder.set_message_flags (
                    uids[i],
                    Camel.MessageFlags.DELETED,
                    Camel.MessageFlags.DELETED
                );
                drop_body (account, folder, uids[i]);
            }
        } finally {
            camel_folder.thaw ();
        }
        apply_camel_counts (folder, camel_folder);
        /* Hard-delete: Graph Trash uses sync only (expunge = empty entire Trash). */
        var do_expunge = !backend_saves_sent_on_server (account)
            || folder.kind != FolderKind.TRASH;
        yield push_deleted_and_expunge (camel_folder, folder.name, uids.length, true, do_expunge, null);
    }

    public async void empty_folder (Account account, Folder folder) throws Error {
        if (folder.is_virtual_view)
            return;

        yield ensure_m365_folder_types (account);
        var camel_folder = yield open_camel_folder (account, folder, null);
        var raw = folder_list_uids (camel_folder);
        if (raw.length == 0) {
            folder.unread = 0;
            folder.total = 0;
            return;
        }

        if (backend_saves_sent_on_server (account) && folder.kind == FolderKind.JUNK) {
            yield hard_delete_m365_junk (account, folder, raw, null);
            folder.unread = 0;
            folder.total = 0;
            Utils.sync_log ("empty “%s” %u messages done".printf (folder.name, raw.length));
            return;
        }

        camel_folder.freeze ();
        try {
            for (uint i = 0; i < raw.length; i++) {
                camel_folder.set_message_flags (
                    raw[i],
                    Camel.MessageFlags.DELETED,
                    Camel.MessageFlags.DELETED
                );
                drop_body (account, folder, raw[i]);
            }
        } finally {
            camel_folder.thaw ();
        }
        folder.unread = 0;
        folder.total = 0;
        /* Empty Trash: always expunge after sync (IMAP + Graph Trash). */
        yield push_deleted_and_expunge (camel_folder, folder.name, raw.length, true, true, null);
        Utils.sync_log ("empty “%s” %u messages done".printf (folder.name, raw.length));
    }

    /* Graph Junk: DELETED+sync on Junk only soft-moves to Trash (expunge on
     * Junk is a no-op — Camel permanent-deletes only from TYPE_TRASH). Outlook
     * Empty Junk permanently deletes. So: move Junk→Trash, refresh Trash so
     * the new UIDs are in the summary, then DELETED+sync on those UIDs
     * (selective permanent delete — never expunge the whole Trash). */
    private async void hard_delete_m365_junk (
        Account account,
        Folder junk,
        GenericArray<string> uids,
        Cancellable? cancellable
    ) throws Error {
        if (uids.length == 0)
            return;

        var store = yield open_store (account, cancellable, true);
        /* Prefer opening Trash by mailbox name. store.get_trash_folder() first
         * synchronizes every open folder and refreshes Trash — that races the
         * Junk purge and often surfaces ErrorItemNotFound toasts. */
        Camel.Folder? trash_camel = null;
        try {
            var folders = yield list_folders (account, cancellable, false);
            for (uint i = 0; i < folders.length; i++) {
                if (folders[i].kind != FolderKind.TRASH)
                    continue;
                trash_camel = yield open_camel_folder (account, folders[i], cancellable);
                break;
            }
        } catch (Error e) {
            debug ("Could not open Trash by name for Junk purge: %s", e.message);
        }
        if (trash_camel == null) {
            try {
                trash_camel = yield store.get_trash_folder (Priority.DEFAULT, cancellable);
            } catch (Error e) {
                warning ("M365 Trash folder unavailable for Junk purge: %s", e.message);
            }
        }
        if (trash_camel == null) {
            throw new IOError.NOT_FOUND (
                _("Could not locate Trash folder")
            );
        }

        var junk_camel = yield open_camel_folder (account, junk, cancellable);
#if HAVE_CAMEL_3_58
        GenericArray<weak string>? transferred = null;
#else
        GenericArray<string>? transferred = null;
#endif
        yield enter_camel (true);
        try {
            freeze_folders_for_transfer (junk_camel, trash_camel);
            try {
                try {
                    yield junk_camel.transfer_messages_to (
                        uids,
                        trash_camel,
                        true,
                        Priority.DEFAULT,
                        cancellable,
                        out transferred
                    );
                } catch (Error e) {
                    /* Partial Graph batches often end with ErrorItemNotFound for
                     * already-purged ids while the rest moved successfully. */
                    if (!is_missing_on_server (e))
                        throw e;
                    Utils.sync_log ("Junk→Trash transfer reported missing items — continuing purge");
                }
            } finally {
                thaw_folders_for_transfer (junk_camel, trash_camel);
            }
        } finally {
            leave_camel (true);
        }

        /* Without a Trash summary refresh, just-moved UIDs are invisible to
         * get_message_info — purge stayed empty, Letter returned after the
         * soft move, and server Trash grew while Letter Trash did not. */
        try {
            yield refresh_folder_info (trash_camel, true, cancellable, REFRESH_INFO_BRIEF);
        } catch (Error e) {
            Utils.sync_log ("Junk purge: Trash refresh after move: %s".printf (e.message));
        }

        var purge = new GenericArray<string> ();
        var seen = new HashTable<string, uint8> (str_hash, str_equal);
        if (transferred != null) {
            for (uint i = 0; i < transferred.length; i++) {
                var id = transferred[i];
                if (id == null || id.length == 0 || seen.contains (id))
                    continue;
                if (trash_camel.get_message_info (id) == null)
                    continue;
                seen.set (id, 1);
                purge.add (id);
            }
        }
        /* M365 often keeps the same Graph id across folders. */
        for (uint i = 0; i < uids.length; i++) {
            var id = uids[i];
            if (id == null || id.length == 0 || seen.contains (id))
                continue;
            if (trash_camel.get_message_info (id) == null)
                continue;
            seen.set (id, 1);
            purge.add (id);
        }

        if (purge.length == 0) {
            for (uint i = 0; i < uids.length; i++)
                drop_body (account, junk, uids[i]);
            apply_camel_counts (junk, junk_camel);
            Utils.sync_log (
                "purge Junk “%s” %u messages — moved to Trash but UIDs not in Trash summary yet".printf (
                    junk.name,
                    uids.length
                )
            );
            throw new IOError.FAILED (
                _("Messages moved to Trash.")
            );
        }

        trash_camel.freeze ();
        try {
            for (uint i = 0; i < purge.length; i++) {
                trash_camel.set_message_flags (
                    purge[i],
                    Camel.MessageFlags.DELETED,
                    Camel.MessageFlags.DELETED
                );
            }
        } finally {
            trash_camel.thaw ();
        }
        for (uint i = 0; i < uids.length; i++)
            drop_body (account, junk, uids[i]);
        try {
            /* synchronize on TYPE_TRASH → Graph permanent delete for these UIDs.
             * do_expunge=false: Trash.expunge would wipe the entire Trash. */
            yield push_deleted_and_expunge (
                trash_camel,
                trash_camel.get_full_display_name () ?? trash_camel.get_display_name () ?? "Trash",
                purge.length,
                true,
                false,
                cancellable
            );
        } catch (Error e) {
            if (!is_missing_on_server (e))
                throw e;
            Utils.sync_log ("purge Junk via Trash — already gone on server");
        }
        apply_camel_counts (junk, junk_camel);
        Utils.sync_log ("purge Junk “%s” %u messages (permanent via Trash)".printf (junk.name, purge.length));
    }

    public async void set_folder_seen (Account account, Folder folder, bool seen) throws Error {
        var camel_folder = yield open_camel_folder (account, folder, null);
        var raw = folder_list_uids (camel_folder);
        if (raw.length == 0)
            return;

        var uids = new GenericArray<string> ();
        camel_folder.freeze ();
        try {
            for (uint i = 0; i < raw.length; i++) {
                var flags = camel_folder.get_message_flags (raw[i]);
                var currently_seen = (flags & Camel.MessageFlags.SEEN) != 0;
                if (currently_seen == seen)
                    continue;

                camel_folder.set_message_flags (
                    raw[i],
                    Camel.MessageFlags.SEEN,
                    seen ? Camel.MessageFlags.SEEN : 0
                );
                uids.add (raw[i]);
            }
        } finally {
            camel_folder.thaw ();
        }
        apply_camel_counts (folder, camel_folder);
        Utils.sync_log ("mark folder “%s” %s: %u changed of %u".printf (
            folder.name,
            seen ? "read" : "unread",
            uids.length,
            raw.length
        ));
        if (uids.length == 0)
            return;
        enqueue_flag_flush (account, folder, uids);
    }

    public async void set_uids_seen (
        Account account,
        Folder folder,
        GenericArray<string> uids,
        bool seen
    ) throws Error {
        if (uids.length == 0)
            return;

        var camel_folder = yield open_camel_folder (account, folder, null);
        var changed = new GenericArray<string> ();
        camel_folder.freeze ();
        try {
            for (uint i = 0; i < uids.length; i++) {
                var flags = camel_folder.get_message_flags (uids[i]);
                var currently_seen = (flags & Camel.MessageFlags.SEEN) != 0;
                if (currently_seen == seen)
                    continue;

                camel_folder.set_message_flags (
                    uids[i],
                    Camel.MessageFlags.SEEN,
                    seen ? Camel.MessageFlags.SEEN : 0
                );
                changed.add (uids[i]);
            }
        } finally {
            camel_folder.thaw ();
        }
        apply_camel_counts (folder, camel_folder);
        if (changed.length == 0)
            return;
        enqueue_flag_flush (account, folder, changed);
    }

    public async void set_uids_flagged (
        Account account,
        Folder folder,
        GenericArray<string> uids,
        bool flagged
    ) throws Error {
        if (uids.length == 0 || folder.is_virtual_view)
            return;

        var camel_folder = yield open_camel_folder (account, folder, null);
        var changed = new GenericArray<string> ();
        camel_folder.freeze ();
        try {
            if (uses_outlook_flag_semantics (account)) {
                for (uint i = 0; i < uids.length; i++) {
                    var info = camel_folder.get_message_info (uids[i]);
                    if (info == null)
                        continue;
                    if (info_has_active_followup (info) == flagged)
                        continue;
                    if (flagged) {
                        /* Same tag Evolution uses when reading Graph follow-up flags. */
                        info.set_user_tag ("follow-up", "Follow-up");
                        info.set_user_tag ("completed-on", null);
                    } else {
                        info.set_user_tag ("follow-up", null);
                        info.set_user_tag ("completed-on", null);
                        info.set_user_tag ("due-by", null);
                        info.set_user_tag ("follow-up-start", null);
                    }
                    info.set_folder_flagged (true);
                    changed.add (uids[i]);
                }
            } else {
                for (uint i = 0; i < uids.length; i++) {
                    var flags = camel_folder.get_message_flags (uids[i]);
                    var currently = (flags & Camel.MessageFlags.FLAGGED) != 0;
                    if (currently == flagged)
                        continue;

                    camel_folder.set_message_flags (
                        uids[i],
                        Camel.MessageFlags.FLAGGED,
                        flagged ? Camel.MessageFlags.FLAGGED : 0
                    );
                    changed.add (uids[i]);
                }
            }
        } finally {
            camel_folder.thaw ();
        }
        if (changed.length == 0)
            return;
        enqueue_flag_flush (account, folder, changed);
    }

    public bool folder_has_pending_flags (Account account, Folder folder) {
        var key = flag_flush_key (account, folder);
        return this.flag_flush_latest.contains (key) || this.transfer_pending.contains (key);
    }

    private static string flag_flush_key (Account account, Folder folder) {
        return "%s\n%s".printf (account.source_uid ?? account.uid, folder.full_name);
    }

    private void enqueue_flag_flush (
        Account account,
        Folder folder,
        GenericArray<string> uids,
        bool expunge = false
    ) {
        var job = new FlagFlushJob () {
            account = account,
            folder = folder,
            uids = uids,
            expunge = expunge,
        };
        /* If a prior job for this folder asked to expunge, keep that. */
        var key = flag_flush_key (account, folder);
        var prior = this.flag_flush_latest.get (key);
        if (prior != null && prior.expunge)
            job.expunge = true;
        this.flag_flush_latest.set (key, job);
        this.flag_flush_queue.add (job);
        /* Local Camel flags are already set. SEEN/FLAGGED/DELETED wait for the
         * sync timer or F5 (flush_pending_local_changes). */
        Utils.sync_log ("flag flush deferred “%s” %u messages%s".printf (
            folder.name,
            uids.length,
            expunge ? " (expunge)" : ""
        ));
        schedule_mutation_registry_save ();
    }

    private async void pump_flag_flush () {
        if (this.flag_flush_running)
            return;

        this.flag_flush_running = true;
        if (this.transfer_flush_running)
            Utils.sync_log ("flag flush while transfer in flight (%u queue)".printf (
                this.flag_flush_queue.length
            ));
        try {
            while (this.flag_flush_queue.length > 0) {
                var job = this.flag_flush_queue[0];
                this.flag_flush_queue.remove_index (0);
                var key = flag_flush_key (job.account, job.folder);
                if (this.flag_flush_latest.get (key) != job)
                    continue;
                yield flush_folder_flags (job);
            }
        } finally {
            this.flag_flush_running = false;
            persist_mutation_registry_now ();
        }
    }

    private async void flush_folder_flags (FlagFlushJob job) {
        var key = flag_flush_key (job.account, job.folder);
        Camel.Folder camel_folder;
        try {
            camel_folder = yield open_camel_folder (job.account, job.folder, null);
        } catch (Error e) {
            warning ("Could not push folder flags: %s", e.message);
            if (this.flag_flush_latest.get (key) == job)
                this.flag_flush_latest.remove (key);
            schedule_mutation_registry_save ();
            return;
        }

        var t0 = Utils.sync_tick ();
        var logged_send_pause = false;
        var logged_user_pause = false;
        var done = 0u;
        while (done < job.uids.length) {
            if (this.flag_flush_latest.get (key) != job)
                return;

            /* Soft SEEN/flag pushes yield to Send like move flush. Expunge stays
             * exclusive (Empty Trash / hard-delete). */
            if (this.send_waiters > 0 && !job.expunge) {
                if (!logged_send_pause) {
                    Utils.sync_log ("flag flush paused “%s” for send (%u/%u)".printf (
                        job.folder.name,
                        done,
                        job.uids.length
                    ));
                    logged_send_pause = true;
                }
                Timeout.add (100, flush_folder_flags.callback);
                yield;
                continue;
            }
            logged_send_pause = false;

            /* Pause before starting sync when draft/open-body already holds or
             * is entering Camel. Mid-flight cancel uses flag_op_cancellable. */
            if (this.high_refresh_waiters > 0 && !this.flush_force && !job.expunge) {
                if (!logged_user_pause) {
                    Utils.sync_log ("flag flush paused “%s” for user (%u/%u)".printf (
                        job.folder.name,
                        done,
                        job.uids.length
                    ));
                    logged_user_pause = true;
                }
                Timeout.add (250, flush_folder_flags.callback);
                yield;
                continue;
            }
            logged_user_pause = false;

            /* Expunge jobs (Empty Trash / hard-delete) take HIGH so account
             * switch / open-body do not starve the purge for minutes. */
            var high = job.expunge;
            try {
                if (job.expunge) {
                    yield push_deleted_and_expunge (
                        camel_folder,
                        job.folder.name,
                        job.uids.length,
                        high,
                        true,
                        null
                    );
                    done = job.uids.length;
                } else {
                    yield enter_camel (false);
                    ulong parent_id = 0;
                    uint timeout_id = 0;
                    /* Generous wall clock for bulk mark-all; Send/draft cancel
                     * mid-flight via flag_op_cancellable. */
                    var timed = bound_cancellable (null, 300, out parent_id, out timeout_id);
                    this.flag_op_cancellable = timed;
                    try {
                        yield camel_folder.synchronize (false, Priority.LOW, timed);
                        done = job.uids.length;
                    } finally {
                        if (this.flag_op_cancellable == timed)
                            this.flag_op_cancellable = null;
                        unbind_cancellable (null, parent_id, timeout_id);
                        leave_camel (false);
                    }
                }
            } catch (Error e) {
                if (Utils.is_cancelled_error (e)) {
                    /* Dirty SEEN flags stay in Camel; keep the job and resume
                     * after Send / draft / open-body releases the lock. */
                    if (this.flag_flush_latest.get (key) == job)
                        this.flag_flush_queue.add (job);
                    Utils.sync_log ("flag flush interrupted “%s” — requeued (%u messages)".printf (
                        job.folder.name,
                        job.uids.length
                    ));
                    schedule_mutation_registry_save ();
                    return;
                }
                warning ("Could not push folder flags for “%s”: %s", job.folder.name, e.message);
                done = job.uids.length;
            }

            Utils.sync_log ("flag flush “%s” %u/%u %s%s".printf (
                job.folder.name,
                done,
                job.uids.length,
                Utils.sync_ms (t0),
                job.expunge ? " (expunge)" : ""
            ));

            Idle.add (flush_folder_flags.callback);
            yield;
        }

        if (this.flag_flush_latest.get (key) != job)
            return;
        apply_camel_counts (job.folder, camel_folder);
        this.flag_flush_latest.remove (key);
        schedule_mutation_registry_save ();
    }
}
