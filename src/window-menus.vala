/* Mail.Window — context menus for folders, messages and threads. */

public partial class Mail.Window {
    private void connect_thread_context (ThreadRow row, Conversation conversation) {
        row.context_conversation = conversation;
        var open_click = new Gtk.GestureClick () {
            button = Gdk.BUTTON_PRIMARY,
        };
        open_click.set_propagation_phase (Gtk.PropagationPhase.CAPTURE);
        open_click.pressed.connect (on_thread_primary_pressed);
        row.add_controller (open_click);
        row.context_pressed.connect (on_thread_context_pressed);
    }

    private void on_thread_primary_pressed (Gtk.GestureClick click, int n, double x, double y) {
        if (n != 2)
            return;
        unowned ThreadRow? row = click.widget as ThreadRow;
        if (row == null)
            return;
        row.ref ();
        var message = row.message;
        var selected = row.is_selected ();
        click.set_state (Gtk.EventSequenceState.CLAIMED);
        if (!selected) {
            this.thread_list.select_row (row);
            on_thread_row_selected (row);
        }
        if (!message.is_placeholder)
            open_message_window.begin (message);
        row.unref ();
    }

    private void on_thread_context_pressed (ThreadRow row, double x, double y) {
        row.ref ();
        var message = row.message;
        var conversation = row.context_conversation;
        /* Selecting can rebuild the list (a sync landing, a thread folding)
         * and drop this row from it. Remember where the click was in list
         * coordinates so the menu can still open there. */
        Graphene.Point at;
        var in_list = row.compute_point (this.thread_list, Graphene.Point () { x = (float) x, y = (float) y }, out at);
        if (!row.is_selected ())
            this.thread_list.select_row (row);
        on_thread_row_selected (row);
        Gtk.Widget anchor = row;
        if (row.get_root () == null) {
            if (!in_list || this.thread_list.get_root () == null) {
                row.unref ();
                return;
            }
            anchor = this.thread_list;
            x = at.x;
            y = at.y;
        }
        if (is_thread_bulk ())
            popup_bulk_message_menu (anchor, x, y);
        else
            popup_message_menu (anchor, x, y, conversation, message);
        row.unref ();
    }

    private void popup_folder_menu (FolderRow row, double x, double y) {
        var folder = row.folder;
        if (folder.is_bookmarks_view) {
            popup_bookmarks_folder_menu (row, x, y);
            return;
        }
        if (folder.is_local_outbox) {
            popup_outbox_folder_menu (row, x, y);
            return;
        }
        var trash = find_folder_kind (FolderKind.TRASH);
        var in_trash = trash != null && folder.is_inside (trash);
        var group = new SimpleActionGroup ();

        var create = new SimpleAction ("new-subfolder", null);
        create.set_enabled (folder.can_create_children);
        create.activate.connect (() => prompt_new_subfolder.begin (folder));
        group.add_action (create);

        var rename = new SimpleAction ("rename", null);
        rename.set_enabled (!folder.is_server_required && !in_trash);
        rename.activate.connect (() => prompt_rename_folder.begin (folder));
        group.add_action (rename);

        var toggle = new SimpleAction ("toggle-collapse", null);
        toggle.set_enabled (folder.has_children);
        toggle.activate.connect (() => toggle_folder_collapsed (row));
        group.add_action (toggle);

        var mark_read = new SimpleAction ("mark-all-read", null);
        mark_read.activate.connect (() => mark_folder_seen.begin (folder, true));
        group.add_action (mark_read);

        var mark_unread = new SimpleAction ("mark-all-unread", null);
        mark_unread.activate.connect (() => mark_folder_seen.begin (folder, false));
        group.add_action (mark_unread);

        var update = new SimpleAction ("update-folder", null);
        var account = this.selected_account;
        update.set_enabled (
            !folder.is_virtual_view
            && account != null
            && account.kind != AccountKind.LOCAL
            && account.has_mail
            && network_is_available ()
        );
        update.activate.connect (() => confirm_update_folder.begin (folder));
        group.add_action (update);

        var trash_action = new SimpleAction ("move-trash", null);
        trash_action.set_enabled (!folder.is_server_required && !in_trash);
        trash_action.activate.connect (() => confirm_trash_folder.begin (folder));
        group.add_action (trash_action);

        var empty = new SimpleAction ("empty", null);
        var can_empty = folder.kind == FolderKind.TRASH || folder.kind == FolderKind.JUNK;
        empty.set_enabled (can_empty);
        empty.activate.connect (() => confirm_empty_folder.begin (folder));
        group.add_action (empty);

        var restore = new SimpleAction ("restore", null);
        restore.set_enabled (in_trash);
        restore.activate.connect (() => restore_trashed_folder.begin (folder));
        group.add_action (restore);

        var purge = new SimpleAction ("delete-forever", null);
        purge.set_enabled (in_trash);
        purge.activate.connect (() => confirm_purge_folder.begin (folder));
        group.add_action (purge);

        var menu = new Menu ();
        var create_section = new Menu ();
        create_section.append (_("New Subfolder…"), "ctx.new-subfolder");
        if (!folder.is_server_required && !in_trash)
            create_section.append (_("Rename…"), "ctx.rename");
        menu.append_section (null, create_section);

        if (folder.has_children) {
            var tree_section = new Menu ();
            tree_section.append (
                folder_is_collapsed (folder) ? _("Expand") : _("Collapse"),
                "ctx.toggle-collapse"
            );
            menu.append_section (null, tree_section);
        }

        var seen_section = new Menu ();
        seen_section.append (_("Mark All as Read"), "ctx.mark-all-read");
        seen_section.append (_("Mark All as Unread"), "ctx.mark-all-unread");
        if (!folder.is_virtual_view)
            seen_section.append (_("Update Folder"), "ctx.update-folder");
        menu.append_section (null, seen_section);

        var delete_section = new Menu ();
        if (can_empty)
            delete_section.append (_("Empty"), "ctx.empty");
        if (in_trash) {
            delete_section.append (_("Restore"), "ctx.restore");
            delete_section.append (_("Delete Permanently"), "ctx.delete-forever");
        } else if (!folder.is_server_required) {
            delete_section.append (_("Move to Trash"), "ctx.move-trash");
        }
        if (delete_section.get_n_items () > 0)
            menu.append_section (null, delete_section);

        popup_context_menu (row, menu, group, x, y);
    }

    /* Update Folder: until-done header walk for this folder, then its bodies.
     * Send and the timer do not cut it. */
    private async void confirm_update_folder (Folder folder) {
        if (folder.is_virtual_view || this.mail_session == null)
            return;
        var account = this.selected_account;
        if (account == null || account.kind == AccountKind.LOCAL || !account.has_mail)
            return;
        if (!network_is_available ())
            return;
        if (this.sync != null && this.sync.update_running) {
            show_toast (_("A folder update is already in progress."));
            return;
        }

        var dialog = new Adw.AlertDialog (
            _("Update “%s” from server?").printf (folder.name),
            _("Letter asks the server for this folder’s headers and merges them into its local index. Sending waits until that download finishes.")
        );
        dialog.add_response ("cancel", _("Cancel"));
        dialog.add_response ("update", _("Update Folder"));
        dialog.set_response_appearance ("update", Adw.ResponseAppearance.SUGGESTED);
        dialog.default_response = "cancel";
        dialog.close_response = "cancel";
        var response = yield dialog.choose (this, null);
        if (response != "update")
            return;

        yield update_folder_from_server (folder);
    }

    /* Until-done for this folder at the top of the header lane: it waits
     * for the slice in progress, then nothing preempts it. */
    private async void update_folder_from_server (Folder folder) {
        if (folder.is_virtual_view || this.mail_session == null)
            return;
        var account = this.selected_account;
        if (account == null || account.kind == AccountKind.LOCAL || !account.has_mail)
            return;
        if (!network_is_available ())
            return;
        var s = current_sync ();
        if (s == null || s.update_running)
            return;

        s.update_running = true;
        push_background_status (_("Updating “%s”…").printf (folder.name));
        try {
            Utils.sync_log ("update folder “%s”".printf (folder.name));
            var result = yield align_folder_headers (s, account, folder, SyncMode.UPDATE);
            if (result == AlignResult.CANCELLED)
                return;
            if (result == AlignResult.PENDING) {
                show_toast (_("Moves to or from “%s” are still waiting to reach the server. Try again in a moment.").printf (folder.name));
                return;
            }
            if (result != AlignResult.DONE) {
                show_toast (_("Folder align stopped. Try Update Folder again when the network is stable."));
                return;
            }
            queue_folder_bodies (s, folder, is_current_folder (folder));
            Utils.sync_log ("update folder finished “%s”".printf (folder.name));
        } finally {
            s.update_running = false;
            pop_background_status ();
        }
    }

    private void popup_bookmarks_folder_menu (FolderRow row, double x, double y) {
        var group = new SimpleActionGroup ();
        var clear = new SimpleAction ("remove-all-bookmarks", null);
        clear.activate.connect (() => confirm_remove_all_bookmarks.begin ());
        group.add_action (clear);

        var menu = new Menu ();
        var section = new Menu ();
        section.append (_("Remove All Bookmarks"), "ctx.remove-all-bookmarks");
        menu.append_section (null, section);
        popup_context_menu (row, menu, group, x, y);
    }

    private void popup_outbox_folder_menu (FolderRow row, double x, double y) {
        var group = new SimpleActionGroup ();
        var send_all = new SimpleAction ("send-all-outbox", null);
        send_all.activate.connect (() => {
            var app = get_application () as Application;
            app?.outbox?.request_send_now ();
            show_toast (_("Retrying Outbox…"));
        });
        group.add_action (send_all);

        var menu = new Menu ();
        var section = new Menu ();
        section.append (_("Send All Now"), "ctx.send-all-outbox");
        menu.append_section (null, section);
        popup_context_menu (row, menu, group, x, y);
    }

    private async void confirm_remove_all_bookmarks () {
        var messages = collect_flagged_messages ();
        if (messages.length == 0)
            return;

        var dialog = new Adw.AlertDialog (
            _("Remove all bookmarks?"),
            _("Every bookmarked message in this account will lose its bookmark. The messages themselves will not be deleted.")
        );
        dialog.add_response ("cancel", _("Cancel"));
        dialog.add_response ("remove", _("Remove All Bookmarks"));
        dialog.set_response_appearance ("remove", Adw.ResponseAppearance.DESTRUCTIVE);
        dialog.default_response = "cancel";
        dialog.close_response = "cancel";
        var response = yield dialog.choose (this, null);
        if (response != "remove")
            return;

        yield set_messages_flagged (messages, false);
    }

    private async void confirm_empty_folder (Folder folder) {
        var account = this.selected_account;
        if (this.mail_session == null || account == null)
            return;

        var dialog = new Adw.AlertDialog (
            _("Empty “%s”?").printf (folder.name),
            _("All messages in this folder will be permanently deleted. This cannot be undone.")
        );
        dialog.add_response ("cancel", _("Cancel"));
        dialog.add_response ("empty", _("Empty"));
        dialog.set_response_appearance ("empty", Adw.ResponseAppearance.DESTRUCTIVE);
        dialog.default_response = "cancel";
        dialog.close_response = "cancel";
        var response = yield dialog.choose (this, null);
        if (response != "empty")
            return;

        var key = message_cache_key (account, folder);
        var cache = this.message_cache.get (key);
        if (cache != null) {
            for (uint i = 0; i < cache.length; i++)
                this.hidden_uids.set (hide_key (account, folder, cache[i].uid), 1);
        }
        var empty = new GenericArray<Message> ();
        this.message_cache.set (key, empty);
        persist_empty_header_list_now (account, folder);
        folder.unread = 0;
        folder.total = 0;
        refresh_folder_badge (folder);

        if (is_current_folder (folder)) {
            this.open_content = null;
            this.open_message = null;
            this.open_message_uid = null;
            this.open_conversation = null;
            this.message_store.remove_all ();
            show_conversation_placeholder (
                _("No Messages"),
                _("This folder is empty.")
            );
            set_message_actions_enabled (false);
        }
        sync_bookmarks_folder ();

        try {
            yield this.mail_session.empty_folder (account, folder);
            refresh_folder_badge (folder);
        } catch (Error e) {
            /* Graph often reports ErrorItemNotFound for items already purged in
             * a partial batch — the folder is empty; do not toast that noise. */
            if (MailCache.error_text_means_missing (e.message)) {
                Utils.sync_log ("empty “%s” finished with already-gone items".printf (folder.name));
                refresh_folder_badge (folder);
                return;
            }
            this.toast_overlay.add_toast (new Adw.Toast (e.message) {
                timeout = 5,
            });
            if (is_current_folder (folder))
                yield refresh_open_folder (true, false);
        }
    }

    private void popup_message_menu (
        Gtk.Widget widget,
        double x,
        double y,
        Conversation? conversation,
        Message? specific
    ) {
        if (conversation == null)
            return;

        if (specific == null && selected_count () > 1) {
            popup_bulk_message_menu (widget, x, y);
            return;
        }

        var message = specific ?? pick_listed_open (conversation);
        if (message == null)
            return;

        var folder = folder_for_message (message);
        var outgoing = message.outgoing;
        var draft = is_draft_message (message);
        var outbox = is_outbox_message (message);
        var archived = folder != null && folder.is_archive_mailbox;
        var junk = folder != null && folder.kind == FolderKind.JUNK;
        var has_junk = find_folder_kind (FolderKind.JUNK) != null;
        var group = new SimpleActionGroup ();

        add_ctx_action (group, "reply", !outgoing && !draft && !outbox, () => on_reply ());
        add_ctx_action (group, "reply-all", !draft && !outbox, () => on_reply_all ());
        add_ctx_action (group, "forward", !draft && !outbox, () => on_forward ());
        add_ctx_action (group, "send-again", (outgoing && !message.is_placeholder) || draft || outbox, () => on_send_again ());
        add_ctx_action (group, "send-now", outbox, () => {
            var id = outbox_id_from_message (message);
            var app = get_application () as Application;
            if (id != null)
                app?.outbox?.request_send_now (id);
            show_send_toast (_("Sending…"));
        });
        add_ctx_action (group, "move", !outbox, () => on_move ());
        add_ctx_action (group, "archive", !outgoing && !archived && !outbox, () => on_archive ());
        add_ctx_action (group, "spam", !outgoing && !outbox && !junk && has_junk, () => mark_open_spam.begin (true));
        add_ctx_action (group, "not-spam", !outgoing && !outbox && junk, () => mark_open_spam.begin (false));
        add_ctx_action (group, "mark-read", !outgoing && !outbox && !message.seen, () => mark_open_read.begin ());
        add_ctx_action (group, "mark-unread", !outgoing && !outbox && message.seen, () => mark_open_unread.begin ());
        add_ctx_action (group, "bookmark", !message.is_placeholder && !outbox, () => toggle_message_bookmark (message));
        add_ctx_action (group, "mark-important", is_gmail_account () && !outgoing && !outbox && !message.is_placeholder
            && find_folder_kind (FolderKind.IMPORTANT) != null, () => toggle_message_important (message));
        add_ctx_action (group, "print", !outbox, () => print_open_message.begin ());
        add_ctx_action (group, "save-eml", !outbox && !message.is_placeholder, () => {
            save_message_as_eml.begin (message);
        });
        add_ctx_action (group, "delete", true, () => on_delete ());

        var menu = new Menu ();
        var compose = new Menu ();
        if (outbox) {
            compose.append (_("Edit"), "ctx.send-again");
            compose.append (_("Send Now"), "ctx.send-now");
        } else if (draft)
            compose.append (_("Edit Draft"), "ctx.send-again");
        else if (outgoing)
            compose.append (_("Send Again"), "ctx.send-again");
        else
            compose.append (_("Reply"), "ctx.reply");
        if (!draft && !outbox) {
            compose.append (_("Reply All"), "ctx.reply-all");
            compose.append (_("Forward"), "ctx.forward");
        }
        menu.append_section (null, compose);

        var file = new Menu ();
        if (!outbox) {
            file.append (_("Move"), "ctx.move");
            if (!outgoing && !archived)
                file.append (_("Archive"), "ctx.archive");
            if (!outgoing && junk)
                file.append (_("Not Spam"), "ctx.not-spam");
            else if (!outgoing && has_junk)
                file.append (_("Mark as Spam"), "ctx.spam");
            if (file.get_n_items () > 0)
                menu.append_section (null, file);
        }

        var flags = new Menu ();
        if (!outbox) {
            if (!outgoing && !message.seen)
                flags.append (_("Mark as Read"), "ctx.mark-read");
            if (!outgoing && message.seen)
                flags.append (_("Mark as Unread"), "ctx.mark-unread");
            if (!message.is_placeholder)
                flags.append (message.flagged ? _("Remove Bookmark") : _("Bookmark"), "ctx.bookmark");
            if (is_gmail_account () && !outgoing && !message.is_placeholder
                && find_folder_kind (FolderKind.IMPORTANT) != null)
                flags.append (message.important ? _("Not Important") : _("Mark as Important"), "ctx.mark-important");
            flags.append (_("Print"), "ctx.print");
            if (!message.is_placeholder)
                flags.append (_("Save as EML…"), "ctx.save-eml");
            if (flags.get_n_items () > 0)
                menu.append_section (null, flags);
        }

        var remove = new Menu ();
        remove.append (outbox ? _("Cancel Send") : _("Delete"), "ctx.delete");
        menu.append_section (null, remove);

        popup_context_menu (widget, menu, group, x, y);
    }

    private void popup_bulk_message_menu (Gtk.Widget widget, double x, double y) {
        var messages = action_target_messages ();
        if (messages.length == 0)
            return;

        var any_unread = false;
        var any_read = false;
        var any_archive = false;
        for (uint i = 0; i < messages.length; i++) {
            var message = messages[i];
            if (message.outgoing)
                continue;
            if (message.seen)
                any_read = true;
            else
                any_unread = true;
            var folder = folder_for_message (message);
            if (folder == null || !folder.is_archive_mailbox)
                any_archive = true;
        }

        var group = new SimpleActionGroup ();
        add_ctx_action (group, "move", true, () => on_move ());
        add_ctx_action (group, "archive", any_archive, () => on_archive ());
        add_ctx_action (group, "mark-read", any_unread, () => on_mark_read ());
        add_ctx_action (group, "mark-unread", any_read, () => on_mark_unread ());
        add_ctx_action (group, "delete", true, () => on_delete ());

        var menu = new Menu ();
        var file = new Menu ();
        file.append (_("Move"), "ctx.move");
        if (any_archive)
            file.append (_("Archive"), "ctx.archive");
        menu.append_section (null, file);

        var flags = new Menu ();
        if (any_unread)
            flags.append (_("Mark as Read"), "ctx.mark-read");
        if (any_read)
            flags.append (_("Mark as Unread"), "ctx.mark-unread");
        if (flags.get_n_items () > 0)
            menu.append_section (null, flags);

        var remove = new Menu ();
        remove.append (_("Delete"), "ctx.delete");
        menu.append_section (null, remove);

        popup_context_menu (widget, menu, group, x, y);
    }

    private delegate void ContextAction ();

    private static void add_ctx_action (
        SimpleActionGroup group,
        string name,
        bool enabled,
        owned ContextAction callback
    ) {
        var action = new SimpleAction (name, null);
        action.set_enabled (enabled);
        action.activate.connect (() => callback ());
        group.add_action (action);
    }

    private static Gtk.Button thread_action_button (string icon, string tooltip, string action) {
        var button = new Gtk.Button.from_icon_name (Utils.icon (icon)) {
            tooltip_text = tooltip,
            action_name = action,
            has_frame = false,
        };
        button.add_css_class ("flat");
        button.add_css_class ("message-action-button");
        return button;
    }

    private void popup_context_menu (
        Gtk.Widget widget,
        Menu menu,
        SimpleActionGroup group,
        double x,
        double y
    ) {
        dismiss_context_menu ();
        /* A popover realizes against its parent's surface: on a widget that
         * has left the window (list rebuilt under the click) GTK crashes. */
        if (widget.get_native () == null || !widget.get_realized ())
            return;
        this.context_actions = group;
        this.context_host = widget;
        widget.insert_action_group ("ctx", group);
        insert_action_group ("ctx", group);

        var popover = new Gtk.PopoverMenu.from_model (menu) {
            has_arrow = false,
            halign = Gtk.Align.START,
        };
        popover.set_parent (widget);
        popover.set_pointing_to (Gdk.Rectangle () {
            x = (int) x,
            y = (int) y,
            width = 1,
            height = 1,
        });
        popover.closed.connect (() => {
            Idle.add (() => {
                if (this.context_menu == popover) {
                    this.context_menu = null;
                    if (popover.parent != null)
                        popover.unparent ();
                }
                return Source.REMOVE;
            });
        });
        this.context_menu = popover;

        /* A right-click usually changes the selection first, which reflows
         * the list and the reader in the next frame. Popping up now places
         * and sizes the menu against the old layout; when the anchor then
         * moves, the compositor squeezes the popup and it opens with a
         * scrollbar. Wait for that frame to be laid out, then pop up, and
         * present once more after the first paint so the size is final. */
        var clock = widget.get_frame_clock ();
        if (clock == null) {
            popover.popup ();
            return;
        }
        ulong painted = 0;
        int stage = 0;
        painted = clock.after_paint.connect (() => {
            if (this.context_menu != popover || popover.parent == null || widget.get_native () == null) {
                clock.disconnect (painted);
                return;
            }
            if (stage++ == 0) {
                popover.popup ();
                clock.request_phase (Gdk.FrameClockPhase.LAYOUT);
                return;
            }
            clock.disconnect (painted);
            if (popover.visible)
                popover.present ();
        });
        clock.request_phase (Gdk.FrameClockPhase.LAYOUT);
    }

    private void dismiss_context_menu () {
        var popover = this.context_menu;
        this.context_menu = null;
        if (popover != null && popover.parent != null)
            popover.unparent ();
        if (this.context_host != null) {
            this.context_host.insert_action_group ("ctx", null);
            this.context_host = null;
        }
    }
}
