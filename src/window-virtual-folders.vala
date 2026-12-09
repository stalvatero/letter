/* Mail.Window — Bookmarks and Outbox virtual folders. */

public partial class Mail.Window {
    private void show_bookmarked_messages () {
        var account = this.selected_account;
        var folder = ensure_bookmarks_folder ();
        if (account == null)
            return;

        var messages = collect_flagged_messages ();
        folder.total = (int) messages.length;
        int unread = 0;
        for (uint i = 0; i < messages.length; i++) {
            messages[i].show_folder = true;
            if (!messages[i].seen)
                unread++;
        }
        folder.unread = unread;
        refresh_folder_badge (folder);

        if (messages.length == 0) {
            this.message_store.remove_all ();
            var empty_detail = _("Bookmark a message to collect it here. Bookmarks sync with the flag used by Outlook, Gmail, and IMAP.");
            if (account.kind == AccountKind.MICROSOFT
                && Utils.has_microsoft365_mail_backend ()
                && !Utils.microsoft365_maps_outlook_followup ()) {
                empty_detail = _(
                    "This system’s Microsoft 365 mail provider is older than evolution-ews 3.58, so Outlook Flags are not imported into Letter. Use the Flatpak build (bundles 3.58+) or upgrade evolution-ews. Bookmarks you set here still work locally."
                );
            }
            show_conversation_placeholder (_("No Bookmarks"), empty_detail);
            update_folder_heading (folder, 0);
            return;
        }

        GenericArray<Conversation> conversations;
        if (this.conversation_view) {
            conversations = Conversation.group (messages, related_thread_messages (messages));
            for (uint i = 0; i < conversations.length; i++) {
                conversations[i].list_folder = null;
                for (uint j = 0; j < conversations[i].messages.length; j++)
                    conversations[i].messages[j].show_folder = true;
                conversations[i].refresh ();
            }
        } else {
            conversations = Conversation.as_singles (messages);
        }

        var listed = listed_conversations (conversations);
        update_folder_heading (folder, listed.length);
        if (listed.length == 0) {
            this.message_store.remove_all ();
            show_conversation_placeholder (
                _("No Unread Bookmarks"),
                _("Turn off the unread filter to see the rest of this folder.")
            );
            return;
        }

        show_conversation_list (listed);
    }

    private GenericArray<Message> collect_flagged_messages () {
        var result = new GenericArray<Message> ();
        var account = this.selected_account;
        if (account == null)
            return result;

        var folders = folders_from_tree (false);
        for (uint i = 0; i < folders.length; i++) {
            var folder = folders[i];
            if (folder.kind == FolderKind.JUNK || folder.kind == FolderKind.TRASH)
                continue;
            var cached = this.message_cache.get (message_cache_key (account, folder));
            if (cached == null)
                continue;
            for (uint j = 0; j < cached.length; j++) {
                var message = cached[j];
                if (message.flagged && !message.is_placeholder)
                    result.add (message);
            }
        }

        result.sort ((a, b) => {
            if (a.date < b.date)
                return 1;
            if (a.date > b.date)
                return -1;
            return 0;
        });
        return result;
    }

    private Folder ensure_bookmarks_folder () {
        if (this.bookmarks_folder == null) {
            this.bookmarks_folder = new Folder () {
                name = _("Bookmarks"),
                full_name = Folder.BOOKMARKS_PATH,
            };
        }
        return this.bookmarks_folder;
    }

    private void sync_bookmarks_folder () {
        if (is_gmail_account ()) {
            var existing = bookmarks_row ();
            if (existing != null) {
                var viewing = this.selected_folder != null && this.selected_folder.is_bookmarks_view;
                this.folder_list.remove (existing);
                if (viewing)
                    select_inbox_folder ();
            }
            this.bookmarks_folder = null;
            return;
        }

        var folder = ensure_bookmarks_folder ();
        var messages = collect_flagged_messages ();
        folder.total = (int) messages.length;
        int unread = 0;
        for (uint i = 0; i < messages.length; i++) {
            if (!messages[i].seen)
                unread++;
        }
        folder.unread = unread;

        var row = bookmarks_row ();
        if (messages.length == 0) {
            if (row != null) {
                var viewing = this.selected_folder != null && this.selected_folder.is_bookmarks_view;
                this.folder_list.remove (row);
                if (viewing)
                    select_inbox_folder ();
            }
            return;
        }

        if (row == null) {
            var inserted = new FolderRow (folder);
            connect_folder_row (inserted);
            this.folder_list.insert (inserted, bookmarks_insert_index ());
            row = inserted;
        }
        row.update_unread ();

        if (this.selected_folder != null && this.selected_folder.is_bookmarks_view
            && this.search_text.length == 0)
            show_bookmarked_messages ();
    }

    private FolderRow? bookmarks_row () {
        for (int i = 0; this.folder_list.get_row_at_index (i) != null; i++) {
            var row = this.folder_list.get_row_at_index (i) as FolderRow;
            if (row != null && row.folder.is_bookmarks_view)
                return row;
        }
        return null;
    }

    private int bookmarks_insert_index () {
        int inbox = -1;
        uint inbox_indent = 0;
        int last = -1;
        for (int i = 0; this.folder_list.get_row_at_index (i) != null; i++) {
            var row = this.folder_list.get_row_at_index (i) as FolderRow;
            if (row == null || row.folder.is_virtual_view)
                continue;
            if (row.folder.kind == FolderKind.INBOX && inbox < 0) {
                inbox = i;
                inbox_indent = row.folder.indent;
                last = i;
                continue;
            }
            if (inbox >= 0 && row.folder.indent > inbox_indent) {
                last = i;
                continue;
            }
            if (inbox >= 0)
                break;
        }
        return last >= 0 ? last + 1 : 0;
    }

    private Folder ensure_outbox_folder () {
        if (this.outbox_folder == null) {
            this.outbox_folder = new Folder () {
                name = _("Outbox"),
                full_name = Folder.OUTBOX_PATH,
            };
        }
        return this.outbox_folder;
    }

    private void sync_outbox_folder () {
        var app = get_application () as Application;
        var pending = app?.outbox != null ? app.outbox.pending_count : 0;
        var folder = ensure_outbox_folder ();
        folder.total = (int) pending;
        folder.unread = 0;

        var row = outbox_row ();
        if (pending == 0) {
            if (row != null) {
                var viewing = viewing_outbox ();
                this.folder_list.remove (row);
                if (viewing)
                    select_inbox_folder ();
            }
            return;
        }

        if (row == null) {
            var inserted = new FolderRow (folder);
            connect_folder_row (inserted);
            this.folder_list.insert (inserted, outbox_insert_index ());
            row = inserted;
        }
        row.update_unread ();

        if (viewing_outbox () && this.search_text.length == 0)
            show_outbox_messages ();
    }

    private FolderRow? outbox_row () {
        for (int i = 0; this.folder_list.get_row_at_index (i) != null; i++) {
            var row = this.folder_list.get_row_at_index (i) as FolderRow;
            if (row != null && row.folder.is_local_outbox)
                return row;
        }
        return null;
    }

    private int outbox_insert_index () {
        var bookmarks = bookmarks_row ();
        if (bookmarks != null)
            return bookmarks.get_index () + 1;
        return bookmarks_insert_index ();
    }

    private void select_outbox_folder () {
        sync_outbox_folder ();
        var row = outbox_row ();
        if (row == null)
            return;
        this.folder_list.select_row (row);
        on_folder_activated (row);
    }

    private void show_outbox_messages () {
        var app = get_application () as Application;
        var folder = ensure_outbox_folder ();
        if (app?.outbox == null)
            return;

        var items = app.outbox.list_outbox ();
        var messages = new GenericArray<Message> ();
        for (uint i = 0; i < items.length; i++) {
            var item = items[i];
            var preview = Utils.sanitize_message_preview (item.plain);
            if (preview != null && preview.length > 120)
                preview = preview.substring (0, 120);
            var status = item.last_error != null && item.attempts > 0
                ? item.last_error
                : (app.outbox.active_send_id == item.id
                    ? _("Sending…")
                    : _("Waiting to send"));
            messages.add (new Message () {
                uid = "local-outbox-" + item.id,
                subject = item.display_subject,
                from = status,
                to = item.to,
                list_address = item.to,
                date = item.updated_us / 1000000,
                seen = true,
                outgoing = true,
                local_only = true,
                has_attachment = item.attachment_names.length > 0,
                preview = preview,
                folder_name = folder.name,
                folder_full_name = folder.full_name,
            });
        }

        folder.total = (int) messages.length;
        folder.unread = 0;
        refresh_folder_badge (folder);

        if (messages.length == 0) {
            this.message_store.remove_all ();
            show_conversation_placeholder (
                _("Outbox Empty"),
                _("Messages you send are kept here until delivery succeeds.")
            );
            update_folder_heading (folder, 0);
            return;
        }

        var conversations = Conversation.as_singles (messages);
        var listed = listed_conversations (conversations);
        update_folder_heading (folder, listed.length);
        show_conversation_list (listed);
    }

    private string? outbox_id_from_message (Message? message) {
        if (message?.uid == null || !message.uid.has_prefix ("local-outbox-"))
            return null;
        return message.uid.substring ("local-outbox-".length);
    }

    private bool is_outbox_message (Message? message) {
        return outbox_id_from_message (message) != null
            || (message != null && message.folder_full_name == Folder.OUTBOX_PATH);
    }

    private void select_inbox_folder () {
        var inbox = find_folder_kind (FolderKind.INBOX);
        if (inbox == null)
            return;
        for (int i = 0; this.folder_list.get_row_at_index (i) != null; i++) {
            var row = this.folder_list.get_row_at_index (i) as FolderRow;
            if (row == null || row.folder.full_name != inbox.full_name)
                continue;
            this.folder_list.select_row (row);
            on_folder_activated (row);
            return;
        }
    }
}
