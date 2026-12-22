/* Mail.Window — sent and draft handling, compose, reply and forward. */

public partial class Mail.Window {
    private static bool compose_recovery_done;

    /* Reopen messages whose window never closed (crash, power cut). */
    private void restore_unsaved_compose () {
        if (compose_recovery_done)
            return;
        compose_recovery_done = true;
        var app = get_application () as Application;
        if (app == null || this.mail_session == null)
            return;
        var copies = ComposeRecovery.leftovers ();
        for (uint i = 0; i < copies.length; i++) {
            var copy = copies[i];
            Account? account = null;
            for (uint n = 0; n < app.accounts.items.get_n_items (); n++) {
                var a = app.accounts.items.get_item (n) as Account;
                if (a != null && (a.source_uid ?? a.uid) == copy.account_uid) {
                    account = a;
                    break;
                }
            }
            account = account ?? this.selected_account;
            Utils.sync_log ("compose recovery — reopening an unsaved message");
            var compose = new ComposeWindow (
                app,
                this.mail_session,
                app.accounts,
                account,
                copy.to,
                copy.cc,
                copy.subject,
                copy.content (),
                copy.is_forward,
                copy.bcc,
                true
            );
            compose.adopt_compose_id (copy.id);
            var thread = copy.thread_parent ();
            if (thread != null)
                compose.set_thread_parent (thread);
            if (copy.attachments.length > 0)
                compose.attach_pending_files (copy.attachments);
            compose.present ();
            compose.mark_recovered ();
        }
    }
    private void on_message_sent (Account account, Message? sent) {
        if (sent == null || !is_current_account (account))
            return;

        var shown = sent;
        /* Tie the local Sent copy to the open message immediately — do not wait
         * for a Sent folder tip before conversation extras can see the keys. */
        link_sent_to_open_message (shown);

        var sent_folder = find_folder_kind (FolderKind.SENT);
        if (sent_folder != null) {
            shown.folder_full_name = sent_folder.full_name;
            shown.folder_name = sent_folder.name;
            var key = message_cache_key (account, sent_folder);
            var cache = this.message_cache.get (key);
            if (cache == null) {
                cache = load_header_list_cache (account, sent_folder);
                if (cache == null)
                    cache = new GenericArray<Message> ();
                this.message_cache.set (key, cache);
            }

            var existing = matching_outgoing_send (cache, shown);
            if (existing == null) {
                var next = new GenericArray<Message> ();
                next.add (shown);
                for (uint i = 0; i < cache.length; i++)
                    next.add (cache[i]);
                this.message_cache.set (key, next);
                cache = next;
                bump_folder_total (sent_folder);
            } else {
                Conversation.prune_duplicate_sends (cache);
                shown = existing;
                link_sent_to_open_message (shown);
            }

            touch_message_cache_key (key);
            queue_header_list_cache_save (account, sent_folder, cache);

            if (is_current_folder (sent_folder) && this.search_text.length == 0)
                display_messages (account, sent_folder, cache);

            /* Server UID replaces local-sent-* on the next sync, not a side pump. */
            Utils.sync_log ("sent copy local — server uid on next sync");
        }

        /* Regroup current list so Inbox conversations pick up the Sent copy
         * via extra_thread_messages. */
        queue_conversation_refresh ();

        var conversation = this.open_conversation;
        if (conversation == null)
            return;

        if (!sent_links_conversation (shown, conversation))
            return;

        conversation.add_message (shown);
        conversation.refresh ();
        fill_thread_list (this.open_conversation ?? conversation, this.open_message ?? shown);
    }

    /* Fill missing thread keys only when this send is already a reply of the
     * open message. A new compose has no keys — copying the open message's
     * conversation onto it made the send look like part of that thread until
     * the next folder open rebuilt from the real ids. */
    private void link_sent_to_open_message (Message shown) {
        var parent = this.open_message;
        if (parent == null || parent == shown)
            return;
        if (!sent_belongs_with (shown, parent))
            return;

        if ((shown.conversation_key == null || shown.conversation_key.length == 0)
            && parent.conversation_key != null && parent.conversation_key.length > 0)
            shown.conversation_key = parent.conversation_key;

        if ((parent.conversation_key == null || parent.conversation_key.length == 0)
            && shown.conversation_key != null && shown.conversation_key.length > 0)
            parent.conversation_key = shown.conversation_key;

        var merged = MailCache.union_msgid_refs (shown.msgid_refs, parent.msgid_refs);
        if (parent.msgid_hash != 0)
            merged = MailCache.union_msgid_refs (merged, new uint64[] { parent.msgid_hash });
        if (merged.length > 0)
            shown.msgid_refs = merged;
    }

    private static bool sent_belongs_with (Message shown, Message parent) {
        if (shown.conversation_key != null && shown.conversation_key.length > 0
            && shown.conversation_key == parent.conversation_key)
            return true;
        return refs_overlap (shown, parent);
    }

    private static bool refs_overlap (Message a, Message b) {
        if (a.msgid_hash != 0 && ref_has (b, a.msgid_hash))
            return true;
        if (b.msgid_hash != 0 && ref_has (a, b.msgid_hash))
            return true;
        var left = a.msgid_refs;
        var right = b.msgid_refs;
        if (left == null || right == null)
            return false;
        for (uint i = 0; i < left.length; i++) {
            if (left[i] == 0)
                continue;
            for (uint j = 0; j < right.length; j++) {
                if (left[i] == right[j])
                    return true;
            }
        }
        return false;
    }

    private static bool ref_has (Message message, uint64 hash) {
        var refs = message.msgid_refs;
        if (hash == 0 || refs == null)
            return false;
        for (uint i = 0; i < refs.length; i++) {
            if (refs[i] == hash)
                return true;
        }
        return false;
    }

    private static bool sent_links_conversation (Message sent, Conversation conversation) {
        for (uint i = 0; i < conversation.messages.length; i++) {
            var peer = conversation.messages[i];
            if (Conversation.same_thread (peer, sent))
                return true;
            if (sent.conversation_key != null && sent.conversation_key.length > 0
                && peer.conversation_key == sent.conversation_key)
                return true;
            if (refs_overlap (peer, sent))
                return true;
        }
        return false;
    }

    /* List headers often have conversation_key / msgid before the body cache does. */
    private static void hydrate_content_thread_fields (Message message, MessageContent content) {
        if (content.uid == null || content.uid.length == 0)
            content.uid = message.uid;
        if ((content.conversation_id == null || content.conversation_id.length == 0)
            && message.conversation_key != null
            && message.conversation_key.has_prefix ("cid:")) {
            content.conversation_id = message.conversation_key.substring (4);
        }
        /* IMAP list rows keep INTERNALDATE when Date: fails to parse. The
         * RFC822 body cache only has Date:, so copy the list stamp. */
        if (content.date <= 0 && message.date > 0)
            content.date = message.date;
    }

    /* The open header knows the ancestor hashes. The body of a local sent
     * copy often does not, until a folder align. Stamp them before compose
     * so the next reply or forward stays in the conversation. */
    private static void stamp_reply_ancestors (Message message, MessageContent content) {
        hydrate_content_thread_fields (message, content);
        var chain = MailCache.union_msgid_refs (content.ancestor_refs, message.msgid_refs);
        if (message.msgid_hash != 0)
            chain = MailCache.union_msgid_refs (chain, new uint64[] { message.msgid_hash });
        chain = MailCache.union_msgid_refs (
            chain,
            MailCache.msgid_refs_from_raw_headers (content.in_reply_to, content.references)
        );
        chain = MailCache.union_msgid_refs (
            chain,
            new uint64[] { MailCache.hash_message_id_raw (content.message_id) }
        );
        if (chain.length > 0)
            content.ancestor_refs = chain;
    }

    /**
     * Graph: body may be on disk while file attachments / cid: inlines are
     * still missing — hydrate in background without blocking the reader.
     */
    private static bool graph_body_needs_attachments (
        Account account,
        Message message,
        MessageContent content
    ) {
        if (account.backend_name != "letter-graph")
            return false;
        /* Caches from before attached mails were kept, and the pass that
         * turned signature images into chips. One refetch corrects both. */
        if (content.graph_parts_rev < MessageContent.GRAPH_PARTS_REV)
            return true;
        if (!message.has_attachment)
            return content.inline_images == null
                && content.html != null
                && content.html.contains ("cid:");
        if (content.attachments == null || content.attachments.length == 0)
            return true;
        for (uint i = 0; i < content.attachments.length; i++) {
            var att = content.attachments[i];
            var has_bytes = att.data != null && att.data.get_size () > 0;
            var has_file = att.file != null && att.file.query_exists (null);
            if (!has_bytes && !has_file)
                return true;
        }
        if (content.html != null && content.html.contains ("cid:")
            && (content.inline_images == null || content.inline_images.length == 0))
            return true;
        return false;
    }

    private async void hydrate_graph_attachments_progressive (
        Account account,
        Folder folder,
        Message message,
        MessageContent content,
        Cancellable cancellable
    ) {
        if (this.mail_session == null)
            return;
        this.message_reader.show_attachments_loading ();
        try {
            yield this.mail_session.hydrate_message_attachments (
                account,
                folder,
                message.uid,
                content,
                cancellable
            );
        } catch (Error e) {
            if (Utils.is_cancelled_error (e) || cancellable.is_cancelled ())
                return;
            warning ("Graph attachment hydrate “%s”: %s", message.uid, e.message);
            if (this.open_message_uid == message.uid)
                this.message_reader.apply_attachment_hydrate (content, message.outgoing);
            return;
        }
        if (cancellable.is_cancelled () || this.open_message_uid != message.uid)
            return;
        this.open_content = content;
        note_opened_message_attachments (message, content);
        this.message_reader.apply_attachment_hydrate (content, message.outgoing);
        update_message_actions ();
    }

    private void on_draft_saved (Account account, Message? draft, string? replaced_uid) {
        if (draft == null || !is_current_account (account))
            return;

        var folder = find_folder_kind (FolderKind.DRAFTS);
        if (folder == null)
            return;

        var replaced = replaced_uid != null
            && replaced_uid.length > 0
            && replaced_uid != draft.uid;
        if (replaced) {
            remove_from_folder_cache (account, folder, replaced_uid);
            remove_message_from_list (replaced_uid, folder.full_name);
        }

        draft.folder_full_name = folder.full_name;
        draft.folder_name = folder.name;
        var key = message_cache_key (account, folder);
        var cache = this.message_cache.get (key);
        if (cache == null) {
            cache = load_header_list_cache (account, folder);
            if (cache == null)
                cache = new GenericArray<Message> ();
            this.message_cache.set (key, cache);
        }

        Message? existing = null;
        for (uint i = 0; i < cache.length; i++) {
            if (cache[i].uid == draft.uid
                && (cache[i].folder_full_name ?? "") == (draft.folder_full_name ?? "")) {
                existing = cache[i];
                break;
            }
        }
        if (existing == null) {
            var next = new GenericArray<Message> ();
            next.add (draft);
            for (uint i = 0; i < cache.length; i++) {
                if (replaced && cache[i].uid == replaced_uid)
                    continue;
                /* Drop prior local-draft / twin of this revision. */
                if (cache[i].is_placeholder
                    && cache[i].uid != draft.uid
                    && Conversation.same_outgoing_send (cache[i], draft))
                    continue;
                next.add (cache[i]);
            }
            this.message_cache.set (key, next);
            cache = next;
            /* Replace local→server (or revision→revision) must not inflate the badge. */
            if (!replaced)
                bump_folder_total (folder);
        }

        Conversation.prune_duplicate_sends (cache);
        /* Keep Drafts badge honest after promote / prune. */
        int listed;
        int unread;
        message_counts (cache, out listed, out unread);
        folder.total = listed;
        folder.unread = unread;
        refresh_folder_badge (folder);

        touch_message_cache_key (key);
        queue_header_list_cache_save (account, folder, cache);
        if (is_current_folder (folder) && this.search_text.length == 0)
            display_messages (account, folder, cache);
    }

    private void on_draft_removed (Account account, Folder folder, string uid) {
        if (!is_current_account (account) || uid.length == 0)
            return;

        remove_from_folder_cache (account, folder, uid);
        if (folder.total > 0)
            folder.total--;
        refresh_folder_badge (folder);
        remove_message_from_list (uid, folder.full_name);
    }

    private void bump_folder_total (Folder folder) {
        if (folder.total >= 0)
            folder.total++;
        else
            folder.total = 1;
        refresh_folder_badge (folder);
    }

    private static Message? matching_outgoing_send (GenericArray<Message> cache, Message sent) {
        for (uint i = 0; i < cache.length; i++) {
            if (cache[i].uid == sent.uid
                && (cache[i].folder_full_name ?? "") == (sent.folder_full_name ?? ""))
                return cache[i];
            /* A new local-sent is not an older row with the same subject.
             * The server copy arrives later and is paired by date then. */
            if (sent.msgid_hash != 0 && cache[i].msgid_hash == sent.msgid_hash)
                return cache[i];
        }
        return null;
    }

    private void on_compose () {
        if (this.mail_session == null) {
            this.toast_overlay.add_toast (new Adw.Toast (_("No account is configured to send mail.")) {
                timeout = 4,
            });
            return;
        }

        var app = get_application () as Application;
        if (app == null)
            return;

        if (Utils.sendable_account_count (app.accounts) == 0) {
            this.toast_overlay.add_toast (new Adw.Toast (_("No account is configured to send mail.")) {
                timeout = 4,
            });
            return;
        }

        var compose = new ComposeWindow (app, this.mail_session, app.accounts, this.selected_account);
        compose.present ();
    }

    private void on_compose_to (Recipient recipient) {
        if (this.mail_session == null) {
            this.toast_overlay.add_toast (new Adw.Toast (_("No account is configured to send mail.")) {
                timeout = 4,
            });
            return;
        }

        var app = get_application () as Application;
        if (app == null)
            return;

        if (Utils.sendable_account_count (app.accounts) == 0) {
            this.toast_overlay.add_toast (new Adw.Toast (_("No account is configured to send mail.")) {
                timeout = 4,
            });
            return;
        }

        var compose = new ComposeWindow (
            app,
            this.mail_session,
            app.accounts,
            this.selected_account,
            Utils.format_recipient (recipient)
        );
        compose.present ();
    }

    private void on_forward_image (Attachment attachment) {
        if (this.mail_session == null) {
            this.toast_overlay.add_toast (new Adw.Toast (_("No account is configured to send mail.")) {
                timeout = 4,
            });
            return;
        }

        var app = get_application () as Application;
        if (app == null)
            return;

        if (Utils.sendable_account_count (app.accounts) == 0) {
            this.toast_overlay.add_toast (new Adw.Toast (_("No account is configured to send mail.")) {
                timeout = 4,
            });
            return;
        }

        var compose = new ComposeWindow (
            app,
            this.mail_session,
            app.accounts,
            this.selected_account
        );
        var files = new GenericArray<Attachment> ();
        files.add (attachment);
        compose.attach_pending_files (files);
        compose.present ();
    }

    private void on_reply () {
        compose_from_open (ComposeKind.REPLY);
    }

    private void on_reply_all () {
        compose_from_open (ComposeKind.REPLY_ALL);
    }

    private void on_forward () {
        compose_from_open (ComposeKind.FORWARD);
    }

    private void on_send_again () {
        if (is_outbox_message (this.open_message)) {
            var id = outbox_id_from_message (this.open_message);
            var app = get_application () as Application;
            var item = id != null ? app?.outbox?.load_outbox_item (id) : null;
            if (item != null)
                open_pending_compose (item, true);
            return;
        }
        if (is_draft_message (this.open_message)) {
            edit_draft.begin (this.open_message);
            return;
        }
        compose_from_open (ComposeKind.SEND_AGAIN);
    }

    private void compose_from_open (ComposeKind kind) {
        compose_from_open_async.begin (kind);
    }

    private async void compose_from_open_async (ComposeKind kind) {
        if (this.open_message != null && this.open_content == null)
            yield load_message_body (this.open_message);

        var app = get_application () as Application;
        if (app == null || this.mail_session == null || this.open_content == null)
            return;
        if (this.open_message != null)
            stamp_reply_ancestors (this.open_message, this.open_content);
        if (kind == ComposeKind.SEND_AGAIN
            && this.open_message != null && this.open_message.is_placeholder
            && !is_draft_message (this.open_message))
            return;
        if (kind != ComposeKind.FORWARD && kind != ComposeKind.REPLY_ALL
            && kind != ComposeKind.SEND_AGAIN
            && this.open_message != null && this.open_message.outgoing)
            return;

        string? to = null;
        string? cc = null;
        string? bcc = null;
        string subject;
        var resend = kind == ComposeKind.SEND_AGAIN;
        if (resend) {
            Utils.resend_addresses (this.open_content, out to, out cc, out bcc);
            subject = this.open_content.subject;
            if (subject == _("(No subject)"))
                subject = "";
        } else if (kind == ComposeKind.FORWARD) {
            subject = Utils.forward_subject (this.open_content.subject);
        } else if (kind == ComposeKind.REPLY_ALL) {
            string? self = null;
            if (this.selected_account != null) {
                var identity = this.mail_session.get_identity (this.selected_account);
                self = identity != null ? identity.address : this.selected_account.email;
            }
            Utils.reply_all_addresses (this.open_content, self, out to, out cc);
            subject = Utils.reply_subject (this.open_content.subject);
        } else {
            to = Utils.format_mailbox (
                Utils.display_address (this.open_content.from),
                this.open_content.from_email ?? Utils.email_from_header (this.open_content.from)
            );
            subject = Utils.reply_subject (this.open_content.subject);
        }

        var compose = new ComposeWindow (
            app,
            this.mail_session,
            app.accounts,
            this.selected_account,
            to,
            cc,
            subject,
            this.open_content,
            kind == ComposeKind.FORWARD,
            bcc,
            resend
        );
        compose.present ();
    }
}
