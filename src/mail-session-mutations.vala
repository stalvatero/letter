/* Mail.MailSession — queued moves and copies, local flush, persisted mutation registry. */

public partial class Mail.MailSession {
    public async string move_message (Account account, Folder from, string uid, Folder destination, Cancellable? cancellable = null) throws Error {
        var source_folder = yield open_camel_folder (account, from, cancellable);
        var dest_folder = yield open_camel_folder (account, destination, cancellable);
        yield capture_local_body (account, from, uid, source_folder);
        var uids = new GenericArray<string> ();
        uids.add (uid);
#if HAVE_CAMEL_3_58
        GenericArray<weak string>? transferred = null;
#else
        GenericArray<string>? transferred = null;
#endif
        yield enter_camel (true);
        try {
            freeze_folders_for_transfer (source_folder, dest_folder);
            try {
                var xfer_t0 = Utils.sync_tick ();
                yield source_folder.transfer_messages_to (uids, dest_folder, true, Priority.DEFAULT, cancellable, out transferred);
                Utils.sync_log ("move Graph transfer “%s” → “%s” 1 uid %s".printf (
                    from.name,
                    destination.name,
                    Utils.sync_ms (xfer_t0)
                ));
            } finally {
                thaw_folders_for_transfer (source_folder, dest_folder);
            }
        } finally {
            leave_camel (true);
        }
        var new_uid = uid;
        if (transferred != null && transferred.length > 0 && transferred[0] != null && transferred[0].length > 0)
            new_uid = transferred[0];
        rekey_body (account, from, uid, destination, new_uid);
        apply_camel_counts (from, source_folder);
        apply_camel_counts (destination, dest_folder);
        return new_uid;
    }

    public async string copy_message (Account account, Folder from, string uid, Folder destination, Cancellable? cancellable = null) throws Error {
        var source_folder = yield open_camel_folder (account, from, cancellable);
        var dest_folder = yield open_camel_folder (account, destination, cancellable);
        var uids = new GenericArray<string> ();
        uids.add (uid);
#if HAVE_CAMEL_3_58
        GenericArray<weak string>? transferred = null;
#else
        GenericArray<string>? transferred = null;
#endif
        yield enter_camel (true);
        try {
            freeze_folders_for_transfer (source_folder, dest_folder);
            try {
                var xfer_t0 = Utils.sync_tick ();
                yield source_folder.transfer_messages_to (uids, dest_folder, false, Priority.DEFAULT, cancellable, out transferred);
                Utils.sync_log ("copy Graph transfer “%s” → “%s” 1 uid %s".printf (
                    from.name,
                    destination.name,
                    Utils.sync_ms (xfer_t0)
                ));
            } finally {
                thaw_folders_for_transfer (source_folder, dest_folder);
            }
        } finally {
            leave_camel (true);
        }
        var new_uid = uid;
        if (transferred != null && transferred.length > 0 && transferred[0] != null && transferred[0].length > 0)
            new_uid = transferred[0];
        apply_camel_counts (from, source_folder);
        apply_camel_counts (destination, dest_folder);
        return new_uid;
    }

    public void enqueue_move_messages (
        Account account,
        Folder from,
        Folder destination,
        GenericArray<string> uids,
        GenericArray<Message>? messages
    ) {
        if (uids.length == 0)
            return;

        /* Merge into the in-flight job or a queued same-route job so 30
         * archives stay one Graph workload, not N serial jobs. */
        if (this.transfer_flush_current != null
            && transfer_jobs_mergeable (this.transfer_flush_current, account, from, destination, true)) {
            merge_transfer_uids (this.transfer_flush_current, uids, messages);
            Utils.sync_log ("move flush merged “%s” → “%s” now %u messages".printf (
                from.name,
                destination.name,
                this.transfer_flush_current.uids.length
            ));
            schedule_mutation_registry_save ();
            return;
        }
        for (uint i = 0; i < this.transfer_flush_queue.length; i++) {
            var existing = this.transfer_flush_queue[i];
            if (!transfer_jobs_mergeable (existing, account, from, destination, true))
                continue;
            merge_transfer_uids (existing, uids, messages);
            Utils.sync_log ("move flush merged “%s” → “%s” now %u messages".printf (
                from.name,
                destination.name,
                existing.uids.length
            ));
            schedule_mutation_registry_save ();
            return;
        }

        var job = new TransferFlushJob () {
            account = account,
            from = from,
            destination = destination,
            uids = uids,
            messages = messages,
            delete_original = true,
            chunk_size = TRANSFER_CHUNK_START,
        };
        bump_transfer_pending (account, from, 1);
        if (from.full_name != destination.full_name)
            bump_transfer_pending (account, destination, 1);
        this.transfer_flush_queue.add (job);
        Utils.sync_log ("move flush deferred “%s” → “%s” %u messages".printf (
            from.name,
            destination.name,
            uids.length
        ));
        schedule_mutation_registry_save ();
    }

    /* Drop UIDs from a queued (not yet flushing) move — used by Undo. */
    public void cancel_queued_moves (
        Account account,
        Folder from,
        Folder destination,
        GenericArray<string> uids,
        bool delete_original = true
    ) {
        if (uids.length == 0)
            return;

        var drop = new HashTable<string, uint8> (str_hash, str_equal);
        for (uint i = 0; i < uids.length; i++)
            drop.set (uids[i], 1);

        for (uint i = 0; i < this.transfer_flush_queue.length; i++) {
            var job = this.transfer_flush_queue[i];
            if (!transfer_jobs_mergeable (job, account, from, destination, delete_original))
                continue;

            var kept_uids = new GenericArray<string> ();
            GenericArray<Message>? kept_messages = null;
            if (job.messages != null)
                kept_messages = new GenericArray<Message> ();
            for (uint u = 0; u < job.uids.length; u++) {
                if (drop.contains (job.uids[u]))
                    continue;
                kept_uids.add (job.uids[u]);
                if (kept_messages != null && job.messages != null && u < job.messages.length)
                    kept_messages.add (job.messages[u]);
            }
            if (kept_uids.length == job.uids.length)
                return;

            if (kept_uids.length == 0) {
                this.transfer_flush_queue.remove_index (i);
                bump_transfer_pending (account, from, -1);
                if (from.full_name != destination.full_name)
                    bump_transfer_pending (account, destination, -1);
                Utils.sync_log ("move flush cancelled “%s” → “%s”".printf (from.name, destination.name));
            } else {
                job.uids = kept_uids;
                job.messages = kept_messages;
                Utils.sync_log ("move flush undo trimmed “%s” → “%s” now %u".printf (
                    from.name,
                    destination.name,
                    kept_uids.length
                ));
            }
            schedule_mutation_registry_save ();
            return;
        }
    }

    /* Copy without removing from source (Gmail Important label). Deferred like moves. */
    public void enqueue_copy_messages (
        Account account,
        Folder from,
        Folder destination,
        GenericArray<string> uids,
        GenericArray<Message>? messages
    ) {
        if (uids.length == 0)
            return;

        if (this.transfer_flush_current != null
            && transfer_jobs_mergeable (this.transfer_flush_current, account, from, destination, false)) {
            merge_transfer_uids (this.transfer_flush_current, uids, messages);
            Utils.sync_log ("copy flush merged “%s” → “%s” now %u messages".printf (
                from.name,
                destination.name,
                this.transfer_flush_current.uids.length
            ));
            schedule_mutation_registry_save ();
            return;
        }
        for (uint i = 0; i < this.transfer_flush_queue.length; i++) {
            var existing = this.transfer_flush_queue[i];
            if (!transfer_jobs_mergeable (existing, account, from, destination, false))
                continue;
            merge_transfer_uids (existing, uids, messages);
            Utils.sync_log ("copy flush merged “%s” → “%s” now %u messages".printf (
                from.name,
                destination.name,
                existing.uids.length
            ));
            schedule_mutation_registry_save ();
            return;
        }

        var job = new TransferFlushJob () {
            account = account,
            from = from,
            destination = destination,
            uids = uids,
            messages = messages,
            delete_original = false,
            chunk_size = TRANSFER_CHUNK_START,
        };
        bump_transfer_pending (account, from, 1);
        if (from.full_name != destination.full_name)
            bump_transfer_pending (account, destination, 1);
        this.transfer_flush_queue.add (job);
        Utils.sync_log ("copy flush deferred “%s” → “%s” %u messages".printf (
            from.name,
            destination.name,
            uids.length
        ));
        schedule_mutation_registry_save ();
    }

    private static bool transfer_jobs_mergeable (
        TransferFlushJob existing,
        Account account,
        Folder from,
        Folder destination,
        bool delete_original
    ) {
        if (existing.delete_original != delete_original)
            return false;
        if ((existing.account.source_uid ?? existing.account.uid)
            != (account.source_uid ?? account.uid))
            return false;
        if (existing.from.full_name != from.full_name)
            return false;
        if (existing.destination.full_name != destination.full_name)
            return false;
        return true;
    }

    private static void merge_transfer_uids (
        TransferFlushJob job,
        GenericArray<string> uids,
        GenericArray<Message>? messages
    ) {
        /* New UIDs on a parked route should be eligible on the next wave. */
        job.parked_until = 0;
        var seen = new HashTable<string, uint8> (str_hash, str_equal);
        for (uint i = 0; i < job.uids.length; i++)
            seen.set (job.uids[i], 1);
        for (uint i = 0; i < uids.length; i++) {
            if (seen.contains (uids[i]))
                continue;
            seen.set (uids[i], 1);
            job.uids.add (uids[i]);
            if (messages != null && i < messages.length) {
                if (job.messages == null)
                    job.messages = new GenericArray<Message> ();
                job.messages.add (messages[i]);
            }
        }
    }

    public uint pending_transfer_count {
        get {
            uint n = 0;
            for (uint i = 0; i < this.transfer_flush_queue.length; i++)
                n += this.transfer_flush_queue[i].uids.length;
            if (this.transfer_flush_current != null
                && this.transfer_flush_done < this.transfer_flush_current.uids.length)
                n += this.transfer_flush_current.uids.length - this.transfer_flush_done;
            return n;
        }
    }

    public uint pending_transfer_jobs {
        get {
            return this.transfer_flush_queue.length
                + (this.transfer_flush_current != null ? 1u : 0u);
        }
    }

    /* Push deferred flag/move/copy jobs (sync-interval / F5 / quit / startup).
     * Flag and transfer pumps run independently so a parked Archive move does
     * not stall SEEN / Trash. */
    public void flush_pending_local_changes () {
        clear_expired_transfer_parks ();
        if (this.flag_flush_queue.length > 0)
            Utils.sync_log ("flushing deferred flags (%u queue)".printf (this.flag_flush_queue.length));
        if (this.transfer_flush_queue.length > 0
            || this.transfer_flush_current != null)
            Utils.sync_log ("flushing deferred transfers (%u queue)".printf (
                this.transfer_flush_queue.length
                + (this.transfer_flush_current != null ? 1u : 0u)
            ));
        pump_flag_flush.begin ();
        pump_transfer_flush.begin ();
    }

    public bool has_queued_mutations () {
        return this.transfer_flush_queue.length > 0
            || this.transfer_flush_current != null
            || this.flag_flush_queue.length > 0
            || this.flag_flush_latest.size () > 0;
    }

    /* True when flags or non-parked transfers still need Camel before Inbox
     * refresh. Parked heavy Archive jobs must not defer mail-check. */
    public bool has_blocking_local_flushes () {
        if (this.flag_flush_running
            || this.flag_flush_queue.length > 0
            || this.flag_flush_latest.size () > 0)
            return true;
        if (this.transfer_flush_running)
            return true;
        for (uint i = 0; i < this.transfer_flush_queue.length; i++) {
            if (!transfer_job_is_parked (this.transfer_flush_queue[i]))
                return true;
        }
        return false;
    }

    private void clear_expired_transfer_parks () {
        for (uint i = 0; i < this.transfer_flush_queue.length; i++) {
            var job = this.transfer_flush_queue[i];
            if (job.parked_until > 0 && job.parked_until <= Utils.sync_tick ()) {
                Utils.sync_log ("move flush park expired “%s” → “%s” (%u uids)".printf (
                    job.from.name,
                    job.destination.name,
                    job.uids.length
                ));
                job.parked_until = 0;
            }
        }
    }

    /* Clear leftover parks so the next flush wave can drain moves. */
    public void unpark_heavy_transfers () {
        for (uint i = 0; i < this.transfer_flush_queue.length; i++) {
            var job = this.transfer_flush_queue[i];
            if (job.parked_until <= 0)
                continue;
            job.parked_until = 0;
            Utils.sync_log ("move flush unpark “%s” → “%s” (%u uids)".printf (
                job.from.name,
                job.destination.name,
                job.uids.length
            ));
        }
    }

    /* Drain the soft-mutation registry, waiting up to @seconds. Returns true
     * when the queues are empty. On timeout the on-disk registry is kept. */
    public async bool flush_pending_local_changes_with_timeout (uint seconds) {
        if (!has_queued_mutations ()) {
            clear_mutation_registry_file ();
            return true;
        }

        this.flush_force = true;
        unpark_heavy_transfers ();
        flush_pending_local_changes ();
        var deadline = Utils.sync_tick () + (int64) seconds * TimeSpan.SECOND;
        while (has_queued_mutations () || this.flag_flush_running || this.transfer_flush_running) {
            if (Utils.sync_tick () >= deadline) {
                Utils.sync_log ("mutation registry flush timed out after %us — keeping disk file".printf (seconds));
                persist_mutation_registry_now ();
                return false;
            }
            Timeout.add (100, flush_pending_local_changes_with_timeout.callback);
            yield;
        }
        clear_mutation_registry_file ();
        Utils.sync_log ("mutation registry flush ok");
        return true;
    }

    public static string mutation_registry_dir () {
        return Path.build_filename (Environment.get_user_data_dir (), "letter", "mutation-registry");
    }

    public static string mutation_registry_file () {
        return Path.build_filename (mutation_registry_dir (), "pending");
    }

    public void schedule_mutation_registry_save () {
        /* Restart the debounce so the last in-flight snapshot wins — otherwise
         * a mid-flush save (e.g. 5/7 left) can stick on disk after the job
         * finishes and nothing schedules a clear. */
        if (this.mutation_registry_save_source != 0)
            Source.remove (this.mutation_registry_save_source);
        this.mutation_registry_save_source = Timeout.add (400, () => {
            this.mutation_registry_save_source = 0;
            persist_mutation_registry_now ();
            return Source.REMOVE;
        });
    }

    public void persist_mutation_registry_now () {
        if (this.mutation_registry_save_source != 0) {
            Source.remove (this.mutation_registry_save_source);
            this.mutation_registry_save_source = 0;
        }
        if (!has_queued_mutations ()) {
            clear_mutation_registry_file ();
            return;
        }

        try {
            File.new_for_path (mutation_registry_dir ()).make_directory_with_parents ();
        } catch (Error e) {
            if (!(e is IOError.EXISTS)) {
                warning ("Could not create mutation registry dir: %s", e.message);
                return;
            }
        }

        var key = new KeyFile ();
        key.set_integer ("meta", "version", 1);
        uint transfer_n = 0;
        if (this.transfer_flush_current != null
            && this.transfer_flush_done < this.transfer_flush_current.uids.length) {
            write_transfer_job_to_keyfile (key, "transfer-%u".printf (transfer_n),
                this.transfer_flush_current, this.transfer_flush_done);
            transfer_n++;
        }
        for (uint i = 0; i < this.transfer_flush_queue.length; i++) {
            var job = this.transfer_flush_queue[i];
            if (job.uids.length == 0)
                continue;
            write_transfer_job_to_keyfile (key, "transfer-%u".printf (transfer_n),
                job, 0);
            transfer_n++;
        }
        key.set_integer ("meta", "transfers", (int) transfer_n);

        uint flag_n = 0;
        var seen_flag = new HashTable<string, uint8> (str_hash, str_equal);
        for (uint i = 0; i < this.flag_flush_queue.length; i++) {
            var job = this.flag_flush_queue[i];
            var fk = flag_flush_key (job.account, job.folder);
            if (this.flag_flush_latest.get (fk) != job)
                continue;
            if (seen_flag.contains (fk))
                continue;
            seen_flag.set (fk, 1);
            write_flag_job_to_keyfile (key, "flag-%u".printf (flag_n), job);
            flag_n++;
        }
        key.set_integer ("meta", "flags", (int) flag_n);

        if (transfer_n == 0 && flag_n == 0) {
            clear_mutation_registry_file ();
            return;
        }

        try {
            key.save_to_file (mutation_registry_file ());
            Utils.sync_log ("mutation registry saved (%u transfers, %u flags)".printf (transfer_n, flag_n));
        } catch (Error e) {
            warning ("Could not write mutation registry: %s", e.message);
        }
    }

    private static void write_transfer_job_to_keyfile (
        KeyFile key,
        string group,
        TransferFlushJob job,
        uint from_index
    ) {
        var account_id = job.account.source_uid ?? job.account.uid;
        key.set_string (group, "account", account_id);
        key.set_string (group, "from", job.from.full_name);
        key.set_string (group, "from_name", job.from.name);
        key.set_string (group, "destination", job.destination.full_name);
        key.set_string (group, "destination_name", job.destination.name);
        key.set_boolean (group, "delete_original", job.delete_original);
        key.set_integer (group, "chunk_size", (int) (job.chunk_size > 0 ? job.chunk_size : TRANSFER_CHUNK_START));
        var uids = new string[0];
        for (uint i = from_index; i < job.uids.length; i++)
            uids += job.uids[i];
        key.set_string_list (group, "uids", uids);
    }

    private static void write_flag_job_to_keyfile (KeyFile key, string group, FlagFlushJob job) {
        var account_id = job.account.source_uid ?? job.account.uid;
        key.set_string (group, "account", account_id);
        key.set_string (group, "folder", job.folder.full_name);
        key.set_string (group, "folder_name", job.folder.name);
        key.set_boolean (group, "expunge", job.expunge);
        var uids = new string[job.uids.length];
        for (uint i = 0; i < job.uids.length; i++)
            uids[i] = job.uids[i];
        key.set_string_list (group, "uids", uids);
    }

    private void clear_mutation_registry_file () {
        var path = mutation_registry_file ();
        if (!FileUtils.test (path, FileTest.IS_REGULAR))
            return;
        if (FileUtils.remove (path) == 0)
            Utils.sync_log ("mutation registry cleared");
        else
            debug ("Could not remove mutation registry at %s", path);
    }

    /* Load soft moves/flags from disk into the in-memory queues. */
    public uint load_mutation_registry () {
        if (this.mutation_registry_loaded)
            return 0;
        this.mutation_registry_loaded = true;
        var path = mutation_registry_file ();
        if (!FileUtils.test (path, FileTest.IS_REGULAR))
            return 0;

        KeyFile key;
        try {
            key = new KeyFile ();
            key.load_from_file (path, KeyFileFlags.NONE);
        } catch (Error e) {
            warning ("Could not read mutation registry: %s", e.message);
            return 0;
        }

        uint loaded = 0;
        try {
            var transfer_n = key.has_group ("meta") ? key.get_integer ("meta", "transfers") : 0;
            for (int i = 0; i < transfer_n; i++) {
                var group = "transfer-%d".printf (i);
                if (!key.has_group (group))
                    continue;
                var job = read_transfer_job_from_keyfile (key, group);
                if (job == null || job.uids.length == 0)
                    continue;
                this.transfer_flush_queue.add (job);
                bump_transfer_pending (job.account, job.from, 1);
                if (job.from.full_name != job.destination.full_name)
                    bump_transfer_pending (job.account, job.destination, 1);
                loaded++;
            }
            var flag_n = key.has_group ("meta") ? key.get_integer ("meta", "flags") : 0;
            for (int i = 0; i < flag_n; i++) {
                var group = "flag-%d".printf (i);
                if (!key.has_group (group))
                    continue;
                var job = read_flag_job_from_keyfile (key, group);
                if (job == null || job.uids.length == 0)
                    continue;
                var fk = flag_flush_key (job.account, job.folder);
                this.flag_flush_latest.set (fk, job);
                this.flag_flush_queue.add (job);
                loaded++;
            }
        } catch (Error e) {
            warning ("Could not parse mutation registry: %s", e.message);
        }

        if (loaded > 0)
            Utils.sync_log ("mutation registry loaded (%u jobs)".printf (loaded));
        return loaded;
    }

    private TransferFlushJob? read_transfer_job_from_keyfile (KeyFile key, string group) throws Error {
        var account = account_from_source_uid (key.get_string (group, "account"));
        if (account == null)
            return null;
        var from = folder_stub (key.get_string (group, "from"),
            key.has_key (group, "from_name") ? key.get_string (group, "from_name") : null);
        var destination = folder_stub (key.get_string (group, "destination"),
            key.has_key (group, "destination_name") ? key.get_string (group, "destination_name") : null);
        var uids = new GenericArray<string> ();
        foreach (var uid in key.get_string_list (group, "uids")) {
            if (uid != null && uid.length > 0)
                uids.add (uid);
        }
        return new TransferFlushJob () {
            account = account,
            from = from,
            destination = destination,
            uids = uids,
            messages = null,
            delete_original = key.get_boolean (group, "delete_original"),
            chunk_size = (uint) int.max (1, key.get_integer (group, "chunk_size")),
        };
    }

    private FlagFlushJob? read_flag_job_from_keyfile (KeyFile key, string group) throws Error {
        var account = account_from_source_uid (key.get_string (group, "account"));
        if (account == null)
            return null;
        var folder = folder_stub (key.get_string (group, "folder"),
            key.has_key (group, "folder_name") ? key.get_string (group, "folder_name") : null);
        var uids = new GenericArray<string> ();
        foreach (var uid in key.get_string_list (group, "uids")) {
            if (uid != null && uid.length > 0)
                uids.add (uid);
        }
        return new FlagFlushJob () {
            account = account,
            folder = folder,
            uids = uids,
            expunge = key.get_boolean (group, "expunge"),
        };
    }

    private Account? account_from_source_uid (string uid) {
        if (uid.length == 0)
            return null;
        var source = this.registry.ref_source (uid);
        if (source == null || !source.has_extension (E.SOURCE_EXTENSION_MAIL_ACCOUNT))
            return null;
        var mail_account = (E.SourceMailAccount) source.get_extension (E.SOURCE_EXTENSION_MAIL_ACCOUNT);
        var backend_name = mail_account.dup_backend_name ();
        return new Account () {
            uid = uid,
            source_uid = uid,
            display_name = source.display_name ?? uid,
            has_mail = true,
            enabled = source.enabled,
            backend_name = backend_name,
            kind = AccountKind.from_provider (null, backend_name),
        };
    }

    private static Folder folder_stub (string full_name, string? name) {
        var folder = new Folder () {
            full_name = full_name,
            name = (name != null && name.length > 0) ? name : full_name,
        };
        apply_folder_display_name (folder);
        return folder;
    }

    /* Walk queued soft-moves so the UI can re-hide source UIDs after restart. */
    public void foreach_queued_move_hide (QueuedMoveHideFunc func) {
        if (this.transfer_flush_current != null) {
            var job = this.transfer_flush_current;
            for (uint i = this.transfer_flush_done; i < job.uids.length; i++)
                func (job.account, job.from, job.uids[i]);
        }
        for (uint j = 0; j < this.transfer_flush_queue.length; j++) {
            var job = this.transfer_flush_queue[j];
            for (uint i = 0; i < job.uids.length; i++)
                func (job.account, job.from, job.uids[i]);
        }
    }

    /* True while a flush worker is actually running — for status UI.
     * Queued-but-idle jobs (waiting for the sync timer) must not light the bar. */
    public bool has_active_local_flushes () {
        return this.flag_flush_running
            || this.transfer_flush_running
            || this.transfer_flush_current != null;
    }

    public bool has_pending_local_flushes () {
        return has_active_local_flushes ()
            || this.transfer_pending.size () > 0
            || this.flag_flush_latest.size () > 0;
    }

    /* Wait until blocking moves/flags reach the server before Inbox refresh,
     * otherwise Camel still lists archived mail and Letter notifies them as new.
     * Parked heavy Archive jobs do not block — they retry on the next wave. */
    public async void flush_pending_local_changes_async () {
        this.flush_force = true;
        flush_pending_local_changes ();
        var waited = 0;
        while (has_blocking_local_flushes ()) {
            if (waited == 0)
                Utils.sync_log ("waiting for local flush before mail check");
            waited++;
            if (waited > 1200) {
                /* Keep flush_force so moves stay high-priority; caller defers
                 * Inbox refresh while blocking work remains. */
                Utils.sync_log ("local flush wait timed out — keeping flush priority (%u transfers)".printf (
                    this.transfer_flush_queue.length
                ));
                break;
            }
            Timeout.add (50, flush_pending_local_changes_async.callback);
            yield;
        }
        if (waited > 0 && !has_blocking_local_flushes ()) {
            Utils.sync_log ("local flush settled after %d ms".printf (waited * 50));
            this.flush_force = false;
        } else if (!has_blocking_local_flushes ()) {
            this.flush_force = false;
        }
    }

    /* Camel has no R4.1 scoped registry — full flush is the safe subset. */
    public async void flush_pending_local_changes_for_folder (
        Account account,
        Folder folder
    ) {
        yield flush_pending_local_changes_async ();
    }

    /* Push DELETED flags then optionally Camel.Folder.expunge.
     * synchronize(expunge=true) alone is a no-op on Microsoft 365 Graph.
     * On Graph, Folder.expunge hard-deletes *every* UID in Trash — so selective
     * deletes must synchronize only. Empty Trash still needs expunge.
     * ErrorItemNotFound means Graph already dropped the item — treat as success. */
    private async void push_deleted_and_expunge (
        Camel.Folder camel_folder,
        string folder_name,
        uint count,
        bool high,
        bool do_expunge,
        Cancellable? cancellable
    ) throws Error {
        yield enter_camel (high);
        try {
            var priority = high ? Priority.DEFAULT : Priority.LOW;
            try {
                yield camel_folder.synchronize (false, priority, cancellable);
                if (do_expunge)
                    yield camel_folder.expunge (priority, cancellable);
            } catch (Error e) {
                if (is_missing_on_server (e)) {
                    Utils.sync_log ("purge “%s” %u messages — already gone on server".printf (
                        folder_name,
                        count
                    ));
                    return;
                }
                throw e;
            }
            Utils.sync_log ("purge “%s” %u messages (%s)".printf (
                folder_name,
                count,
                do_expunge ? "sync+expunge" : "sync"
            ));
        } finally {
            leave_camel (high);
        }
    }
}
