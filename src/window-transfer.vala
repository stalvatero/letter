/* Mail.Window — move, archive and delete, undo, optimistic local moves, list removal. */

public partial class Mail.Window {
    private async void move_selected_messages () {
        var messages = action_target_messages ();
        if (messages.length == 0)
            return;

        Folder? current = folder_for_message (messages[0]);
        if (current == null)
            current = this.selected_folder;
        var destination = yield pick_folder (
            this, folders_from_tree (), current, messages.length, this.selected_account
        );
        if (destination == null)
            return;

        transfer_selected_messages (destination, false);
    }

    private async void archive_selected_messages () {
        var archive = find_archive_folder ();
        if (archive == null) {
            this.toast_overlay.add_toast (new Adw.Toast (_("No Archive folder was found for this account.")) {
                timeout = 4,
            });
            return;
        }

        transfer_selected_messages (archive, true);
    }

    private async void delete_selected_messages () {
        var account = this.selected_account;
        if (this.mail_session == null || account == null)
            return;

        var from_thread = is_thread_bulk ();
        var trash = find_folder_kind (FolderKind.TRASH);
        var messages = action_target_messages ();
        if (messages.length == 0)
            return;

        var to_trash = new GenericArray<Message> ();
        for (uint i = 0; i < messages.length; i++) {
            var folder = folder_for_message (messages[i]);
            if (folder != null && trash != null && folder.full_name == trash.full_name)
                continue;
            to_trash.add (messages[i]);
        }

        if (to_trash.length > 0 && trash != null) {
            transfer_messages (to_trash, trash, false, from_thread);
            return;
        }

        if (!yield confirm_permanent_delete (messages.length))
            return;

        cancel_mark_seen ();
        var groups = group_messages_by_folder (messages);
        var conversations = selected_conversations ();
        if (from_thread) {
            conversations = new GenericArray<Conversation> ();
            if (this.open_conversation != null)
                conversations.add (this.open_conversation);
        }
        for (uint c = 0; c < conversations.length; c++) {
            for (uint i = 0; i < messages.length; i++)
                conversations[c].remove_uid (messages[i].uid, messages[i].folder_full_name);
        }
        for (uint i = 0; i < messages.length; i++) {
            var message = messages[i];
            var folder = folder_for_message (message);
            if (folder == null)
                continue;
            this.hidden_uids.set (hide_key (account, folder, message.uid), 1);
            remove_from_folder_cache (account, folder, message.uid);
            remove_from_search_results (message.uid, folder.full_name);
            if (folder.total > 0)
                folder.total--;
            if (!message.seen && folder.unread > 0)
                folder.unread--;
            refresh_folder_badge (folder);
        }

        if (from_thread)
            finish_thread_bulk ();
        else
            finish_conversation_bulk ();

        for (uint i = 0; i < groups.length; i++) {
            var folder = groups[i].folder;
            var uids = groups[i].uids;
            this.mail_session.delete_uids.begin (
                account,
                folder,
                uids,
                null,
                (obj, res) => {
                    try {
                        this.mail_session.delete_uids.end (res);
                        refresh_folder_badge (folder);
                    } catch (Error e) {
                        this.toast_overlay.add_toast (new Adw.Toast (e.message) {
                            timeout = 4,
                        });
                        refresh_open_folder.begin (true, false);
                    }
                }
            );
        }
    }

    private async bool confirm_permanent_delete (uint count) {
        string title;
        string body;
        if (count <= 1) {
            title = _("Delete permanently?");
            body = _("This message will be permanently deleted. This cannot be undone.");
        } else {
            title = _("Delete %u messages permanently?").printf (count);
            body = _("These messages will be permanently deleted. This cannot be undone.");
        }
        var dialog = new Adw.AlertDialog (title, body);
        dialog.add_response ("cancel", _("Cancel"));
        dialog.add_response ("delete", _("Delete"));
        dialog.set_response_appearance ("delete", Adw.ResponseAppearance.DESTRUCTIVE);
        dialog.default_response = "cancel";
        dialog.close_response = "cancel";
        var response = yield dialog.choose (this, null);
        return response == "delete";
    }

    private async void set_selected_seen (bool seen) {
        yield set_conversations_seen (selected_conversations (), seen);
    }

    private void mark_row_read (MessageRow row) {
        var conversation = row.conversation;
        if (conversation == null || conversation.seen)
            return;
        var listed = new GenericArray<Conversation> ();
        listed.add (conversation);
        set_conversations_seen.begin (listed, true);
    }

    private async void set_conversations_seen (GenericArray<Conversation> conversations, bool seen) {
        var account = this.selected_account;
        if (this.mail_session == null || account == null)
            return;

        var messages = new GenericArray<Message> ();
        for (uint i = 0; i < conversations.length; i++) {
            var listed = listed_messages_of (conversations[i]);
            for (uint j = 0; j < listed.length; j++)
                messages.add (listed[j]);
        }
        var changed = new GenericArray<Message> ();
        for (uint i = 0; i < messages.length; i++) {
            var message = messages[i];
            if (message.outgoing || message.seen == seen)
                continue;
            message.seen = seen;
            var folder = folder_for_message (message);
            if (folder != null) {
                if (seen) {
                    if (folder.unread > 0)
                        folder.unread--;
                } else {
                    folder.unread++;
                }
                refresh_folder_badge (folder);
            }
            changed.add (message);
        }

        for (uint i = 0; i < conversations.length; i++)
            conversations[i].refresh ();
        schedule_message_action_refresh ();

        if (this.unread_only) {
            redisplay_current_list ();
            show_reader_empty ();
        }

        if (changed.length == 0)
            return;

        var groups = group_messages_by_folder (changed);
        for (uint i = 0; i < groups.length; i++) {
            var folder = groups[i].folder;
            var uids = groups[i].uids;
            this.mail_session.set_uids_seen.begin (
                account,
                folder,
                uids,
                seen,
                (obj, res) => {
                    try {
                        this.mail_session.set_uids_seen.end (res);
                        refresh_folder_badge (folder);
                    } catch (Error e) {
                        this.toast_overlay.add_toast (new Adw.Toast (e.message) {
                            timeout = 4,
                        });
                    }
                }
            );
        }
    }

    private void transfer_selected_messages (Folder destination, bool archive_only) {
        transfer_messages (action_target_messages (), destination, archive_only, is_thread_bulk ());
    }

    private void transfer_messages (
        GenericArray<Message> messages,
        Folder destination,
        bool archive_only,
        bool from_thread
    ) {
        var account = this.selected_account;
        if (this.mail_session == null || account == null || messages.length == 0)
            return;

        /* Commit any previous undo window so its Camel flush is not lost. */
        commit_pending_transfer_undo ();

        cancel_mark_seen ();
        var groups = new GenericArray<FolderMessageGroup> ();
        var undo_items = new GenericArray<TransferUndoItem> ();
        var index = new HashTable<string, uint> (str_hash, str_equal);
        uint moved = 0;
        for (uint i = 0; i < messages.length; i++) {
            var message = messages[i];
            var from = folder_for_message (message);
            if (from == null || from.full_name == destination.full_name)
                continue;
            if (archive_only && (message.outgoing || from.is_archive_mailbox))
                continue;

            uint g;
            if (index.contains (from.full_name)) {
                g = index.get (from.full_name);
            } else {
                g = groups.length;
                var group = new FolderMessageGroup ();
                group.folder = from;
                group.messages = new GenericArray<Message> ();
                group.uids = new GenericArray<string> ();
                groups.add (group);
                index.set (from.full_name, g);
            }
            groups[g].uids.add (message.uid);
            groups[g].messages.add (message);
            undo_items.add (new TransferUndoItem () {
                message = message,
                from = from,
                uid = message.uid,
                folder_full_name = message.folder_full_name,
                folder_name = message.folder_name,
                outgoing = message.outgoing,
                local_only = message.local_only,
            });
            apply_local_move (account, message, from, destination);
            moved++;
        }

        if (moved == 0)
            return;

        this.open_conversation?.refresh ();
        if (from_thread)
            finish_thread_bulk ();
        else
            finish_conversation_bulk ();

        for (uint i = 0; i < groups.length; i++)
            refresh_folder_badge (groups[i].folder);
        refresh_folder_badge (destination);

        /* Persist both sides immediately (never shrink) so opening the
         * destination before F5 still shows the optimistic headers. */
        for (uint i = 0; i < groups.length; i++) {
            var src_key = message_cache_key (account, groups[i].folder);
            this.grouped_list_cache.remove (src_key);
            persist_optimistic_move_headers (account, groups[i].folder);
        }
        var dest_key = message_cache_key (account, destination);
        this.grouped_list_cache.remove (dest_key);
        var dest_cache = this.message_cache.get (dest_key);
        if (dest_cache != null)
            note_header_high_water (account, destination, dest_cache.length);
        persist_optimistic_move_headers (account, destination);

        /* Enqueue Camel moves into the deferred registry. Undo toast is local
         * only — server push waits for the sync timer or F5. */
        for (uint i = 0; i < groups.length; i++) {
            this.mail_session.enqueue_move_messages (
                account,
                groups[i].folder,
                destination,
                groups[i].uids,
                groups[i].messages
            );
        }

        var pending = new PendingTransferUndo () {
            account = account,
            destination = destination,
            groups = groups,
            items = undo_items,
        };
        this.pending_transfer_undo = pending;
        /* Do not push Queued/Sent into Adw’s toast queue behind Undo. */
        dismiss_send_lifecycle_toast ();
        var toast = new Adw.Toast (transfer_undo_title (destination, moved)) {
            button_label = _("Undo"),
            timeout = 3,
            priority = Adw.ToastPriority.HIGH,
        };
        pending.toast = toast;
        toast.button_clicked.connect (() => {
            if (this.pending_transfer_undo != pending || pending.resolved)
                return;
            pending.resolved = true;
            undo_pending_transfer (pending);
            this.pending_transfer_undo = null;
        });
        toast.dismissed.connect (() => {
            if (this.pending_transfer_undo != pending || pending.resolved)
                return;
            /* Undo window closed — keep the queued move; do not push to the
             * server here (sync timer / F5 only). */
            pending.resolved = true;
            this.pending_transfer_undo = null;
        });
        this.toast_overlay.add_toast (toast);
    }

    private void on_undo () {
        var pending = this.pending_transfer_undo;
        if (pending == null || pending.resolved)
            return;
        pending.resolved = true;
        undo_pending_transfer (pending);
        this.pending_transfer_undo = null;
        pending.toast?.dismiss ();
    }

    private void commit_pending_transfer_undo () {
        var pending = this.pending_transfer_undo;
        if (pending == null || pending.resolved)
            return;
        /* Moves stay in the deferred registry — closing the undo window only
         * prevents reversing them locally until the next sync / F5. */
        pending.resolved = true;
        this.pending_transfer_undo = null;
        pending.toast?.dismiss ();
    }

    private void undo_pending_transfer (PendingTransferUndo pending) {
        if (this.mail_session == null)
            return;

        for (uint i = 0; i < pending.groups.length; i++) {
            this.mail_session.cancel_queued_moves (
                pending.account,
                pending.groups[i].folder,
                pending.destination,
                pending.groups[i].uids,
                true
            );
        }

        for (uint i = 0; i < pending.items.length; i++)
            reverse_local_move (pending.account, pending.items[i], pending.destination);

        for (uint i = 0; i < pending.groups.length; i++)
            refresh_folder_badge (pending.groups[i].folder);
        refresh_folder_badge (pending.destination);
        refresh_open_folder.begin (true, false);
    }

    private string transfer_undo_title (Folder destination, uint count) {
        if (destination.kind == FolderKind.TRASH) {
            return ngettext (
                "Message moved to Trash",
                "Messages moved to Trash",
                count
            );
        }
        if (destination.kind == FolderKind.JUNK) {
            return ngettext (
                "Message marked as Junk",
                "Messages marked as Junk",
                count
            );
        }
        if (destination.is_archive_mailbox
            || destination.kind == FolderKind.ARCHIVE
            || destination.kind == FolderKind.ALL) {
            return ngettext (
                "Message archived",
                "Messages archived",
                count
            );
        }
        return ngettext (
            "Message moved to “%s”",
            "Messages moved to “%s”",
            count
        ).printf (destination.name);
    }

    private void reverse_local_move (Account account, TransferUndoItem item, Folder destination) {
        var message = item.message;
        var from = item.from;
        var uid = item.uid;
        /* After a Graph flush the Message may already carry the new id. */
        var current_uid = message.uid;
        var unseen = !message.seen;

        this.hidden_uids.remove (hide_key (account, from, uid));
        if (this.mail_session != null)
            this.mail_session.unretire_moved_uid (account, destination, uid);
        this.mail_session.rekey_body (account, destination, current_uid, from, uid);
        Conversation.apply_folder (message, from, uid);
        message.folder_name = item.folder_name;
        message.outgoing = item.outgoing;
        message.local_only = item.local_only;
        if (item.folder_full_name != null)
            message.folder_full_name = item.folder_full_name;
        forget_optimistic_dest_header (account, destination, current_uid);
        forget_optimistic_dest_header (account, destination, uid);
        remove_from_folder_cache (account, destination, current_uid);
        add_to_folder_cache (account, from, message);
        from.total++;
        if (unseen)
            from.unread++;
        if (destination.total > 0)
            destination.total--;
        if (unseen && destination.unread > 0)
            destination.unread--;

        persist_optimistic_move_headers (account, from);
        persist_optimistic_move_headers (account, destination);
    }

    private void remember_optimistic_dest_header (Account account, Folder destination, Message message) {
        if (message.uid == null || message.uid.length == 0)
            return;
        var key = message_cache_key (account, destination);
        var list = this.optimistic_dest_headers.get (key);
        if (list == null) {
            list = new GenericArray<Message> ();
            this.optimistic_dest_headers.set (key, list);
        }
        for (uint i = 0; i < list.length; i++) {
            if (list[i].uid == message.uid) {
                list[i] = message;
                Utils.sync_log ("optimistic dest remember “%s” uid %s (update)".printf (
                    destination.full_name,
                    message.uid
                ));
                return;
            }
        }
        list.add (message);
        Utils.sync_log ("optimistic dest remember “%s” uid %s (now %u)".printf (
            destination.full_name,
            message.uid,
            list.length
        ));
    }

    private void forget_optimistic_dest_header (Account account, Folder destination, string? uid) {
        if (uid == null || uid.length == 0)
            return;
        var key = message_cache_key (account, destination);
        var list = this.optimistic_dest_headers.get (key);
        if (list == null)
            return;
        for (uint i = 0; i < list.length; i++) {
            if (list[i].uid != uid)
                continue;
            list.remove_index (i);
            break;
        }
        if (list.length == 0)
            this.optimistic_dest_headers.remove (key);
    }

    /* Re-attach optimistic move headers so destination open never depends on
     * whether RAM/disk still holds the local_only row. */
    private GenericArray<Message>? ensure_optimistic_dest_headers (
        Account account,
        Folder folder,
        GenericArray<Message>? messages
    ) {
        var key = message_cache_key (account, folder);
        var pending = this.optimistic_dest_headers.get (key);
        if (pending == null || pending.length == 0)
            return messages;

        var list = messages;
        if (list == null)
            list = new GenericArray<Message> ();

        var have = new HashTable<string, uint8> (str_hash, str_equal);
        var have_msgid = new HashTable<string, uint8> (str_hash, str_equal);
        for (uint i = 0; i < list.length; i++) {
            if (list[i].uid != null && list[i].uid.length > 0)
                have.set (list[i].uid, 1);
            if (list[i].msgid_hash != 0)
                have_msgid.set (list[i].msgid_hash.to_string (), 1);
        }

        var added = false;
        var drop_pending = new GenericArray<string> ();
        for (uint i = 0; i < pending.length; i++) {
            var message = pending[i];
            if (message.uid == null || message.uid.length == 0)
                continue;
            /* Graph move mints a new id; the same Message-ID on the server
             * list means the optimistic pre-move UID is obsolete. */
            if (message.msgid_hash != 0
                && have_msgid.contains (message.msgid_hash.to_string ())) {
                drop_pending.add (message.uid);
                continue;
            }
            if (have.contains (message.uid))
                continue;
            Conversation.apply_folder (message, folder, null);
            message.local_only = true;
            list.add (message);
            have.set (message.uid, 1);
            if (message.msgid_hash != 0)
                have_msgid.set (message.msgid_hash.to_string (), 1);
            added = true;
        }
        for (uint i = 0; i < drop_pending.length; i++)
            forget_optimistic_dest_header (account, folder, drop_pending[i]);

        if (!added && messages != null)
            return messages;

        this.message_cache.set (key, list);
        touch_message_cache_key (key);
        this.grouped_list_cache.remove (key);
        if (added)
            Utils.sync_log ("optimistic dest inject “%s” → %u headers (+pending)".printf (
                folder.full_name,
                list.length
            ));
        return list;
    }

    /* Write RAM headers now without accept_shrink — optimistic moves must not
     * replace a large on-disk index with a live stub. Always write when the
     * list holds local_only rows (small folders skip the usual 200 floor). */
    private void persist_optimistic_move_headers (Account account, Folder folder) {
        var key = message_cache_key (account, folder);
        var cache = this.message_cache.get (key);
        if (cache == null)
            return;

        var has_local = false;
        for (uint i = 0; i < cache.length; i++) {
            if (cache[i].local_only) {
                has_local = true;
                break;
            }
        }
        if (!has_local && !header_list_cache_worth_saving (folder, cache))
            return;

        var existing = this.header_cache_save_sources.get (key);
        if (existing != 0) {
            Source.remove (existing);
            this.header_cache_save_sources.remove (key);
        }
        save_header_list_cache (
            account.source_uid ?? account.uid,
            folder.full_name,
            folder.name,
            cache,
            false
        );
        note_header_high_water (account, folder, cache.length);
    }

    private void finish_thread_bulk () {
        var conversation = this.open_conversation;
        if (conversation == null) {
            update_message_actions ();
            return;
        }

        conversation.refresh ();
        if (conversation.listed_count == 0) {
            drop_conversation_row (conversation);
            return;
        }

        /* Optimistic moves relocate the Message into the destination folder
         * instead of removing it. Prefer the next message still listed in the
         * current folder, not the one just archived/trashed. */
        var keep = this.open_message;
        if (keep == null
            || !conversation.contains (keep.uid, keep.folder_full_name)
            || !conversation.in_list_folder (keep)) {
            open_listed_message (conversation);
            update_message_actions ();
            return;
        }

        fill_thread_list (conversation, keep);
        update_message_actions ();
    }

    private void finish_conversation_bulk () {
        var conversations = selected_conversations ();
        var drop = new GenericArray<Conversation> ();
        for (uint i = 0; i < conversations.length; i++) {
            conversations[i].refresh ();
            if (conversations[i].listed_count == 0)
                drop.add (conversations[i]);
        }

        if (drop.length > 0)
            drop_conversations (drop);
        else {
            this.message_selection.unselect_all ();
            this.selection_anchor = Gtk.INVALID_LIST_POSITION;
            if (this.message_store.n_items > 0)
                show_reader_empty ();
            update_message_actions ();
        }
    }

    private void apply_local_move (Account account, Message message, Folder from, Folder destination) {
        var old_uid = message.uid;
        var unseen = !message.seen;
        this.hidden_uids.set (hide_key (account, from, old_uid), 1);
        remove_from_folder_cache (account, from, old_uid);
        remove_from_search_results (old_uid, from.full_name);
        if (from.total > 0)
            from.total--;
        if (unseen && from.unread > 0)
            from.unread--;
        Conversation.apply_folder (message, destination, null);
        message.local_only = true;
        this.mail_session.rekey_body (account, from, old_uid, destination, old_uid);
        add_to_folder_cache (account, destination, message);
        remember_optimistic_dest_header (account, destination, message);
        destination.total++;
        if (unseen)
            destination.unread++;
    }

    private void drop_conversations (GenericArray<Conversation> conversations) {
        if (conversations.length == 0) {
            this.message_selection.unselect_all ();
            this.selection_anchor = Gtk.INVALID_LIST_POSITION;
            clear_list_focus ();
            this.open_content = null;
            this.open_message = null;
            this.open_message_uid = null;
            this.open_conversation = null;
            show_reader_empty ();
            update_message_actions ();
            return;
        }

        var drop = new HashTable<string, uint8> (str_hash, str_equal);
        for (uint i = 0; i < conversations.length; i++)
            drop.set (conversations[i].id, 1);

        var focus = neighbor_focus_index_for_drop_ids (drop);

        this.restoring_selection = true;
        var n = this.message_store.n_items;
        var keepers = new GenericArray<Object> ();
        for (uint i = 0; i < n; i++) {
            var item = this.message_store.get_item (i) as Conversation;
            if (item != null && drop.contains (item.id))
                continue;
            keepers.add (item);
        }
        var items = new Object[keepers.length];
        for (uint i = 0; i < keepers.length; i++)
            items[i] = keepers[i];
        this.message_store.splice (0, n, items);
        this.message_selection.unselect_all ();
        this.selection_anchor = Gtk.INVALID_LIST_POSITION;
        this.open_content = null;
        this.open_message = null;
        this.open_message_uid = null;
        this.open_conversation = null;
        clear_list_focus ();
        set_message_actions_enabled (false);

        if (this.message_store.n_items == 0) {
            this.restoring_selection = false;
            if (this.unread_only) {
                show_conversation_placeholder (
                    _("No Unread Messages"),
                    _("Turn off the unread filter to see the rest of this folder.")
                );
            } else {
                show_conversation_placeholder (
                    _("No Messages"),
                    _("This folder is empty.")
                );
            }
            update_message_actions ();
            return;
        }

        var next = focus;
        if (next == Gtk.INVALID_LIST_POSITION || next >= this.message_store.n_items)
            next = this.message_store.n_items - 1;
        select_only_position (next);
        this.restoring_selection = false;
        on_message_selection_changed ();
        update_message_actions ();
    }

    private GenericArray<FolderMessageGroup> group_messages_by_folder (GenericArray<Message> messages) {
        var groups = new GenericArray<FolderMessageGroup> ();
        var index = new HashTable<string, uint> (str_hash, str_equal);
        for (uint i = 0; i < messages.length; i++) {
            var folder = folder_for_message (messages[i]);
            if (folder == null || folder.is_virtual_view)
                continue;
            uint g;
            if (index.contains (folder.full_name)) {
                g = index.get (folder.full_name);
            } else {
                g = groups.length;
                var group = new FolderMessageGroup ();
                group.folder = folder;
                group.messages = new GenericArray<Message> ();
                group.uids = new GenericArray<string> ();
                groups.add (group);
                index.set (folder.full_name, g);
            }
            groups[g].messages.add (messages[i]);
            groups[g].uids.add (messages[i].uid);
        }
        return groups;
    }

    private void remove_from_search_results (string uid, string? folder_full_name) {
        if (this.search_results == null)
            return;
        for (uint i = 0; i < this.search_results.length; i++) {
            var item = this.search_results[i];
            if (item.uid != uid)
                continue;
            if (folder_full_name != null && (item.folder_full_name ?? "") != folder_full_name)
                continue;
            this.search_results.remove_index (i);
            return;
        }
    }

    private void on_transfer_failed (Account account, Folder from, GenericArray<string> uids, string error) {
        var down = error.down ();
        if (down.contains ("cancel") || down.contains ("annullat") || down.contains ("abgebrochen")
            || MailSession.error_text_means_missing (error)) {
            Utils.sync_log ("ignore soft transfer failure (%u uids): %s".printf (uids.length, error));
            return;
        }
        for (uint i = 0; i < uids.length; i++)
            this.hidden_uids.remove (hide_key (account, from, uids[i]));
        this.toast_overlay.add_toast (new Adw.Toast (error) {
            timeout = 4,
        });
        refresh_open_folder.begin (true, false);
    }

    private Folder? find_archive_folder () {
        return find_folder_kind (FolderKind.ARCHIVE) ?? find_folder_kind (FolderKind.ALL);
    }

    private Folder? find_folder_kind (FolderKind kind) {
        var folders = folders_from_tree ();
        for (uint i = 0; i < folders.length; i++) {
            if (folders[i].kind == kind)
                return folders[i];
        }
        return null;
    }

    private void hide_message (Account account, Folder folder, string uid, bool unseen) {
        this.hidden_uids.set (hide_key (account, folder, uid), 1);

        var cache = this.message_cache.get (message_cache_key (account, folder));
        if (cache != null) {
            for (uint i = 0; i < cache.length; i++) {
                if (cache[i].uid != uid)
                    continue;
                cache.remove_index (i);
                break;
            }
        }

        if (this.search_results != null) {
            for (uint i = 0; i < this.search_results.length; i++) {
                var item = this.search_results[i];
                if (item.uid != uid)
                    continue;
                if ((item.folder_full_name ?? "") != folder.full_name)
                    continue;
                this.search_results.remove_index (i);
                break;
            }
        }

        if (folder.total > 0)
            folder.total--;
        if (unseen && folder.unread > 0)
            folder.unread--;
        refresh_folder_badge (folder);
        remove_message_from_list (uid, folder.full_name);
    }

    private void remove_from_folder_cache (Account account, Folder folder, string uid) {
        var cache = this.message_cache.get (message_cache_key (account, folder));
        if (cache == null)
            return;

        for (uint i = 0; i < cache.length; i++) {
            if (cache[i].uid != uid)
                continue;
            cache.remove_index (i);
            return;
        }
    }

    private void add_to_folder_cache (Account account, Folder folder, Message message) {
        var key = message_cache_key (account, folder);
        var cache = this.message_cache.get (key);
        /* A live folder-changed stub must not swallow a large disk index —
         * otherwise the optimistic move is the only header left in RAM and
         * the next open repairs from disk without it. */
        var disk_n = disk_header_list_count (account, folder);
        if (cache == null || (disk_n > 0 && cache.length + LARGE_HEADER_GAP < disk_n)) {
            var from_disk = load_header_list_cache (account, folder);
            if (from_disk != null && (cache == null || from_disk.length > cache.length)) {
                if (cache != null)
                    from_disk = merge_pending_local_headers (cache, from_disk);
                cache = from_disk;
                this.message_cache.set (key, cache);
            } else if (cache == null) {
                cache = new GenericArray<Message> ();
                this.message_cache.set (key, cache);
            }
        }
        touch_message_cache_key (key);
        /* Stale threaded snapshot would hide the just-moved header. */
        this.grouped_list_cache.remove (key);

        for (uint i = 0; i < cache.length; i++) {
            if (cache[i].uid == message.uid
                && (cache[i].folder_full_name ?? "") == (message.folder_full_name ?? ""))
                return;
        }
        cache.add (message);
    }

    private void remember_list_focus (Conversation conversation, uint position) {
        if (position == Gtk.INVALID_LIST_POSITION || position >= this.message_store.n_items)
            return;
        /* Only refresh the neighbor anchor when the user focuses a different
         * conversation. Same id after a mid-archive list rebuild must keep the
         * original newest-in-folder sort slot. */
        if (this.list_focus_conversation_id != null
            && this.list_focus_conversation_id == conversation.id
            && this.list_focus_index != Gtk.INVALID_LIST_POSITION)
            return;

        this.list_focus_conversation_id = conversation.id;
        this.list_focus_index = position;
    }

    private void clear_list_focus () {
        this.list_focus_conversation_id = null;
        this.list_focus_index = Gtk.INVALID_LIST_POSITION;
    }

    private uint find_conversation_index (Conversation conversation) {
        for (uint i = 0; i < this.message_store.n_items; i++) {
            var item = this.message_store.get_item (i) as Conversation;
            if (item == null)
                continue;
            if (item == conversation || item.id == conversation.id)
                return i;
        }
        return Gtk.INVALID_LIST_POSITION;
    }

    private uint neighbor_focus_index_after_remove (uint removed_index) {
        var focus = this.list_focus_index;
        if (focus == Gtk.INVALID_LIST_POSITION)
            focus = removed_index;
        if (removed_index < focus && focus > 0)
            focus--;
        return focus;
    }

    private uint neighbor_focus_index_for_drop_ids (HashTable<string, uint8> drop_ids) {
        var focus = this.list_focus_index;
        if (this.list_focus_conversation_id == null
            || !drop_ids.contains (this.list_focus_conversation_id)
            || focus == Gtk.INVALID_LIST_POSITION) {
            focus = Gtk.INVALID_LIST_POSITION;
            for (uint i = 0; i < this.message_store.n_items; i++) {
                var item = this.message_store.get_item (i) as Conversation;
                if (item == null || !drop_ids.contains (item.id))
                    continue;
                if (focus == Gtk.INVALID_LIST_POSITION || i < focus)
                    focus = i;
            }
            if (focus == Gtk.INVALID_LIST_POSITION)
                return focus;
        }

        uint removed_before = 0;
        for (uint i = 0; i < this.message_store.n_items; i++) {
            var item = this.message_store.get_item (i) as Conversation;
            if (item == null || !drop_ids.contains (item.id))
                continue;
            if (i < focus)
                removed_before++;
        }
        return focus - removed_before;
    }

    private void drop_conversation_row (Conversation conversation) {
        uint index = find_conversation_index (conversation);
        var next_focus = index != Gtk.INVALID_LIST_POSITION
            ? neighbor_focus_index_after_remove (index)
            : this.list_focus_index;

        this.open_content = null;
        this.open_message = null;
        this.open_message_uid = null;
        this.open_conversation = null;
        clear_list_focus ();
        set_message_actions_enabled (false);

        if (index == Gtk.INVALID_LIST_POSITION) {
            if (this.message_store.n_items == 0)
                show_reader_empty ();
            return;
        }

        this.restoring_selection = true;
        this.message_store.remove (index);
        if (this.message_store.n_items == 0) {
            this.restoring_selection = false;
            show_reader_empty ();
            return;
        }

        var next = next_focus;
        if (next == Gtk.INVALID_LIST_POSITION || next >= this.message_store.n_items)
            next = this.message_store.n_items - 1;
        select_only_position (next);
        this.restoring_selection = false;
        on_message_selection_changed ();
    }

    private void open_listed_message (Conversation conversation) {
        var next = pick_listed_open (conversation);
        if (next == null)
            return;

        this.open_conversation = conversation;
        this.message_reader.hold_white ();
        fill_thread_list (conversation, next);

        if (this.open_message == next
            && this.open_message_uid == next.uid
            && (this.open_message.folder_full_name ?? "") == (next.folder_full_name ?? "")
            && this.reader_bin.child == this.reader_pane) {
            update_message_actions ();
            return;
        }

        this.open_content = null;
        this.open_message = next;
        this.open_message_uid = next.uid;
        cancel_mark_seen ();
        load_message_body.begin (next);
    }

    private void remove_message_from_list (string uid, string? folder_full_name = null) {
        uint index = Gtk.INVALID_LIST_POSITION;
        Conversation? conversation = null;
        for (uint i = 0; i < this.message_store.n_items; i++) {
            var item = this.message_store.get_item (i) as Conversation;
            if (item == null || !item.contains (uid, folder_full_name))
                continue;
            index = i;
            conversation = item;
            break;
        }

        var closing = this.open_message != null && this.open_message.uid == uid
            && (folder_full_name == null || (this.open_message.folder_full_name ?? "") == folder_full_name);

        if (conversation != null && conversation.remove_uid (uid, folder_full_name) && conversation.listed_count > 0) {
            if (closing)
                open_listed_message (conversation);
            else if (this.open_conversation == conversation && this.open_message != null)
                fill_thread_list (conversation, this.open_message);
            return;
        }

        this.open_content = null;
        this.open_message = null;
        this.open_message_uid = null;
        var dropping_open = conversation != null
            && this.open_conversation != null
            && (this.open_conversation == conversation
                || this.open_conversation.id == conversation.id);
        this.open_conversation = null;
        set_message_actions_enabled (false);

        if (index == Gtk.INVALID_LIST_POSITION) {
            if (this.message_store.n_items == 0)
                show_reader_empty ();
            return;
        }

        var next_focus = neighbor_focus_index_after_remove (index);
        if (dropping_open)
            clear_list_focus ();
        else if (this.list_focus_index != Gtk.INVALID_LIST_POSITION
            && index < this.list_focus_index
            && this.list_focus_index > 0) {
            this.list_focus_index--;
        }

        this.restoring_selection = true;
        this.message_store.remove (index);
        if (this.message_store.n_items == 0) {
            this.restoring_selection = false;
            clear_list_focus ();
            show_reader_empty ();
            return;
        }

        var next = next_focus;
        if (next == Gtk.INVALID_LIST_POSITION || next >= this.message_store.n_items)
            next = this.message_store.n_items - 1;
        select_only_position (next);
        this.restoring_selection = false;
        on_message_selection_changed ();
    }
}
