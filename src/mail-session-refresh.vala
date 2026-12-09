/* Mail.MailSession — folder refresh, M365 cache probing, merging live messages, CamelMessageInfo conversion. */

public partial class Mail.MailSession {
    /* Returns false when the time budget ended mid-refresh (Camel summary may
     * be partial). Parent cancel still throws via list_messages.
     * REFRESH_INFO_FORCE_UNTIL_DONE never wall-clock cancels (Update Folder). */
    private async bool refresh_folder_info (
        Camel.Folder camel_folder,
        bool high,
        Cancellable? cancellable = null,
        uint timeout_seconds = 0
    ) {
        yield enter_camel (high);
        var timed = new Cancellable ();
        ulong cancel_id = 0;
        if (cancellable != null) {
            if (cancellable.is_cancelled ()) {
                timed.cancel ();
            } else {
                cancel_id = cancellable.connect (() => {
                    timed.cancel ();
                });
            }
        }
        /* A parent cancel stops an until-done after the last saved Graph
         * page. A short tip uses its own budget. Update Folder has no
         * wall-clock cancel. */
        var seconds = timeout_seconds;
        if (seconds == 0)
            seconds = high ? REFRESH_INFO_NORMAL : REFRESH_INFO_FULL;
        var force_until_done = (timeout_seconds == REFRESH_INFO_FORCE_UNTIL_DONE);
        var force_budget = (timeout_seconds == REFRESH_INFO_FORCE);
        var timed_out = false;
        var name = camel_folder.get_full_display_name () ?? camel_folder.get_full_name ();
        var uids_before = folder_list_uids (camel_folder).length;
        var uids_checkpoint = uids_before;
        var pages_checkpoint = m365_delta_pages (camel_folder);
        uint extends_used = 0;
        uint timeout_id = 0;
        if (force_until_done) {
            timeout_id = Timeout.add_seconds (REFRESH_INFO_FORCE, () => {
                if (timed.is_cancelled ())
                    return Source.REMOVE;
                var uids_now = folder_list_uids (camel_folder).length;
                var pages_now = m365_delta_pages (camel_folder);
                /* UID count stays flat while Graph updates or deletes mail
                 * already in the summary. Only a stretch with no new page
                 * is a silent server. */
                if (uids_now == uids_checkpoint && pages_now == pages_checkpoint) {
                    Utils.sync_log (
                        "Camel refresh_info stalled “%s” uids %u pages %u — ending slice (server silent)".printf (
                            name,
                            uids_now,
                            pages_now
                        )
                    );
                    timed_out = true;
                    timed.cancel ();
                    return Source.REMOVE;
                }
                uids_checkpoint = uids_now;
                pages_checkpoint = pages_now;
                Utils.sync_log (
                    "Camel refresh_info heartbeat “%s” uids %u (started %u) pages %u".printf (
                        name,
                        uids_now,
                        uids_before,
                        pages_now
                    )
                );
                return Source.CONTINUE;
            });
        } else {
            timeout_id = Timeout.add_seconds (seconds, () => {
                if (timed.is_cancelled ())
                    return Source.REMOVE;

                if (force_budget && extends_used < REFRESH_INFO_FORCE_MAX_EXTENDS) {
                    var uids_now = folder_list_uids (camel_folder).length;
                    var climbing = uids_now > uids_checkpoint;
                    var still_warming = uids_now <= uids_before;
                    if (climbing || still_warming) {
                        extends_used++;
                        if (climbing)
                            uids_checkpoint = uids_now;
                        Utils.sync_log (
                            "Camel refresh_info budget extended “%s” +%us (ext %u/%u, uids %u, %s)".printf (
                                name,
                                REFRESH_INFO_FORCE,
                                extends_used,
                                REFRESH_INFO_FORCE_MAX_EXTENDS,
                                uids_now,
                                climbing ? "climbing" : "warm-up"
                            )
                        );
                        /* CONTINUE re-arms the same interval without ending Graph. */
                        return Source.CONTINUE;
                    }
                }

                Utils.sync_log (
                    "Camel refresh_info timeout (%us) — ending slice".printf (
                        force_budget
                            ? REFRESH_INFO_FORCE * (1 + extends_used)
                            : seconds
                    )
                );
                timed_out = true;
                timed.cancel ();
                return Source.REMOVE;
            });
        }
        var completed = false;
        this.graph_refresh_holders++;
        try {
            var t0 = Utils.sync_tick ();
            /* Graph: skip prepare_content_refresh — it resets the delta cursor. */
            yield camel_folder.refresh_info (high ? Priority.DEFAULT : Priority.LOW, timed);
            completed = !timed_out;
            var uids_after = folder_list_uids (camel_folder).length;
            if (uids_after + INCOMPLETE_REFRESH_SHRINK_MAX < uids_before)
                this._last_list_refresh_rewound = true;
            Utils.sync_log ("Camel refresh_info “%s” %s %s (uids %u→%u%s)".printf (
                name,
                high ? "HIGH" : "LOW",
                Utils.sync_ms (t0),
                uids_before,
                uids_after,
                timed_out
                    ? (extends_used > 0
                        ? ", budget after %u extend(s)".printf (extends_used)
                        : ", budget")
                    : (force_until_done
                        ? ", until-done"
                        : (extends_used > 0
                            ? ", %u extend(s)".printf (extends_used)
                            : ""))
            ));
            if (this.last_list_refresh_rewound) {
                Utils.sync_log (
                    "Camel summary shrink “%s” %u→%u after refresh%s".printf (
                        name,
                        uids_before,
                        uids_after,
                        timed_out ? " (budget)" : ""
                    )
                );
            }
        } catch (Error e) {
            var uids_after = folder_list_uids (camel_folder).length;
            if (uids_after + INCOMPLETE_REFRESH_SHRINK_MAX < uids_before)
                this._last_list_refresh_rewound = true;
            if (e is IOError.CANCELLED) {
                Utils.sync_log ("Camel refresh_info CANCELLED%s (uids %u→%u)".printf (
                    timed_out
                        ? (extends_used > 0
                            ? " (budget after %u extend(s))".printf (extends_used)
                            : " (budget)")
                        : "",
                    uids_before,
                    uids_after
                ));
                if (this.last_list_refresh_rewound && !timed_out) {
                    Utils.sync_log (
                        "Camel summary shrink “%s” %u→%u after mid-refresh cancel".printf (
                            name,
                            uids_before,
                            uids_after
                        )
                    );
                }
            } else {
                this._last_list_refresh_failed = true;
                Utils.sync_log ("Camel refresh_info FAILED: %s".printf (e.message));
                warning ("Could not refresh folder: %s", e.message);
            }
        } finally {
            this.graph_refresh_holders--;
            if (timeout_id != 0)
                Source.remove (timeout_id);
            if (cancel_id != 0 && cancellable != null)
                cancellable.disconnect (cancel_id);
            leave_camel (high);
        }
        return completed && !timed_out;
    }

    [CCode (cname = "dlopen", cheader_filename = "dlfcn.h")]
    private static extern void* letter_dlopen (string filename, int flags);

    [CCode (cname = "dlsym", cheader_filename = "dlfcn.h")]
    private static extern void* letter_dlsym (void* handle, string symbol);

    [CCode (has_target = false)]
    private delegate void M365RefreshMessageCache (Camel.Folder folder, string uid);

    private static M365RefreshMessageCache? m365_refresh_message_cache;

    private static bool m365_refresh_message_cache_probed;

    /* Camel's get_message returns the cache file when one exists. A cut-off
     * MIME stays cut off until that file is removed. The symbol lives in the
     * Flatpak evolution-ews patch; the host library does not have it. */
    private static bool discard_m365_cached_body (Camel.Folder folder, string uid) {
        if (folder.get_type ().name () != "CamelM365Folder")
            return false;
        if (!m365_refresh_message_cache_probed) {
            m365_refresh_message_cache_probed = true;
            var path = m365_provider_library ();
            if (path != null) {
                var handle = letter_dlopen (path, 1 | 4);
                if (handle != null) {
                    var sym = letter_dlsym (handle, "camel_m365_folder_refresh_message_cache");
                    if (sym != null)
                        m365_refresh_message_cache = (M365RefreshMessageCache) sym;
                }
            }
        }
        if (m365_refresh_message_cache == null)
            return false;
        m365_refresh_message_cache (folder, uid);
        return true;
    }

    private static string? m365_provider_library () {
        try {
            string maps;
            FileUtils.get_contents ("/proc/self/maps", out maps);
            foreach (var line in maps.split ("\n")) {
                if (!line.contains ("libcamelmicrosoft365.so"))
                    continue;
                var slash = line.last_index_of (" /");
                if (slash < 0)
                    continue;
                return line.substring (slash + 1).strip ();
            }
        } catch (Error e) {
            return null;
        }
        return null;
    }

    private async Camel.MimeMessage? fetch_camel_message (
        Camel.Folder camel_folder,
        string uid,
        int io_priority,
        Cancellable? cancellable = null
    ) throws Error {
        var high = io_priority < Priority.LOW;
        yield enter_camel (high);
        try {
            return yield camel_folder.get_message (uid, io_priority, cancellable);
        } finally {
            leave_camel (high);
        }
    }

    private async bool query_remote_counts (
        Account account,
        string full_name,
        Cancellable? cancellable,
        out int total,
        out int unread
    ) throws Error {
        total = -1;
        unread = -1;
        var store = yield open_store (account, cancellable);
        var flags = Camel.StoreGetFolderInfoFlags.SUBSCRIBED
            | Camel.StoreGetFolderInfoFlags.NO_VIRTUAL
            | Camel.StoreGetFolderInfoFlags.REFRESH;
        yield enter_camel (false);
        Camel.FolderInfo? info = null;
        try {
            info = yield store.get_folder_info (full_name, flags, Priority.DEFAULT, cancellable);
        } finally {
            leave_camel (false);
        }
        var match = find_folder_info (info, full_name) ?? info;
        if (match == null)
            return false;

        total = match.total;
        unread = match.unread;
        /* M365: FolderInfo.total tracks Camel saved-count after the folder is
         * open — not a live Graph totalItemCount. Callers must not treat this
         * as server truth for Archive settle / auto Update Folder. */
        Utils.sync_log (
            "Camel FolderInfo “%s” total=%d unread=%d (local store-summary, not Graph totalItemCount)".printf (
                full_name,
                total,
                unread
            )
        );
        return total >= 0 || unread >= 0;
    }

    private static unowned Camel.FolderInfo? find_folder_info (Camel.FolderInfo? info, string full_name) {
        unowned Camel.FolderInfo? cursor = info;
        while (cursor != null) {
            if (cursor.full_name == full_name)
                return cursor;

            unowned var child = find_folder_info (cursor.child, full_name);
            if (child != null)
                return child;

            cursor = cursor.next;
        }

        return null;
    }

    private static void apply_counts_from_messages (Folder folder, GenericArray<Message> messages) {
        int unread = 0;
        for (uint i = 0; i < messages.length; i++) {
            if (!messages[i].seen)
                unread++;
        }

        folder.unread = unread;
        folder.total = (int) messages.length;
    }

    private static void apply_camel_counts (Folder folder, Camel.Folder camel_folder) {
        var uids = folder_list_uids (camel_folder);
        int total = (int) uids.length;
        int unread = 0;
        for (uint i = 0; i < uids.length; i++) {
            var info = camel_folder.get_message_info (uids[i]);
            if (info != null && (info.get_flags () & Camel.MessageFlags.SEEN) == 0)
                unread++;
        }

        folder.unread = unread;
        folder.total = total < 0 ? 0 : total;
    }

    private async GenericArray<Message> collect_messages (
        Account account,
        Camel.Folder camel_folder,
        Folder folder,
        Cancellable? cancellable
    ) throws Error {
        var outgoing = folder.kind == FolderKind.SENT
            || folder.kind == FolderKind.DRAFTS
            || folder.kind == FolderKind.OUTBOX;
        var t0 = Utils.sync_tick ();
        var uids = folder_list_uids (camel_folder);
        var total = uids.length;
        if (total >= 500) {
            Utils.sync_log ("collect_messages “%s” begin %u uids".printf (folder.name, total));
        }
        var messages = new GenericArray<Message> ();
        for (uint i = 0; i < total; i++) {
            if (cancellable != null && cancellable.is_cancelled ())
                throw new IOError.CANCELLED ("Cancelled");

            var info = camel_folder.get_message_info (uids[i]);
            if (info != null)
                messages.add (message_from_info (account, uids[i], info, folder, outgoing));

            if (i % 48 == 47) {
                if (total >= 2000 && (i + 1) % 2000 == 0) {
                    Utils.sync_log ("collect_messages “%s” %u/%u %s".printf (
                        folder.name,
                        i + 1,
                        total,
                        Utils.sync_ms (t0)
                    ));
                }
                Idle.add (collect_messages.callback);
                yield;
            }
        }

        if (total >= 500) {
            Utils.sync_log ("collect_messages “%s” done %u msgs %s".printf (
                folder.name,
                messages.length,
                Utils.sync_ms (t0)
            ));
        }

        messages.sort ((a, b) => {
            if (a.date < b.date)
                return 1;
            if (a.date > b.date)
                return -1;
            return 0;
        });
        /* Summary-only collect — still release Camel arenas warmed by
         * get_message_info / UID walks so deep sync cannot pin multi-GB RSS. */
        release_transient_memory ();
        return messages;
    }

    private GenericArray<Message>? merge_folder_messages (
        Account account,
        Camel.Folder camel_folder,
        Folder folder,
        GenericArray<Message> previous,
        out uint added,
        out uint gone
    ) {
        added = 0;
        gone = 0;
        var uids = folder_list_uids (camel_folder);
        var have = new HashTable<string, Message> (str_hash, str_equal);
        for (uint i = 0; i < previous.length; i++)
            have.set (previous[i].uid, previous[i]);

        var live = new HashTable<string, uint8> (str_hash, str_equal);
        for (uint i = 0; i < uids.length; i++) {
            live.set (uids[i], 1);
            if (!have.contains (uids[i]))
                added++;
        }

        for (uint i = 0; i < previous.length; i++) {
            if (!live.contains (previous[i].uid))
                gone++;
        }

        if (added == 0 && gone == 0) {
            if (previous.length != uids.length)
                return null;
            /* UID set unchanged — still refresh seen/flagged from Camel so
             * badges and bookmarks stay cache-correct without a full collect. */
            for (uint i = 0; i < previous.length; i++) {
                var info = camel_folder.get_message_info (previous[i].uid);
                if (info == null)
                    continue;
                apply_info_flags (account, folder, previous[i], info);
            }
            return previous;
        }
        /* Allow larger deltas on bulk folders (phone moved many mails) before
         * giving up and rebuilding tens of thousands of headers. */
        var max_delta = folder_is_heavy (folder) || folder.kind == FolderKind.SENT
            ? 2000
            : 500;
        if (added + gone > max_delta)
            return null;

        var outgoing = folder.kind == FolderKind.SENT
            || folder.kind == FolderKind.DRAFTS
            || folder.kind == FolderKind.OUTBOX;
        var result = new GenericArray<Message> ();
        for (uint i = 0; i < uids.length; i++) {
            var uid = uids[i];
            var old = have.get (uid);
            if (old != null) {
                var info = camel_folder.get_message_info (uid);
                if (info != null)
                    apply_info_flags (account, folder, old, info);
                result.add (old);
            } else {
                var info = camel_folder.get_message_info (uid);
                if (info == null)
                    continue;
                result.add (message_from_info (account, uid, info, folder, outgoing));
            }
        }

        if (result.length != uids.length)
            return null;

        result.sort ((a, b) => {
            if (a.date < b.date)
                return 1;
            if (a.date > b.date)
                return -1;
            return 0;
        });
        return result;
    }

    private static GenericArray<Message> retain_local_only (
        GenericArray<Message> live,
        GenericArray<Message>? previous
    ) {
        if (previous == null || previous.length == 0)
            return live;

        var have_uid = new HashTable<string, uint8> (str_hash, str_equal);
        for (uint i = 0; i < live.length; i++) {
            have_uid.set (live[i].uid, 1);
            live[i].local_only = false;
        }

        var added = false;
        for (uint i = 0; i < previous.length; i++) {
            var message = previous[i];
            /* local_only optimistic moves and local-sent/draft placeholders. */
            if (!message.is_placeholder)
                continue;
            if (have_uid.contains (message.uid))
                continue;
            if (message.msgid_hash != 0 && live_has_msgid (live, message.msgid_hash))
                continue;
            if (live_has_outgoing_send (live, previous, message))
                continue;
            live.add (message);
            added = true;
        }
        if (!added)
            return live;

        live.sort ((a, b) => {
            if (a.date < b.date)
                return 1;
            if (a.date > b.date)
                return -1;
            return 0;
        });
        return live;
    }

    private static bool live_has_outgoing_send (
        GenericArray<Message> live,
        GenericArray<Message> locals,
        Message candidate
    ) {
        for (uint i = 0; i < live.length; i++) {
            if (candidate.msgid_hash != 0
                && candidate.msgid_hash == live[i].msgid_hash
                && !live[i].is_placeholder)
                return true;
            if (Conversation.server_replaces_local (candidate, live[i], locals, live))
                return true;
        }
        return false;
    }

    private static bool live_has_msgid (GenericArray<Message> live, uint64 hash) {
        for (uint i = 0; i < live.length; i++) {
            if (live[i].msgid_hash == hash)
                return true;
        }
        return false;
    }

    private static bool uses_outlook_flag_semantics (Account account) {
        return account.kind == AccountKind.MICROSOFT || account.kind == AccountKind.EXCHANGE;
    }

    /* evolution-ews maps Graph/EWS High Importance → CAMEL_MESSAGE_FLAGGED, and
     * Outlook "Flag" (follow-up) → the follow-up user tag. Letter bookmarks must
     * follow the latter on Microsoft accounts, or Importance shows as a phantom bookmark. */
    private static bool info_has_active_followup (Camel.MessageInfo info) {
        var follow = info.dup_user_tag ("follow-up");
        if (follow == null || follow.length == 0)
            return false;
        var completed = info.dup_user_tag ("completed-on");
        return completed == null || completed.length == 0;
    }

    private static void apply_info_flags (
        Account account,
        Folder folder,
        Message message,
        Camel.MessageInfo info
    ) {
        var flags = info.get_flags ();
        message.seen = (flags & Camel.MessageFlags.SEEN) != 0;
        if (uses_outlook_flag_semantics (account)) {
            message.flagged = info_has_active_followup (info);
            message.important = (flags & Camel.MessageFlags.FLAGGED) != 0
                || folder.kind == FolderKind.IMPORTANT;
        } else {
            message.flagged = (flags & Camel.MessageFlags.FLAGGED) != 0;
            if (folder.kind == FolderKind.IMPORTANT)
                message.important = true;
        }
    }

    private static Message message_from_info (
        Account account,
        string uid,
        Camel.MessageInfo info,
        Folder folder,
        bool outgoing
    ) {
        int64 date = info.get_date_received ();
        if (date <= 0)
            date = info.get_date_sent ();

        var subject = info.get_subject ();
        if (subject == null || subject.length == 0)
            subject = _("(No subject)");

        var preview = Utils.sanitize_message_preview (info.get_preview ());

        var from_raw = info.get_from ();
        var to_raw = info.get_to ();
        var cc_raw = info.get_cc ();
        var from = Utils.display_address (from_raw);
        var to = Utils.display_address_list (to_raw);
        var cc = Utils.display_address_list (cc_raw);
        var list_address = outgoing && to.length > 0 ? to : from;
        var to_header = to_raw != null && to_raw.strip ().length > 0 ? to_raw.strip () : null;
        var cc_header = cc_raw != null && cc_raw.strip ().length > 0 ? cc_raw.strip () : null;
        var blob = new StringBuilder ();
        Utils.append_search_part (blob, subject);
        Utils.append_search_part (blob, from_raw);
        Utils.append_search_part (blob, to_raw);
        Utils.append_search_part (blob, cc_raw);
        Utils.append_search_part (blob, info.get_mlist ());
        Utils.append_search_part (blob, preview);
        var from_blob = new StringBuilder ();
        Utils.append_search_part (from_blob, from);
        Utils.append_search_part (from_blob, from_raw);
        var to_blob = new StringBuilder ();
        Utils.append_search_part (to_blob, to);
        Utils.append_search_part (to_blob, to_raw);
        Utils.append_search_part (to_blob, cc);
        Utils.append_search_part (to_blob, cc_raw);
        Utils.append_search_part (to_blob, list_address);

        var flags = info.get_flags ();
        var flagged = uses_outlook_flag_semantics (account)
            ? info_has_active_followup (info)
            : (flags & Camel.MessageFlags.FLAGGED) != 0;
        var important = folder.kind == FolderKind.IMPORTANT
            || (uses_outlook_flag_semantics (account) && (flags & Camel.MessageFlags.FLAGGED) != 0);

        return new Message () {
            uid = uid,
            subject = subject,
            from = from,
            to = to,
            cc = cc,
            to_header = to_header,
            cc_header = cc_header,
            from_blob = from_blob.str,
            to_blob = to_blob.str,
            list_address = list_address,
            date = date,
            seen = (flags & Camel.MessageFlags.SEEN) != 0,
            flagged = flagged,
            important = important,
            has_attachment = (flags & Camel.MessageFlags.ATTACHMENTS) != 0,
            preview = preview,
            folder_name = folder.name,
            folder_full_name = folder.full_name,
            outgoing = outgoing,
            msgid_hash = info.get_message_id (),
            msgid_refs = msgid_refs_from_info (info),
            conversation_key = conversation_key_from_info (info),
            search_blob = blob.str,
        };
    }

    private static Message message_from_mime (
        string uid,
        Camel.MimeMessage mime,
        Folder folder,
        string body
    ) {
        var subject = mime.get_subject ();
        if (subject == null || subject.length == 0)
            subject = _("(No subject)");

        int offset = 0;
        int64 date = (int64) mime.get_date (out offset);
        if (date <= 0)
            date = new DateTime.now_local ().to_unix ();

        var from = Utils.format_internet_address (mime.get_from ());
        var to = Utils.format_internet_address (mime.get_recipients (Camel.RECIPIENT_TYPE_TO));
        var cc = Utils.format_internet_address (mime.get_recipients (Camel.RECIPIENT_TYPE_CC));
        var preview = Utils.sanitize_message_preview (body);
        if (preview != null && preview.length > 140)
            preview = preview.substring (0, 140);

        var msgid = mime.get_message_id ();
        var medium = (Camel.Medium) mime;
        var from_display = from.length > 0 ? Utils.display_address (from) : from;
        var to_display = Utils.display_address_list (to);
        var cc_display = Utils.display_address_list (cc);
        var to_header = to.length > 0 ? to : null;
        var cc_header = cc.length > 0 ? cc : null;
        var blob = new StringBuilder ();
        Utils.append_search_part (blob, subject);
        Utils.append_search_part (blob, from);
        Utils.append_search_part (blob, to);
        Utils.append_search_part (blob, cc);
        Utils.append_search_part (blob, body);
        var from_blob = new StringBuilder ();
        Utils.append_search_part (from_blob, from_display);
        Utils.append_search_part (from_blob, from);
        var to_blob = new StringBuilder ();
        Utils.append_search_part (to_blob, to_display);
        Utils.append_search_part (to_blob, to);
        Utils.append_search_part (to_blob, cc_display);
        Utils.append_search_part (to_blob, cc);
        return new Message () {
            uid = uid,
            subject = subject,
            from = from_display,
            to = to_display,
            cc = cc_display,
            to_header = to_header,
            cc_header = cc_header,
            from_blob = from_blob.str,
            to_blob = to_blob.str,
            list_address = to_display,
            date = date,
            seen = true,
            has_attachment = mime.has_attachment (),
            preview = preview,
            folder_name = folder.name,
            folder_full_name = folder.full_name,
            outgoing = true,
            msgid_hash = msgid != null && msgid.length > 0
                ? hash_message_id (msgid, true)
                : 0,
            msgid_refs = hashes_from_id_headers (
                medium.get_header ("In-Reply-To"),
                medium.get_header ("References")
            ),
            conversation_key = conversation_key_from_headers (
                medium.get_header ("Conversation-ID") ?? medium.get_header ("X-Conversation-ID"),
                medium.get_header ("X-GM-THRID"),
                medium.get_header ("Thread-Index")
            ),
            local_only = uid.has_prefix ("local-sent-") || uid.has_prefix ("local-draft-"),
            search_blob = blob.str,
            important = MessageContent.mime_has_high_priority (mime),
        };
    }

    /* Header lists use Camel.MessageInfo only. Never open full MIME here —
     * get_message_cached on Archive with bodies on disk multiplies into
     * multi-GB RSS during deep sync collect waves. */
    private static uint64[] msgid_refs_from_info (Camel.MessageInfo info) {
        var seen = new HashTable<string, uint8> (str_hash, str_equal);
        var list = new Array<uint64> ();

        unowned GLib.Array<uint64>? refs = info.get_references ();
        if (refs != null) {
            for (uint i = 0; i < refs.length; i++)
                append_msgid_hash (list, seen, refs.index (i));
        }

        /* Some clients store In-Reply-To / References as RFC 2047
         * encoded-words; Camel summary may miss them — decode from the
         * summary header map only (no MIME load). */
        collect_msgid_hashes (list, seen, info_header (info, "In-Reply-To"));
        collect_msgid_hashes (list, seen, info_header (info, "References"));

        if (list.length == 0)
            return {};

        var copy = new uint64[list.length];
        for (uint i = 0; i < list.length; i++)
            copy[i] = list.index (i);
        return copy;
    }

    private static void append_msgid_hash (
        Array<uint64> list,
        HashTable<string, uint8> seen,
        uint64 hash
    ) {
        if (hash == 0)
            return;
        var key = hash.to_string ();
        if (seen.contains (key))
            return;
        seen.set (key, 1);
        list.append_val (hash);
    }

    private static string? conversation_key_from_info (Camel.MessageInfo info) {
        var conversation_id = info_header (info, "Conversation-ID");
        if (conversation_id == null || conversation_id.strip ().length == 0)
            conversation_id = info_header (info, "X-Conversation-ID");
        return conversation_key_from_headers (
            conversation_id,
            info_header (info, "X-GM-THRID"),
            info_header (info, "Thread-Index")
        );
    }

    private static string? info_header (Camel.MessageInfo info, string name) {
        var value = info.get_user_header (name);
        if (value != null && value.strip ().length > 0)
            return value;
        var headers = info.get_headers ();
        if (headers == null)
            return null;
        return headers.get_named (Camel.CompareType.INSENSITIVE, name);
    }

    private static string? conversation_key_from_headers (
        string? conversation_id,
        string? gm_thrid,
        string? thread_index
    ) {
        var cid = unfold_header (conversation_id);
        if (cid.length > 0)
            return "cid:%s".printf (cid.casefold ());

        var gm = unfold_header (gm_thrid);
        if (gm.length > 0)
            return "gm:%s".printf (gm);

        var root = thread_index_root (thread_index);
        if (root != null)
            return "ti:%s".printf (root);
        return null;
    }

    private static string? thread_index_root (string? raw) {
        var compact = compact_header (raw);
        if (compact.length == 0)
            return null;

        uint8[] decoded = Base64.decode (compact);
        if (decoded.length < 22)
            return null;

        var root = new uint8[22];
        for (int i = 0; i < 22; i++)
            root[i] = decoded[i];
        return Base64.encode (root);
    }

    private static uint64[] hashes_from_id_headers (string? in_reply_to, string? references) {
        var seen = new HashTable<string, uint8> (str_hash, str_equal);
        var list = new Array<uint64> ();
        collect_msgid_hashes (list, seen, in_reply_to);
        collect_msgid_hashes (list, seen, references);
        if (list.length == 0)
            return {};

        var copy = new uint64[list.length];
        for (uint i = 0; i < list.length; i++)
            copy[i] = list.index (i);
        return copy;
    }

    private static void collect_msgid_hashes (
        Array<uint64> list,
        HashTable<string, uint8> seen,
        string? raw
    ) {
        if (raw == null || raw.length == 0)
            return;

        var text = decode_identity_header (raw);
        if (text.length == 0)
            return;

        int i = 0;
        bool found = false;
        while (i < text.length) {
            var start = text.index_of_char ('<', i);
            if (start < 0)
                break;
            var end = text.index_of_char ('>', start + 1);
            if (end < 0)
                break;
            found = true;
            add_msgid_hash (list, seen, text.substring (start, end - start + 1));
            i = end + 1;
        }
        if (!found)
            add_msgid_hash (list, seen, text);
    }

    private static string decode_identity_header (string raw) {
        // Decode RFC 2047 encoded-words first so =3C...=3E become <...>.
        var decoded = Camel.header_decode_string (raw, "UTF-8");
        if (decoded != null && decoded.length > 0)
            return unfold_header (decoded);
        return unfold_header (raw);
    }

    private static void add_msgid_hash (
        Array<uint64> list,
        HashTable<string, uint8> seen,
        string raw
    ) {
        var id = unfold_header (raw);
        if (id.length == 0)
            return;
        var hash = hash_message_id (id, true);
        append_msgid_hash (list, seen, hash);
    }
}
