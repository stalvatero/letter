/* Mail.Window — message body loading, folder counts and headings, placeholders, thread list. */

public partial class Mail.Window {
    private async void load_message_body (Message message) {
        this.body_cancellable?.cancel ();
        this.body_cancellable = new Cancellable ();
        var cancellable = this.body_cancellable;
        var account = this.selected_account;
        var folder = folder_for_message (message);
        if (this.mail_session == null || account == null || folder == null)
            return;

        var outbox_id = outbox_id_from_message (message);
        if (outbox_id != null) {
            var app = get_application () as Application;
            var item = app?.outbox?.load_outbox_item (outbox_id);
            if (item == null)
                return;
            var attachments = app.outbox.load_outbox_attachments (item);
            var content = new MessageContent () {
                uid = message.uid,
                subject = item.display_subject,
                from = item.last_error ?? _("Outbox"),
                to = item.to,
                cc = item.cc.length > 0 ? item.cc : null,
                bcc = item.bcc.length > 0 ? item.bcc : null,
                html = item.html.length > 0 ? item.html : item.plain,
                plain_text = item.plain,
                date = item.updated_us / 1000000,
                attachments = attachments,
                message_id = item.reply_message_id,
                in_reply_to = item.reply_in_reply_to,
            };
            this.open_content = content;
            this.message_reader.show_content (content, true);
            this.reader_bin.child = this.reader_pane;
            note_opened_message_attachments (message, content);
            update_message_actions ();
            return;
        }

        bind_reader_mailbox ();
        var cached = this.mail_session.peek_body (account, folder, message.uid);
        if (cached != null && !cached.body_incomplete) {
            hydrate_content_thread_fields (message, cached);
            this.open_content = cached;
            this.message_reader.show_content (cached, message.outgoing);
            this.reader_bin.child = this.reader_pane;
            note_body_preview (message, cached);
            note_opened_message_attachments (message, cached);
            update_message_actions ();
            schedule_mark_seen (account, folder, message);
            prefetch_thread_bodies.begin (message);
            check_meeting_after_show.begin (account, folder, message, cached);
            if (graph_body_needs_attachments (account, message, cached))
                hydrate_graph_attachments_progressive.begin (account, folder, message, cached, cancellable);
            return;
        }

        /* Prefer disk Camel/Graph cache before waiting on an align slice — 15GB of
         * Archivio bodies should open immediately without “Aligning…”. */
        try {
            var from_disk = yield this.mail_session.try_load_body_from_disk (
                account,
                folder,
                message.uid,
                cancellable
            );
            if (cancellable.is_cancelled () || this.open_message_uid != message.uid)
                return;
            if (from_disk != null) {
                hydrate_content_thread_fields (message, from_disk);
                this.open_content = from_disk;
                this.message_reader.show_content (from_disk, message.outgoing);
                this.reader_bin.child = this.reader_pane;
                note_body_preview (message, from_disk);
                note_opened_message_attachments (message, from_disk);
                update_message_actions ();
                schedule_mark_seen (account, folder, message);
                prefetch_thread_bodies.begin (message);
                check_meeting_after_show.begin (account, folder, message, from_disk);
                if (graph_body_needs_attachments (account, message, from_disk))
                    hydrate_graph_attachments_progressive.begin (
                        account, folder, message, from_disk, cancellable
                    );
                return;
            }
        } catch (Error e) {
            if (Utils.is_cancelled_error (e) || cancellable.is_cancelled ())
                return;
            debug ("Disk body probe “%s”: %s", folder.name, e.message);
        }

        this.message_reader.show_loading (message);
        this.reader_bin.child = this.reader_pane;
        set_message_actions_enabled (false);

        this.body_fetch_active = true;
        Utils.sync_log ("body fetch — “%s” uid %s".printf (folder.name, message.uid));
        GraphBodyWorker? i5_worker = null;
        if (account.backend_name == "letter-graph"
            && this.mail_session is RoutingMailBackend) {
            i5_worker = ((RoutingMailBackend) this.mail_session).graph_body_worker (account);
            i5_worker?.begin_interactive ();
        }
        uint status_token = 0;
        /* Regole Globali R5.2 — soft 60s toast, hard 120s cancel. */
        var body_t0 = get_monotonic_time ();
        var soft_toasted = false;
        uint hard_timeout_id = Timeout.add_seconds (120, () => {
            if (!cancellable.is_cancelled ()) {
                Utils.sync_log ("body fetch hard timeout 120s — cancel");
                cancellable.cancel ();
            }
            return Source.REMOVE;
        });
        try {
            MessageContent? content = null;
            var letter_graph = account.backend_name == "letter-graph";
            /* A just-moved IMAP row keeps the source UID until the server
             * copy lands. That FETCH is empty for several seconds. */
            var attempts = message.local_only ? 24 : 8;
            for (int attempt = 0; attempt < attempts && content == null; attempt++) {
                if (cancellable.is_cancelled () || this.open_message_uid != message.uid)
                    return;

                /* Camel header walks hold the store — wait (or yield). Graph
                 * body uses its own HTTP thread: do not block I5 on Archive
                 * until-done (P0.2). Optionally checkpoint a Graph until-done
                 * so Soup capacity goes to the open message. */
                if (this.camel_align_busy && letter_graph
                    && this.camel_align_until_done
                    && !this.camel_align_user_force
                    && this.camel_align_cancellable != null
                    && !this.camel_align_cancellable.is_cancelled ()) {
                    Utils.sync_log (
                        "body fetch preempts graph until-done “%s” — page checkpoint kept".printf (
                            this.camel_align_name ?? "?"
                        )
                    );
                    this.camel_align_cancellable.cancel ();
                } else if (this.camel_align_busy && !letter_graph) {
                    if (status_token == 0)
                        status_token = show_sync_status (_("Loading message…"));
                    /* Same stop the 300 s timer and send already make: a
                     * long until-done walk ends on its last saved page and
                     * resumes from there after the open. Never a manual
                     * Update Folder, the folder on screen, or during send. */
                    if (this.camel_align_until_done
                        && !this.camel_align_user_force
                        && !this.send_in_progress
                        && this.camel_align_full_name != folder.full_name
                        && this.camel_align_cancellable != null
                        && !this.camel_align_cancellable.is_cancelled ()) {
                        this.sync_yielded_for_open = true;
                        Utils.sync_log (
                            "body fetch interrupts header sync “%s” — page checkpoint kept".printf (
                                this.camel_align_name ?? "?"
                            )
                        );
                        this.camel_align_cancellable.cancel ();
                    }
                    Utils.sync_log_detail (
                        "body fetch waits — headers “%s” still open".printf (
                            this.camel_align_name ?? "?"
                        )
                    );
                    while (this.camel_align_busy
                        && !cancellable.is_cancelled ()
                        && this.open_message_uid == message.uid) {
                        if (!soft_toasted
                            && (get_monotonic_time () - body_t0) > 60 * TimeSpan.SECOND) {
                            soft_toasted = true;
                            this.toast_overlay.add_toast (new Adw.Toast (
                                _("Still loading this message…")
                            ) {
                                timeout = 4,
                            });
                        }
                        Timeout.add (200, load_message_body.callback);
                        yield;
                    }
                    if (cancellable.is_cancelled () || this.open_message_uid != message.uid)
                        return;
                    var after = this.mail_session.peek_body (account, folder, message.uid);
                    if (after != null && !after.is_unready_shell ()) {
                        content = after;
                        break;
                    }
                }

                if (status_token == 0)
                    status_token = show_sync_status (_("Loading message…"));
                if (!soft_toasted
                    && (get_monotonic_time () - body_t0) > 60 * TimeSpan.SECOND) {
                    soft_toasted = true;
                    this.toast_overlay.add_toast (new Adw.Toast (
                        _("Still loading this message…")
                    ) {
                        timeout = 4,
                    });
                }
                try {
                    content = yield this.mail_session.load_message (
                        account,
                        folder,
                        message.uid,
                        cancellable
                    );
                    if (content.is_unready_shell () && !content.shell_confirmed)
                        content = null;
                } catch (Error e) {
                    if (cancellable.is_cancelled () || this.open_message_uid != message.uid)
                        return;
                    if (Utils.is_cancelled_error (e))
                        return;
                    var syncing = e.message == _(
                        "This message is still syncing with the server. Try again in a moment."
                    );
                    if (syncing && yield open_moved_copy (account, folder, message, cancellable))
                        return;
                    var busy = this.camel_align_busy || this.folder_sync_active
                        || this.startup_sync_active || this.scheduled_sync_active;
                    if (syncing && (message.local_only || busy) && attempt + 1 < attempts) {
                        Timeout.add (500, load_message_body.callback);
                        yield;
                        continue;
                    }
                    if (syncing && !message.local_only)
                        e = new IOError.NOT_FOUND (
                            _("This copy is no longer on the server.")
                        );
                    throw e;
                }

                if (content == null) {
                    var busy = this.camel_align_busy || this.folder_sync_active
                        || this.startup_sync_active || this.scheduled_sync_active;
                    if ((message.local_only || busy) && attempt + 1 < attempts) {
                        Timeout.add (400, load_message_body.callback);
                        yield;
                        continue;
                    }
                    throw new IOError.NOT_FOUND (
                        _("This message is still syncing with the server. Try again in a moment.")
                    );
                }
            }
            if (cancellable.is_cancelled () || this.open_message_uid != message.uid || content == null)
                return;

            hydrate_content_thread_fields (message, content);
            this.open_content = content;
            this.message_reader.show_content (content, message.outgoing);
            note_body_preview (message, content);
            note_opened_message_attachments (message, content);
            update_message_actions ();
            schedule_mark_seen (account, folder, message);
            prefetch_thread_bodies.begin (message);
            Utils.sync_log ("body fetch finished “%s”".printf (folder.name));
            if (graph_body_needs_attachments (account, message, content))
                hydrate_graph_attachments_progressive.begin (
                    account, folder, message, content, cancellable
                );
        } catch (Error e) {
            if (cancellable.is_cancelled () || this.open_message_uid != message.uid) {
                if (this.open_message_uid == message.uid
                    && (get_monotonic_time () - body_t0) >= 120 * TimeSpan.SECOND) {
                    this.open_content = null;
                    var msg = _("Could not load this message in time. Try again.");
                    this.message_reader.show_error (msg);
                    this.toast_overlay.add_toast (new Adw.Toast (msg) {
                        timeout = 5,
                    });
                }
                return;
            }
            if (Utils.is_cancelled_error (e))
                return;

            this.open_content = null;
            this.message_reader.show_error (e.message);
            this.toast_overlay.add_toast (new Adw.Toast (e.message) {
                timeout = 5,
            });
        } finally {
            if (hard_timeout_id != 0)
                Source.remove (hard_timeout_id);
            this.body_fetch_active = false;
            i5_worker?.end_interactive ();
            if (status_token != 0)
                hide_sync_status (status_token);
            if (this.sync_yielded_for_open)
                schedule_resume_after_open ();
        }
    }

    /* Give the reader a moment (the user may open the next message), then
     * resume the header walk from its saved page — as after a send. */
    private void schedule_resume_after_open () {
        Timeout.add_seconds (2, () => {
            if (this.tearing_down || this.body_fetch_active || !this.sync_yielded_for_open)
                return Source.REMOVE;
            this.sync_yielded_for_open = false;
            Utils.sync_log ("header sync resumes after open");
            if (this.mail_check_parked || this.mail_check_wanted)
                flush_parked_mail_check ();
            else
                schedule_mail_check.begin (false);
            return Source.REMOVE;
        });
    }

    /* IMAP headers only guess attachments from Content-Type; opening the MIME
     * is authoritative. Promote the list paperclip on every Message copy with
     * this UID (cache + conversation may not share the open-message instance). */
    private void note_opened_message_attachments (Message message, MessageContent content) {
        var has = content.attachments != null && content.attachments.length > 0;
        if (!has)
            return;

        var uid = message.uid;
        var folder_name = message.folder_full_name;
        var account = this.selected_account;
        var folder = folder_for_message (message) ?? this.selected_folder;
        var changed = false;

        if (!message.has_attachment) {
            message.has_attachment = true;
            changed = true;
        }

        if (account != null && folder != null && uid != null) {
            var cache = this.message_cache.get (message_cache_key (account, folder));
            if (cache != null) {
                for (uint i = 0; i < cache.length; i++) {
                    if (cache[i].uid != uid)
                        continue;
                    if (cache[i].has_attachment)
                        continue;
                    cache[i].has_attachment = true;
                    changed = true;
                }
                if (changed)
                    queue_header_list_cache_save (account, folder, cache);
            }
        }

        for (uint i = 0; i < this.message_store.n_items; i++) {
            var conversation = this.message_store.get_item (i) as Conversation;
            if (conversation == null)
                continue;
            var touch = false;
            for (uint m = 0; m < conversation.messages.length; m++) {
                var listed = conversation.messages[m];
                if (listed.uid != uid)
                    continue;
                if (folder_name != null && listed.folder_full_name != null
                    && listed.folder_full_name != folder_name)
                    continue;
                if (!listed.has_attachment) {
                    listed.has_attachment = true;
                    changed = true;
                }
                touch = true;
            }
            if (touch)
                conversation.refresh ();
        }

        if (changed)
            debug ("list paperclip on for uid %s", uid ?? "?");
    }

    /* M365 moves change the item id. The optimistic Archive row keeps the
     * Inbox id; Graph may later tip the new id without dropping the old one
     * (large-folder shrink guard). Open the live twin by Message-ID. */
    private async bool open_moved_copy (
        Account account,
        Folder folder,
        Message ghost,
        Cancellable cancellable
    ) {
        if (ghost.msgid_hash == 0 || this.mail_session == null)
            return false;
        var cache = this.message_cache.get (message_cache_key (account, folder));
        if (cache == null)
            return false;

        Message? twin = null;
        for (uint i = 0; i < cache.length; i++) {
            var candidate = cache[i];
            if (candidate.uid == null || candidate.uid.length == 0)
                continue;
            if (candidate.uid == ghost.uid)
                continue;
            if (candidate.msgid_hash != ghost.msgid_hash)
                continue;
            twin = candidate;
            break;
        }
        if (twin == null)
            return false;

        MessageContent? content = null;
        try {
            content = yield this.mail_session.load_message (
                account,
                folder,
                twin.uid,
                cancellable
            );
            if (content != null && content.is_unready_shell () && !content.shell_confirmed)
                content = null;
        } catch (Error e) {
            if (Utils.is_cancelled_error (e) || cancellable.is_cancelled ())
                return false;
            debug ("Moved copy “%s” uid=%s: %s", folder.name, twin.uid, e.message);
            return false;
        }
        if (content == null || cancellable.is_cancelled () || this.open_message_uid != ghost.uid)
            return false;

        var want_flag = ghost.flagged;
        var ghost_uid = ghost.uid;
        this.mail_session.rekey_body (account, folder, ghost_uid, folder, twin.uid);
        this.mail_session.retire_moved_uid (account, folder, ghost_uid);
        remove_from_folder_cache (account, folder, ghost_uid);
        remove_from_search_results (ghost_uid, folder.full_name);
        if (folder.total > 0)
            folder.total--;
        refresh_folder_badge (folder);

        if (this.open_conversation != null) {
            this.open_conversation.remove_uid (ghost_uid, folder.full_name);
            this.open_conversation.add_message (twin);
            this.open_conversation.refresh ();
            fill_thread_list (this.open_conversation, twin);
        }

        if (want_flag && !twin.flagged) {
            twin.flagged = true;
            var uids = new GenericArray<string> ();
            uids.add (twin.uid);
            this.mail_session.set_uids_flagged.begin (
                account,
                folder,
                uids,
                true,
                (obj, res) => {
                    try {
                        this.mail_session.set_uids_flagged.end (res);
                    } catch (Error e) {
                        debug ("Could not copy bookmark to moved id: %s", e.message);
                    }
                }
            );
        }

        var after = this.message_cache.get (message_cache_key (account, folder));
        if (after != null)
            persist_trusted_header_list_now (account, folder, after);

        this.open_message = twin;
        this.open_message_uid = twin.uid;
        this.open_content = content;
        this.message_reader.show_content (content, twin.outgoing);
        update_message_actions ();
        schedule_mark_seen (account, folder, twin);
        prefetch_thread_bodies.begin (twin);
        Utils.sync_log (
            "open moved copy “%s” %s → %s".printf (folder.name, ghost_uid, twin.uid)
        );
        return true;
    }

    private async void prefetch_thread_bodies (Message opened) {
        var conversation = this.open_conversation;
        var account = this.selected_account;
        if (this.mail_session == null || account == null || conversation == null)
            return;
        if (this.open_message_uid != opened.uid)
            return;

        for (uint i = 0; i < conversation.messages.length; i++) {
            if (this.open_message_uid != opened.uid)
                return;

            var message = conversation.messages[i];
            if (message.uid == opened.uid)
                continue;
            var folder = folder_for_message (message);
            if (folder == null)
                continue;
            if (this.mail_session.peek_body (account, folder, message.uid) != null)
                continue;

            try {
                yield this.mail_session.load_message (account, folder, message.uid, null);
            } catch (Error e) {
                debug ("Could not prefetch conversation message: %s", e.message);
            }
        }
    }

    private void mark_message_seen (Message message, Folder folder) {
        var was_unseen = !message.seen;
        message.seen = true;
        if (was_unseen && folder.unread > 0)
            folder.unread--;
        refresh_folder_badge (folder);
        if (this.open_conversation != null) {
            this.open_conversation.refresh ();
            var selected = this.open_message ?? message;
            fill_thread_list (this.open_conversation, selected);
        }
    }

    /**
     * When refreshing the sidebar tree, do not replace IMAP STATUS totals with
     * a shorter on-disk header tip (Important 9873 → 2500).
     */
    private void merge_folder_tree_counts (Account? account, Folder dest, Folder incoming) {
        if (incoming.server_total >= 0)
            dest.server_total = int.max (dest.server_total, incoming.server_total);
        if (incoming.server_unread >= 0)
            dest.server_unread = int.max (dest.server_unread, incoming.server_unread);
        dest.unread = incoming.unread;
        dest.total = incoming.total;
        if (dest.server_total > dest.total)
            dest.total = dest.server_total;
        if (dest.server_unread > dest.unread)
            dest.unread = dest.server_unread;
        if (account == null || this.mail_session == null)
            return;

        var cached = this.message_cache.get (message_cache_key (account, dest));
        if (cached == null)
            return;

        int listed_total;
        int listed_unread;
        message_counts (cached, out listed_total, out listed_unread);
        apply_folder_counts_from_list (
            account, dest, listed_total, listed_unread, cached.length
        );
    }

    /**
     * Sidebar + heading counts: IMAP STATUS / EXISTS is the mailbox size.
     * A partial header tip (LIST_HEADER_CAP 2500) must never publish as total.
     */
    private void apply_folder_counts_from_list (
        Account account,
        Folder folder,
        int listed_total,
        int listed_unread,
        uint listed_length
    ) {
        int remote_total = -1;
        int remote_unread = -1;
        var have_remote = this.mail_session != null
            && this.mail_session.peek_folder_remote_counts (
                account, folder, out remote_total, out remote_unread
            );
        var graph_counts = account.backend_name == "letter-graph";
        if (have_remote) {
            /* Graph totalItemCount is real — allow decrease after Outlook moves.
             * Camel FolderInfo still only ratchets up (untrusted local summary). */
            if (graph_counts || remote_total > folder.server_total)
                folder.server_total = remote_total;
            if (graph_counts || remote_unread > folder.server_unread)
                folder.server_unread = remote_unread;
        }
        var floor_total = folder.server_total;
        var floor_unread = folder.server_unread;
        if (!graph_counts && floor_total > (int) listed_length) {
            folder.total = floor_total;
            folder.unread = floor_unread >= 0 ? floor_unread : listed_unread;
            return;
        }
        /* Full tip (or small folder): list is authoritative for totals, but
         * never shrink below a known STATUS floor (Camel path). Graph trusts
         * the list when it covers the remote count, else uses Graph totals. */
        if (graph_counts) {
            if (floor_total >= 0 && floor_total > listed_total
                && (int) listed_length < floor_total) {
                /* List still catching up — show Graph totalItemCount. */
                folder.total = floor_total;
                folder.unread = floor_unread >= 0 ? floor_unread : listed_unread;
                return;
            }
            if (floor_total >= 0 && (int) listed_length > floor_total) {
                /* Local ghosts (optimistic / pre-move ids) above Graph count —
                 * never advertise more than the server. */
                folder.total = floor_total;
                folder.unread = floor_unread >= 0
                    ? int.min (listed_unread, floor_unread)
                    : listed_unread;
                return;
            }
            folder.total = listed_total;
            folder.unread = listed_unread;
            return;
        }
        if (floor_total > listed_total) {
            folder.total = floor_total;
            folder.unread = floor_unread >= 0 ? floor_unread : listed_unread;
            return;
        }
        folder.total = listed_total;
        folder.unread = listed_unread;
    }

    private string folder_counts_label (Folder folder) {
        var unread_n = int.max (folder.unread, 0);
        var total_n = int.max (folder.total, 0);
        var graph_counts = this.selected_account != null
            && this.selected_account.backend_name == "letter-graph";
        /* Graph: do not inflate the label with a stale high-water server_total. */
        if (!graph_counts && folder.server_total > total_n)
            total_n = folder.server_total;
        if (!graph_counts && folder.server_unread > unread_n)
            unread_n = folder.server_unread;
        var unread = ngettext ("%d unread", "%d unread", unread_n).printf (unread_n);
        var total = ngettext ("%d message", "%d messages", total_n).printf (total_n);
        return "%s · %s".printf (unread, total);
    }

    private void update_folder_heading (Folder folder, uint shown) {
        if (!is_current_folder (folder))
            return;

        this.conversation_title.title = folder.name;
        if (this.search_text.length > 0) {
            var count = (int) shown;
            this.conversation_title.subtitle = ngettext (
                "%d match",
                "%d matches",
                count
            ).printf (count);
        } else {
            this.conversation_title.subtitle = folder_counts_label (folder);
        }
        apply_offline_heading ();
    }

    private void show_folder_loading () {
        this.no_folders_page.icon_name = null;
        this.no_folders_page.paintable = this.folder_spinner;
        this.folder_bin.child = this.no_folders_page;
    }

    private void show_folder_status (string title, string description) {
        this.no_folders_page.paintable = null;
        this.no_folders_page.icon_name = Utils.icon ("folder-symbolic");
        this.no_folders_page.title = title;
        this.no_folders_page.description = Markup.escape_text (description);
        this.folder_bin.child = this.no_folders_page;
    }

    private void on_headers_arrived (Account account, Folder folder, GenericArray<Message> headers) {
        if (!is_current_account (account) || headers.length == 0)
            return;
        if (this.search_text.length > 0)
            return;
        /* Partial walk: paint what is already here. The finished align still
         * replaces the list when the server check ends. */
        store_folder_messages (account, folder, headers, null, true, false, false, false);
    }

    private bool folder_waiting_for_cache (Folder folder) {
        return folder.total > 0 || folder.unread > 0 || this.mailbox_bootstrapping;
    }

    private void show_folder_cache_align_loading (Folder folder) {
        show_conversation_loading (
            _("Aligning local cache"),
            _("Loading “%s” to match the server. This can take a while on large mailboxes — please wait until the sync finishes.").printf (folder.name)
        );
    }

    private void show_conversation_loading (string title, string description) {
        clear_search_empty_actions ();
        this.conversation_page.icon_name = null;
        this.conversation_page.paintable = this.conversation_spinner;
        this.conversation_page.title = title;
        this.conversation_page.description = Markup.escape_text (description);
        show_list_placeholder ();
    }

    private void show_conversation_placeholder (string title, string description) {
        clear_search_empty_actions ();
        this.conversation_page.paintable = null;
        this.conversation_page.icon_name = Utils.icon ("mail-unread-symbolic");
        this.conversation_page.title = title;
        this.conversation_page.description = Markup.escape_text (description);
        show_list_placeholder ();
        show_reader_empty ();
    }

    private void show_list_placeholder () {
        if (this.list_bin.child != this.list_pane)
            this.list_bin.child = this.list_pane;
        this.list_body.child = this.conversation_page;
    }

    private void show_reader_empty () {
        this.thread_revealer.reveal_child = false;
        this.thread_list.remove_all ();
        this.open_conversation = null;
        this.reader_page.icon_name = Utils.icon ("mail-unread-symbolic");
        this.reader_page.title = _("Select a Message");
        this.reader_page.description = _("Choose a message from the list to read it.");
        this.reader_page.child = null;
        this.reader_bin.child = this.reader_page;
        if (this.thread_action_bar != null)
            this.thread_action_bar.visible = false;
    }

    private void fill_thread_list (Conversation conversation, Message selected) {
        this.restoring_thread = true;
        this.thread_list.remove_all ();
        if (conversation.messages.length <= 1) {
            this.thread_revealer.reveal_child = false;
            this.restoring_thread = false;
            update_message_actions ();
            return;
        }

        Gtk.ListBoxRow? match = null;
        for (uint i = 0; i < conversation.messages.length; i++) {
            var row = new ThreadRow (conversation.messages[i], this.search_text.length > 0 ? this.search_tokens : null);
            connect_thread_context (row, conversation);
            this.thread_list.append (row);
            if (row.message.uid == selected.uid
                && (row.message.folder_full_name ?? "") == (selected.folder_full_name ?? ""))
                match = row;
        }

        this.thread_revealer.reveal_child = true;
        if (match != null)
            this.thread_list.select_row (match);
        this.restoring_thread = false;
        queue_thread_scroll (match);
        update_message_actions ();
    }

    private void queue_thread_scroll (Gtk.ListBoxRow? row) {
        if (this.thread_scroll_source != 0)
            Source.remove (this.thread_scroll_source);
        this.thread_scroll_source = Idle.add (() => {
            this.thread_scroll_source = 0;
            scroll_thread_to_row (row);
            this.thread_scroll_source = Timeout.add (50, () => {
                this.thread_scroll_source = 0;
                scroll_thread_to_row (row);
                return Source.REMOVE;
            });
            return Source.REMOVE;
        });
    }

    private void scroll_thread_to_row (Gtk.ListBoxRow? row) {
        var adj = this.thread_scroll.get_vadjustment ();
        var max_scroll = adj.upper - adj.page_size;
        if (max_scroll < adj.lower)
            max_scroll = adj.lower;
        if (row == null) {
            adj.value = max_scroll;
            return;
        }

        Graphene.Rect bounds;
        if (!row.compute_bounds (this.thread_list, out bounds)) {
            adj.value = max_scroll;
            return;
        }

        var target = bounds.origin.y + bounds.size.height - adj.page_size;
        if (target < adj.lower)
            target = adj.lower;
        if (target > max_scroll)
            target = max_scroll;
        adj.value = target;
    }

    private void on_thread_row_selected (Gtk.ListBoxRow? row) {
        if (this.restoring_thread)
            return;

        var thread_row = row as ThreadRow;
        if (thread_row == null)
            return;

        var message = thread_row.message;
        if (this.open_message_uid == message.uid
            && this.open_message != null
            && (this.open_message.folder_full_name ?? "") == (message.folder_full_name ?? ""))
            return;

        this.open_message_uid = message.uid;
        this.open_message = message;
        cancel_mark_seen ();
        this.message_reader.hold_white ();
        load_message_body.begin (message);
        update_message_actions ();
    }

    private void on_thread_row_activated (Gtk.ListBoxRow row) {
        var thread_row = row as ThreadRow;
        if (thread_row == null || thread_row.message.is_placeholder)
            return;

        open_message_window.begin (thread_row.message);
    }

    private void on_thread_selection_changed () {
        if (this.restoring_thread)
            return;
        update_message_actions ();
    }

    /* Outlook meeting mail shown from cache: its invitation bar may need
     * one question to Graph. */
    private async void check_meeting_after_show (Account account, Folder folder, Message message, MessageContent content) {
        var routing = this.mail_session as RoutingMailBackend;
        if (routing == null || content.meeting_checked || account.backend_name != "letter-graph")
            return;
        var changed = yield routing.check_graph_meeting (account, folder, message.uid, content, null);
        if (changed && this.open_message_uid == message.uid)
            this.message_reader.show_invitation (content.invitation);
    }
}
