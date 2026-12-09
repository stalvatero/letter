/* Mail.MailSession — message bodies: local MIME, loading, seen state, prefetch, body cache. */

public partial class Mail.MailSession {
    public MessageContent? peek_body (Account account, Folder folder, string uid) {
        var key = body_key (account, folder, uid);
        var content = this.body_cache.get (key);
        if (content != null)
            touch_body_cache_key (key);
        return content;
    }

    private static bool placeholder_uid (string uid) {
        return uid.has_prefix ("local-sent-") || uid.has_prefix ("local-draft-");
    }

    /* A just-sent message has no Graph id yet. Keep the MIME we already built
     * so opening it does not ask the server for local-sent-*. */
    private void save_local_mime (Account account, string uid, Camel.MimeMessage mime) {
        if (!placeholder_uid (uid))
            return;
        var path = local_mime_path (account, uid);
        try {
            DirUtils.create_with_parents (Path.get_dirname (path), 0700);
            var file = File.new_for_path (path);
            var io = file.replace_readwrite (null, false, FileCreateFlags.PRIVATE, null);
            mime.write_to_stream_sync (new Camel.Stream (io), null);
            io.close (null);
        } catch (Error e) {
            warning ("Could not keep local message copy: %s", e.message);
        }
    }

    private Camel.MimeMessage? load_saved_local_mime (Account account, string uid) {
        if (!placeholder_uid (uid))
            return null;
        var path = local_mime_path (account, uid);
        if (!FileUtils.test (path, FileTest.IS_REGULAR))
            return null;
        try {
            var file = File.new_for_path (path);
            var io = file.open_readwrite (null);
            var mime = new Camel.MimeMessage ();
            if (!mime.construct_from_stream_sync (new Camel.Stream (io), null)) {
                io.close (null);
                return null;
            }
            io.close (null);
            Utils.sync_log ("open body uid=%s from saved local copy".printf (uid));
            return mime;
        } catch (Error e) {
            warning ("Could not read local message copy: %s", e.message);
            return null;
        }
    }

    private static string local_mime_path (Account account, string uid) {
        var safe = uid.replace ("/", "_");
        return Path.build_filename (
            mail_data_root (),
            "local-mime",
            account.source_uid ?? account.uid,
            safe
        );
    }

    /* Archive/move stays local until the next flush. The MIME is still in the
     * folder it left. A fake sent id is the file written at send time. */
    private async Camel.MimeMessage? mime_kept_locally (
        Account account,
        string skip_full_name,
        string uid
    ) {
        var account_key = account.source_uid ?? account.uid;
        Camel.MimeMessage? found = null;
        this.folder_watches.foreach ((key, watch) => {
            if (found != null || watch.camel_folder == null)
                return;
            if (watch.account_key != account_key || watch.folder_name == skip_full_name)
                return;
            var mime = message_from_local_cache (watch.camel_folder, uid);
            if (mime == null)
                return;
            Utils.sync_log ("open body uid=%s kept in “%s”".printf (uid, watch.folder_name));
            found = mime;
        });
        if (found != null)
            return found;

        found = load_saved_local_mime (account, uid);
        if (found != null)
            return found;

        var sources = new GenericArray<Folder> ();
        if (this.transfer_flush_current != null)
            add_move_source (sources, this.transfer_flush_current, account_key, skip_full_name, uid);
        for (uint i = 0; i < this.transfer_flush_queue.length; i++)
            add_move_source (sources, this.transfer_flush_queue[i], account_key, skip_full_name, uid);
        for (uint i = 0; i < sources.length; i++) {
            try {
                var camel_folder = yield open_camel_folder (account, sources[i], null);
                found = message_from_local_cache (camel_folder, uid);
                if (found == null)
                    continue;
                Utils.sync_log ("open body uid=%s kept in “%s”".printf (uid, sources[i].name));
                return found;
            } catch (Error e) {
            }
        }
        return null;
    }

    private static void add_move_source (
        GenericArray<Folder> sources,
        TransferFlushJob job,
        string account_key,
        string skip_full_name,
        string uid
    ) {
        if ((job.account.source_uid ?? job.account.uid) != account_key)
            return;
        if (job.from.full_name == skip_full_name)
            return;
        var has = false;
        for (uint i = 0; i < job.uids.length; i++) {
            if (job.uids[i] == uid) {
                has = true;
                break;
            }
        }
        if (!has)
            return;
        for (uint i = 0; i < sources.length; i++) {
            if (sources[i].full_name == job.from.full_name)
                return;
        }
        sources.add (job.from);
    }

    /* Disk Camel cache only — no Graph, no enter_camel. Safe during an align
     * slice so open-body does not wait when the message is already on disk.
     * A body still sitting in the folder it was moved from counts as disk. */
    public async MessageContent? try_load_body_from_disk (
        Account account,
        Folder folder,
        string uid,
        Cancellable? cancellable = null
    ) throws Error {
        var key = body_key (account, folder, uid);
        var cached = this.body_cache.get (key);
        if (cached != null && cached.is_unready_shell () && !cached.shell_confirmed) {
            forget_body_cache_key (key);
            cached = null;
        }
        if (cached != null) {
            touch_body_cache_key (key);
            this.pinned_body_key = key;
            return cached;
        }

        var camel_folder = yield open_camel_folder (account, folder, cancellable);
        if (cancellable != null && cancellable.is_cancelled ())
            return null;
        var mime = message_from_local_cache (camel_folder, uid);
        if (mime == null)
            mime = yield mime_kept_locally (account, folder.full_name, uid);
        if (mime == null)
            return null;
        if (MessageContent.mime_body_incomplete (mime)
            && !placeholder_uid (uid)
            && NetworkMonitor.get_default ().network_available) {
            /* The open path downloads this once. Do not pin the cut-off copy.
             * Offline, keep the partial file: a failed fetch would replace it. */
            Utils.sync_log (
                "open body “%s” uid=%s incomplete on disk — will download again".printf (
                    folder.name,
                    uid
                )
            );
            return null;
        }
        /* A new Inbox row can appear while the tip is still writing the MIME.
         * That empty object parses as “Unknown sender” and then stays on screen. */
        if (MessageContent.mime_unready_shell (mime) && !placeholder_uid (uid)) {
            Utils.sync_log (
                "open body “%s” uid=%s not on disk yet — waiting".printf (folder.name, uid)
            );
            return null;
        }

        var fetched = MessageContent.from_mime (uid, mime);
        if (fetched.is_unready_shell ()) {
            Utils.sync_log (
                "open body “%s” uid=%s not on disk yet — waiting".printf (folder.name, uid)
            );
            return null;
        }
        Utils.sync_log ("open body “%s” uid=%s from disk (no wait)".printf (folder.name, uid));
        this.pinned_body_key = key;
        remember_body_cache (key, fetched);
        index_cached_body (account, folder, uid, fetched.plain_text);
        return fetched;
    }

    public void pin_open_body (Account account, Folder folder, string uid) {
        this.pinned_body_key = body_key (account, folder, uid);
    }

    public void clear_open_body_pin () {
        this.pinned_body_key = null;
    }

    public void rekey_body (Account account, Folder from, string old_uid, Folder dest, string new_uid) {
        var dest_key = body_key (account, dest, new_uid);
        var from_key = body_key (account, from, old_uid);
        var dest_old_key = body_key (account, dest, old_uid);
        var content = this.body_cache.get (from_key)
            ?? this.body_cache.get (dest_old_key)
            ?? this.body_cache.get (dest_key);
        if (content == null)
            return;

        if (from_key != dest_key) {
            this.body_cache.remove (from_key);
            this.body_cache_touched.remove (from_key);
        }
        if (old_uid != new_uid) {
            this.body_cache.remove (dest_old_key);
            this.body_cache_touched.remove (dest_old_key);
        }

        content.uid = new_uid;
        remember_body_cache (dest_key, content);
        if (this.pinned_body_key == from_key || this.pinned_body_key == dest_old_key)
            this.pinned_body_key = dest_key;
    }

    public async MessageContent load_message (Account account, Folder folder, string uid, Cancellable? cancellable = null) throws Error {
        var key = body_key (account, folder, uid);
        var cached = this.body_cache.get (key);
        if (cached != null && cached.is_unready_shell () && !cached.shell_confirmed) {
            forget_body_cache_key (key);
            cached = null;
        }
        if (cached != null && (!cached.body_incomplete || this.body_reload_tried.contains (key))) {
            touch_body_cache_key (key);
            this.pinned_body_key = key;
            return cached;
        }
        if (cached != null)
            this.body_cache.remove (key);

        var camel_folder = yield open_camel_folder (account, folder, null);
        var mime = message_from_local_cache (camel_folder, uid);
        var from_this_folder = mime != null;
        if (mime == null)
            mime = yield mime_kept_locally (account, folder.full_name, uid);
        Camel.MimeMessage? stale = null;
        var downloaded_fresh = false;
        if (from_this_folder && mime != null && MessageContent.mime_body_incomplete (mime)
            && !placeholder_uid (uid)
            && NetworkMonitor.get_default ().network_available
            && !this.body_reload_tried.contains (key)) {
            this.body_reload_tried.set (key, 1);
            if (discard_m365_cached_body (camel_folder, uid)) {
                Utils.sync_log (
                    "open body “%s” uid=%s incomplete on disk — downloading again".printf (
                        folder.name,
                        uid
                    )
                );
                stale = mime;
                mime = null;
            } else {
                Utils.sync_log (
                    "open body “%s” uid=%s incomplete on disk — cache could not be dropped".printf (
                        folder.name,
                        uid
                    )
                );
            }
        } else if (from_this_folder && mime != null && MessageContent.mime_unready_shell (mime)
            && !placeholder_uid (uid)) {
            /* The tip publishes the row before the MIME is written. Do not
             * drop the file while that refresh still holds it. */
            if (this.graph_refresh_holders > 0) {
                Utils.sync_log (
                    "open body “%s” uid=%s shell on disk — folder still aligning".printf (
                        folder.name,
                        uid
                    )
                );
                throw new IOError.NOT_FOUND (
                    _("This message is still syncing with the server. Try again in a moment.")
                );
            }
            if (!this.body_reload_tried.contains (key)
                && NetworkMonitor.get_default ().network_available) {
                this.body_reload_tried.set (key, 1);
                if (discard_m365_cached_body (camel_folder, uid)) {
                    Utils.sync_log (
                        "open body “%s” uid=%s shell on disk — downloading again".printf (
                            folder.name,
                            uid
                        )
                    );
                    mime = null;
                } else {
                    Utils.sync_log (
                        "open body “%s” uid=%s shell on disk — cache could not be dropped".printf (
                            folder.name,
                            uid
                        )
                    );
                }
            }
        } else if (mime != null) {
            Utils.sync_log ("open body “%s” uid=%s from disk".printf (folder.name, uid));
        }
        if (mime == null && !placeholder_uid (uid)) {
            Utils.sync_log ("open body “%s” uid=%s from server".printf (folder.name, uid));
            try {
                mime = yield fetch_camel_message (camel_folder, uid, Priority.DEFAULT, cancellable);
                downloaded_fresh = mime != null;
            } catch (Error e) {
                Utils.sync_log (
                    "open body “%s” uid=%s download failed: %s".printf (
                        folder.name,
                        uid,
                        e.message
                    )
                );
                mime = stale ?? message_from_local_cache (camel_folder, uid);
                if (mime == null)
                    mime = yield mime_kept_locally (account, folder.full_name, uid);
                if (mime == null) {
                    if (is_missing_on_server (e)) {
                        throw new IOError.NOT_FOUND (
                            _("This message is still syncing with the server. Try again in a moment.")
                        );
                    }
                    throw e;
                }
            }
        }
        if (mime == null) {
            throw new IOError.NOT_FOUND (
                placeholder_uid (uid)
                    ? _("This message is still syncing with the server. Try again in a moment.")
                    : _("Message could not be opened.")
            );
        }

        var fetched = MessageContent.from_mime (uid, mime);
        if (fetched.body_incomplete)
            Utils.sync_log (
                "open body “%s” uid=%s still incomplete after open".printf (folder.name, uid)
            );
        if (fetched.is_unready_shell ()) {
            if (downloaded_fresh || this.body_reload_tried.contains (key))
                fetched.shell_confirmed = true;
            else if (!placeholder_uid (uid)
                && NetworkMonitor.get_default ().network_available) {
                Utils.sync_log (
                    "open body “%s” uid=%s still a shell — not cached".printf (folder.name, uid)
                );
                throw new IOError.NOT_FOUND (
                    _("This message is still syncing with the server. Try again in a moment.")
                );
            }
        }
        this.pinned_body_key = key;
        remember_body_cache (key, fetched);
        index_cached_body (account, folder, uid, fetched.plain_text);
        release_transient_memory ();
        return fetched;
    }

    public async void hydrate_message_attachments (
        Account account,
        Folder folder,
        string uid,
        MessageContent content,
        Cancellable? cancellable = null
    ) throws Error {
        /* Camel MIME already carries attachments / cid images. */
    }

    public async void export_message_eml (
        Account account,
        Folder folder,
        string uid,
        File dest,
        Cancellable? cancellable = null
    ) throws Error {
        var camel_folder = yield open_camel_folder (account, folder, cancellable);
        var mime = message_from_local_cache (camel_folder, uid);
        if (mime == null) {
            try {
                mime = yield fetch_camel_message (camel_folder, uid, Priority.DEFAULT, cancellable);
            } catch (Error e) {
                mime = message_from_local_cache (camel_folder, uid);
                if (mime == null) {
                    if (is_missing_on_server (e)) {
                        throw new IOError.NOT_FOUND (
                            _("This message is still syncing with the server. Try again in a moment.")
                        );
                    }
                    throw e;
                }
            }
        }
        if (mime == null) {
            throw new IOError.NOT_FOUND (
                _("Message could not be opened.")
            );
        }

        var stream = yield dest.replace_async (
            null,
            false,
            FileCreateFlags.REPLACE_DESTINATION,
            Priority.DEFAULT,
            cancellable
        );
        try {
            yield mime.write_to_output_stream (stream, Priority.DEFAULT, cancellable);
            yield stream.close_async (Priority.DEFAULT, cancellable);
        } catch (Error e) {
            try {
                yield stream.close_async (Priority.DEFAULT, null);
            } catch (Error ignore) {
            }
            throw e;
        }
    }

    public void queue_mark_seen (Account account, Folder folder, string uid) {
        set_message_seen.begin (account, folder, uid, true, null, (obj, res) => {
            try {
                set_message_seen.end (res);
            } catch (Error e) {
                debug ("Could not mark message as read: %s", e.message);
            }
        });
    }

    public async void set_message_seen (
        Account account,
        Folder folder,
        string uid,
        bool seen,
        Cancellable? cancellable = null
    ) throws Error {
        var camel_folder = yield open_camel_folder (account, folder, cancellable);
        /* evolution-ews always uploads the full Graph `flag` object with isRead.
         * If we have no local Flag yet and the summary isn't dirty, refresh so a
         * remote Outlook Contrassegno is present and not wiped on push. Skip when
         * local tags are already set/cleared (pending bookmark write). */
        if (uses_outlook_flag_semantics (account)) {
            var info = camel_folder.get_message_info (uid);
            if (info != null && !info_has_active_followup (info) && !info.get_folder_flagged ())
                yield refresh_folder_info (camel_folder, true);
        }

        var flags = camel_folder.get_message_flags (uid);
        var currently_seen = (flags & Camel.MessageFlags.SEEN) != 0;
        if (currently_seen == seen)
            return;

        camel_folder.set_message_flags (
            uid,
            Camel.MessageFlags.SEEN,
            seen ? Camel.MessageFlags.SEEN : 0
        );
        apply_camel_counts (folder, camel_folder);
        var uids = new GenericArray<string> ();
        uids.add (uid);
        enqueue_flag_flush (account, folder, uids);
    }

    public async uint prefetch_recent (
        Account account,
        Folder folder,
        GenericArray<Message> listed,
        int days,
        Cancellable? cancellable = null,
        int max_index = -1
    ) throws Error {
        int64 cutoff = body_cache_cutoff (days);
        var camel_folder = yield open_camel_folder (account, folder, null);
        var cursor_key = prefetch_cursor_key (account, folder);
        ensure_prefetch_cursors_loaded ();
        int start = 0;
        if (this.prefetch_cursor.contains (cursor_key))
            start = this.prefetch_cursor.get (cursor_key);
        if (start < 0 || start > (int) listed.length)
            start = 0;

        /* Tip / scroll window: never walk the entire Archive list into Camel MIME. */
        var window_end = (int) listed.length;
        if (max_index >= 0)
            window_end = int.min (max_index, window_end);
        if (start >= window_end) {
            this.prefetch_cursor.set (cursor_key, 0);
            schedule_prefetch_cursor_save ();
            return 0;
        }

        uint stored = 0;
        uint skipped_disk = 0;
        uint skipped_timeout = 0;
        int i = start;
        var t0 = Utils.sync_tick ();

        for (; i < window_end && stored < PREFETCH_NETWORK_CHUNK; i++) {
            if (cancellable != null && cancellable.is_cancelled ())
                break;

            var message = listed[i];
            if (cutoff > 0 && message.date > 0 && message.date < cutoff)
                break;
            var skip_key = body_key (account, folder, message.uid);
            if (this.prefetch_body_skipped.contains (skip_key)) {
                skipped_timeout++;
                continue;
            }
            if (this.body_cache.contains (skip_key))
                continue;
            /* Filename check only — never get_message_cached() here (that loads
             * the full MIME into RAM just to probe). */
            if (message_body_file_exists (camel_folder, message.uid)) {
                skipped_disk++;
                index_disk_body_if_needed (account, folder, camel_folder, message.uid);
                if (skipped_disk % 32 == 0) {
                    Idle.add (prefetch_recent.callback);
                    yield;
                }
                continue;
            }

            try {
                yield enter_camel (false);
                ulong parent_id = 0;
                uint timeout_id = 0;
                var timed = bound_cancellable (cancellable, 45, out parent_id, out timeout_id);
                try {
                    /* Full MIME (body + attachments) into Camel’s on-disk cache. */
                    yield camel_folder.synchronize_message (message.uid, Priority.LOW, timed);
                    stored++;
                    index_disk_body_if_needed (account, folder, camel_folder, message.uid);
                } finally {
                    unbind_cancellable (cancellable, parent_id, timeout_id);
                    leave_camel (false);
                }
            } catch (Error e) {
                /* Folder switch / timer cancel the parent. A 45s timeout
                 * cancels only the per-message cancellable: skip that UID
                 * and keep the cursor moving. */
                if (cancellable != null && cancellable.is_cancelled ())
                    throw e;
                if (e is IOError.CANCELLED) {
                    this.prefetch_body_skipped.set (skip_key, 1);
                    skipped_timeout++;
                    Utils.sync_log ("prefetch “%s” skip uid %s — body timeout (45s)".printf (
                        folder.name,
                        message.uid
                    ));
                }
            }

            /* Let send / Inbox refresh take Camel before the next download. */
            if (this.high_refresh_waiters > 0)
                break;

            Idle.add (prefetch_recent.callback);
            yield;
        }

        var reached_end = i >= window_end
            || (cutoff > 0 && i < (int) listed.length && listed[i].date > 0 && listed[i].date < cutoff);
        /* If we paused for a high-priority waiter, resume later from here. */
        var paused_for_priority = this.high_refresh_waiters > 0 && !reached_end
            && (cancellable == null || !cancellable.is_cancelled ());
        var next_cursor = reached_end ? 0 : i;
        this.prefetch_cursor.set (cursor_key, next_cursor);
        schedule_prefetch_cursor_save ();

        if (stored > 0 || skipped_disk > 0 || skipped_timeout > 0 || start > 0) {
            Utils.sync_log ("prefetch “%s” done %s from-server=%u skipped-disk=%u skipped-timeout=%u cursor=%d/%d (list=%u)%s".printf (
                folder.name,
                Utils.sync_ms (t0),
                stored,
                skipped_disk,
                skipped_timeout,
                next_cursor,
                window_end,
                listed.length,
                paused_for_priority ? " (paused for priority)" : (reached_end ? " (window complete)" : "")
            ));
        }

        /* Camel/SQLite and glibc keep arenas warm across thousands of MIME parses. */
        release_transient_memory ();
        /* Signal caller to requeue when more work remains (chunk full or paused). */
        if (paused_for_priority && stored < PREFETCH_NETWORK_CHUNK)
            return PREFETCH_NETWORK_CHUNK;
        return stored;
    }

    public void reset_prefetch_progress (Account? account = null) {
        ensure_prefetch_cursors_loaded ();
        if (account == null) {
            this.prefetch_cursor.remove_all ();
            delete_prefetch_cursor_file ();
            return;
        }
        var account_safe = Checksum.compute_for_string (
            ChecksumType.SHA256,
            account.source_uid ?? account.uid
        );
        var prefix = account_safe + ":";
        var keys = new GenericArray<string> ();
        this.prefetch_cursor.foreach ((key, value) => {
            if (key.has_prefix (prefix))
                keys.add (key);
        });
        for (uint i = 0; i < keys.length; i++)
            this.prefetch_cursor.remove (keys[i]);
        schedule_prefetch_cursor_save ();
    }

    private static string prefetch_cursor_key (Account account, Folder folder) {
        var account_id = account.source_uid ?? account.uid;
        var account_safe = Checksum.compute_for_string (ChecksumType.SHA256, account_id);
        var folder_safe = Checksum.compute_for_string (ChecksumType.SHA256, folder.full_name);
        return "%s:%s".printf (account_safe, folder_safe);
    }

    public static string prefetch_cursor_cache_dir () {
        return Path.build_filename (Environment.get_user_cache_dir (), "letter", "prefetch-cursors");
    }

    public static string prefetch_cursor_cache_file () {
        return Path.build_filename (prefetch_cursor_cache_dir (), "cursors");
    }

    private bool prefetch_cursors_loaded = false;

    private uint prefetch_cursor_save_source = 0;

    private void ensure_prefetch_cursors_loaded () {
        if (this.prefetch_cursors_loaded)
            return;
        this.prefetch_cursors_loaded = true;
        var path = prefetch_cursor_cache_file ();
        if (!FileUtils.test (path, FileTest.IS_REGULAR))
            return;
        try {
            var key = new KeyFile ();
            key.load_from_file (path, KeyFileFlags.NONE);
            if (!key.has_group ("cursors"))
                return;
            foreach (var entry in key.get_keys ("cursors"))
                this.prefetch_cursor.set (entry, key.get_integer ("cursors", entry));
        } catch (Error e) {
            debug ("Could not read prefetch cursors: %s", e.message);
        }
    }

    private void schedule_prefetch_cursor_save () {
        if (this.prefetch_cursor_save_source != 0)
            return;
        this.prefetch_cursor_save_source = Timeout.add (1500, () => {
            this.prefetch_cursor_save_source = 0;
            save_prefetch_cursors ();
            return Source.REMOVE;
        });
    }

    public void flush_prefetch_progress () {
        if (this.prefetch_cursor_save_source != 0) {
            Source.remove (this.prefetch_cursor_save_source);
            this.prefetch_cursor_save_source = 0;
        }
        if (this.prefetch_cursors_loaded)
            save_prefetch_cursors ();
    }

    private void save_prefetch_cursors () {
        try {
            File.new_for_path (prefetch_cursor_cache_dir ()).make_directory_with_parents ();
        } catch (Error e) {
            if (!(e is IOError.EXISTS)) {
                debug ("Could not create prefetch cursor dir: %s", e.message);
                return;
            }
        }

        var key = new KeyFile ();
        this.prefetch_cursor.foreach ((cursor_key, value) => {
            key.set_integer ("cursors", cursor_key, value);
        });
        try {
            key.save_to_file (prefetch_cursor_cache_file ());
        } catch (Error e) {
            debug ("Could not write prefetch cursors: %s", e.message);
        }
    }

    private static void delete_prefetch_cursor_file () {
        try {
            File.new_for_path (prefetch_cursor_cache_file ()).delete ();
        } catch (Error e) {
            if (!(e is IOError.NOT_FOUND))
                debug ("Could not delete prefetch cursors: %s", e.message);
        }
    }

    private static bool message_body_file_exists (Camel.Folder camel_folder, string uid) {
        try {
            var path = camel_folder.get_filename (uid);
            return path != null && path.length > 0 && FileUtils.test (path, FileTest.IS_REGULAR);
        } catch (Error e) {
            return false;
        }
    }

    [CCode (cname = "malloc_trim")]
    private static extern int malloc_trim (size_t pad);

    private static void trim_process_heap () {
        malloc_trim (0);
    }

    public void release_transient_memory () {
        Camel.DB.release_cache_memory ();
        trim_process_heap ();
    }

    /* Drop unpinned MessageContent and Camel arenas when RSS climbs. */
    public void relieve_memory_pressure () {
        uint before = this.body_cache.size ();
        flush_body_cache_unpinned ();
        release_transient_memory ();
        if (before > 0) {
            Utils.sync_log (
                "rss guard: flushed body-cache (%u → %u entries)".printf (
                    before,
                    this.body_cache.size ()
                )
            );
        }
    }

    private void touch_body_cache_key (string key) {
        this.body_cache_touched.set (key, Utils.sync_tick ());
    }

    private void remember_body_cache (string key, MessageContent content) {
        this.body_cache.set (key, content);
        touch_body_cache_key (key);
        enforce_body_cache_ceiling ();
    }

    private void forget_body_cache_key (string key) {
        this.body_cache.remove (key);
        this.body_cache_touched.remove (key);
        if (this.pinned_body_key == key)
            this.pinned_body_key = null;
    }

    private static size_t estimate_body_content_bytes (MessageContent content) {
        size_t n = 512;
        if (content.html != null)
            n += content.html.length;
        if (content.plain_text != null)
            n += content.plain_text.length;
        if (content.subject != null)
            n += content.subject.length;
        if (content.from != null)
            n += content.from.length;
        if (content.to != null)
            n += content.to.length;
        if (content.cc != null)
            n += content.cc.length;
        if (content.bcc != null)
            n += content.bcc.length;
        if (content.attachments != null) {
            for (uint i = 0; i < content.attachments.length; i++) {
                var att = content.attachments[i];
                n += 64;
                if (att.filename != null)
                    n += att.filename.length;
                if (att.data != null)
                    n += att.data.get_size ();
            }
        }
        if (content.inline_images != null) {
            for (uint i = 0; i < content.inline_images.length; i++) {
                var image = content.inline_images[i];
                n += 48;
                if (image.cid != null)
                    n += image.cid.length;
                if (image.data != null)
                    n += image.data.get_size ();
            }
        }
        return n;
    }

    private size_t estimate_body_cache_bytes () {
        size_t total = 0;
        this.body_cache.foreach ((key, content) => {
            total += 64 + key.length + estimate_body_content_bytes (content);
        });
        return total;
    }

    private void flush_body_cache_unpinned () {
        var keys = new GenericArray<string> ();
        this.body_cache.foreach ((key, content) => {
            if (this.pinned_body_key == null || key != this.pinned_body_key)
                keys.add (key);
        });
        for (uint i = 0; i < keys.length; i++)
            forget_body_cache_key (keys[i]);
    }

    private void enforce_body_cache_ceiling () {
        var used = estimate_body_cache_bytes ();
        var count = this.body_cache.size ();
        if (used <= BODY_CACHE_CEILING_BYTES && count <= BODY_CACHE_MAX_ENTRIES)
            return;

        var keys = new GenericArray<string> ();
        this.body_cache.foreach ((key, content) => {
            keys.add (key);
        });

        for (uint i = 0; i < keys.length; i++) {
            uint best = i;
            int64 best_t = body_cache_touch_time (keys[i]);
            for (uint j = i + 1; j < keys.length; j++) {
                int64 t = body_cache_touch_time (keys[j]);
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
        for (uint i = 0; i < keys.length
            && (used > BODY_CACHE_CEILING_BYTES || count > BODY_CACHE_MAX_ENTRIES); i++) {
            var key = keys[i];
            if (this.pinned_body_key != null && key == this.pinned_body_key)
                continue;
            var content = this.body_cache.get (key);
            if (content == null)
                continue;
            var entry = 64 + key.length + estimate_body_content_bytes (content);
            forget_body_cache_key (key);
            used = used > entry ? used - entry : 0;
            count = count > 0 ? count - 1 : 0;
            evicted++;
        }

        if (evicted > 0) {
            Utils.sync_log (
                "body-cache eviction: dropped %u, now ~%u entries / ~%s (ceiling %u / %s)".printf (
                    evicted,
                    this.body_cache.size (),
                    format_body_cache_size (estimate_body_cache_bytes ()),
                    BODY_CACHE_MAX_ENTRIES,
                    format_body_cache_size (BODY_CACHE_CEILING_BYTES)
                )
            );
        }
    }

    private int64 body_cache_touch_time (string key) {
        var t = this.body_cache_touched.get (key);
        return t != null ? t : 0;
    }

    private static string format_body_cache_size (size_t bytes) {
        if (bytes >= 1024UL * 1024UL)
            return "%.1fMiB".printf (bytes / (1024.0 * 1024.0));
        if (bytes >= 1024UL)
            return "%.0fKiB".printf (bytes / 1024.0);
        return "%lluB".printf ((uint64) bytes);
    }

    /* Drop full bodies older than the configured window. Headers stay in the
     * folder summary so search and the message list keep working. */
    public async uint prune_stale_bodies (
        Account account,
        Folder folder,
        GenericArray<Message> listed,
        int days,
        Cancellable? cancellable = null
    ) throws Error {
        if (days <= 0)
            return 0;

        var cutoff = body_cache_cutoff (days);
        if (cutoff <= 0)
            return 0;

        var camel_folder = yield open_camel_folder (account, folder, null);
        uint removed = 0;
        var t0 = Utils.sync_tick ();

        for (uint i = 0; i < listed.length; i++) {
            if (cancellable != null && cancellable.is_cancelled ())
                break;

            var message = listed[i];
            if (message.date <= 0 || message.date >= cutoff) {
                if (i % 64 == 63) {
                    Idle.add (prune_stale_bodies.callback);
                    yield;
                }
                continue;
            }

            drop_body (account, folder, message.uid);
            /* Filename check only — never get_message_cached() to probe. */
            if (!message_body_file_exists (camel_folder, message.uid)) {
                if (i % 32 == 31) {
                    Idle.add (prune_stale_bodies.callback);
                    yield;
                }
                continue;
            }

            if (yield drop_disk_body (camel_folder, message.uid, cancellable))
                removed++;

            Idle.add (prune_stale_bodies.callback);
            yield;
        }

        if (removed > 0) {
            Utils.sync_log ("prune “%s” removed %u bodies older than %d days %s".printf (
                folder.name,
                removed,
                days,
                Utils.sync_ms (t0)
            ));
        }
        return removed;
    }

    private static int64 body_cache_cutoff (int days) {
        if (days <= 0)
            return 0;
        return new DateTime.now_local ().add_days (-days).to_unix ();
    }

    private async bool drop_disk_body (
        Camel.Folder camel_folder,
        string uid,
        Cancellable? cancellable
    ) {
        try {
            var path = camel_folder.get_filename (uid);
            if (path != null && path.length > 0) {
                var file = File.new_for_path (path);
                if (file.query_exists ()) {
                    file.delete ();
                    return true;
                }
            }
        } catch (Error e) {
            debug ("Could not delete cached body file for %s: %s", uid, e.message);
        }

        try {
            yield enter_camel (false);
            try {
                yield camel_folder.purge_message_cache (uid, uid, Priority.LOW, cancellable);
                return true;
            } finally {
                leave_camel (false);
            }
        } catch (Error e) {
            debug ("Could not purge cached body for %s: %s", uid, e.message);
        }
        return false;
    }
}
