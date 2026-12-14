/* Mail.Window — folder picker, action enabling, status bar, folder rows, drop targets, collapse. */

public partial class Mail.Window {
    public static async Folder? pick_folder (
        Gtk.Widget parent,
        GenericArray<Folder> folders,
        Folder? current,
        uint count = 1,
        Account? account = null
    ) {
        var description = count > 1
            ? _("Choose where to move the selected messages.")
            : _("Choose where to move this message.");
        var dialog = new Adw.AlertDialog (_("Move to Folder"), description) {
            default_response = "move",
            close_response = "cancel",
        };
        dialog.add_response ("cancel", _("Cancel"));
        dialog.add_response ("move", _("Move"));
        dialog.set_response_appearance ("move", Adw.ResponseAppearance.SUGGESTED);
        dialog.set_response_enabled ("move", false);

        var search = new Gtk.SearchEntry () {
            hexpand = true,
            placeholder_text = _("Search folders"),
        };
        search.stop_search.connect (() => dialog.close ());

        /* Account header stays pinned; folder rows collapse like the sidebar tree. */
        var account_expanded = true;
        var collapsed = new GenericSet<string> (str_hash, str_equal);
        var list = new Gtk.ListBox () {
            selection_mode = Gtk.SelectionMode.SINGLE,
            activate_on_single_click = false,
            valign = Gtk.Align.FILL,
            vexpand = true,
        };
        list.add_css_class ("folder-pick-list");
        list.set_placeholder (new Gtk.Label (_("No matching folders.")) {
            margin_top = 12,
            margin_bottom = 12,
        });
        list.set_filter_func ((row) => {
            var pick = row as FolderPickRow;
            if (pick == null)
                return false;
            return folder_pick_row_visible (
                pick, list, collapsed, account_expanded, search.text.casefold ().strip ()
            );
        });

        FolderPickAccountHeader? account_header = null;
        if (account != null) {
            account_header = new FolderPickAccountHeader (account);
            account_header.expanded = true;
            account_header.toggled.connect (() => {
                account_expanded = account_header.expanded;
                list.invalidate_filter ();
            });
        }

        Folder? picked = null;
        for (uint i = 0; i < folders.length; i++) {
            var folder = folders[i];
            if (current != null && folder.full_name == current.full_name)
                continue;
            if (folder.is_virtual_view)
                continue;

            var pick_row = new FolderPickRow (folder);
            pick_row.expander_toggled.connect (() => {
                var key = pick_row.mail_folder.full_name;
                if (collapsed.contains (key))
                    collapsed.remove (key);
                else
                    collapsed.add (key);
                folder_pick_refresh_expanders (list, collapsed);
                list.invalidate_filter ();
            });
            list.append (pick_row);
        }
        folder_pick_refresh_expanders (list, collapsed);

        list.row_selected.connect ((row) => {
            var pick = row as FolderPickRow;
            if (pick == null || !pick.mail_folder.can_accept_messages) {
                picked = null;
                dialog.set_response_enabled ("move", false);
                return;
            }
            picked = pick.mail_folder;
            dialog.set_response_enabled ("move", true);
        });
        /* Enter / double-click on a writable folder confirms Move (Reddit QoL).
         * Emit the AlertDialog response outside the ListBox activate/key
         * handler — calling response() synchronously left the dialog open
         * after the move (#43). */
        list.row_activated.connect ((row) => {
            var pick = row as FolderPickRow;
            if (pick == null || !pick.mail_folder.can_accept_messages)
                return;
            picked = pick.mail_folder;
            dialog.set_response_enabled ("move", true);
            Idle.add (() => {
                dialog.response ("move");
                dialog.force_close ();
                return Source.REMOVE;
            });
        });

        search.changed.connect (() => {
            var query = search.text.strip ();
            /* Keep the pinned account visible and expand so matches sit under it. */
            if (account_header != null && query.length > 0 && !account_header.expanded)
                account_header.expanded = true;
            /* Search hits show the parent path so omonimi stay distinguishable. */
            for (int i = 0; list.get_row_at_index (i) != null; i++) {
                var pick = list.get_row_at_index (i) as FolderPickRow;
                pick?.set_searching (query.length > 0);
            }
            list.invalidate_filter ();
            list.unselect_all ();
            picked = null;
            dialog.set_response_enabled ("move", false);
        });

        var scrolled = new Gtk.ScrolledWindow () {
            min_content_height = 280,
            max_content_height = 400,
            vexpand = true,
            hscrollbar_policy = Gtk.PolicyType.NEVER,
            child = list,
        };

        var tree = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
        tree.add_css_class ("folder-pick-tree");
        if (account_header != null)
            tree.append (account_header);
        tree.append (scrolled);

        var frame = new Gtk.Frame (null) {
            child = tree,
        };
        frame.add_css_class ("folder-pick-frame");

        var content = new Gtk.Box (Gtk.Orientation.VERTICAL, 10);
        content.append (search);
        content.append (frame);
        dialog.extra_child = content;

        Idle.add (() => {
            search.grab_focus ();
            return Source.REMOVE;
        });

        var response = yield dialog.choose (parent, null);
        return response == "move" ? picked : null;
    }

    private static bool folder_pick_row_visible (
        FolderPickRow target,
        Gtk.ListBox list,
        GenericSet<string> collapsed,
        bool account_expanded,
        string query
    ) {
        if (query.length > 0) {
            return target.mail_folder.name.casefold ().contains (query)
                || target.mail_folder.full_name.casefold ().contains (query);
        }
        if (!account_expanded)
            return false;

        Folder? hide_under = null;
        uint hide_indent = 0;
        for (int i = 0; list.get_row_at_index (i) != null; i++) {
            var row = list.get_row_at_index (i) as FolderPickRow;
            if (row == null)
                continue;

            var folder = row.mail_folder;
            if (hide_under != null && folder.indent > hide_indent) {
                if (row == target)
                    return false;
                continue;
            }

            hide_under = null;
            if (row == target)
                return true;

            if (folder.has_children && collapsed.contains (folder.full_name)) {
                hide_under = folder;
                hide_indent = folder.indent;
            }
        }
        return true;
    }

    private static void folder_pick_refresh_expanders (Gtk.ListBox list, GenericSet<string> collapsed) {
        for (int i = 0; list.get_row_at_index (i) != null; i++) {
            var row = list.get_row_at_index (i) as FolderPickRow;
            if (row == null)
                continue;

            var has_children = false;
            for (int j = i + 1; list.get_row_at_index (j) != null; j++) {
                var next = list.get_row_at_index (j) as FolderPickRow;
                if (next == null)
                    continue;
                has_children = next.mail_folder.indent > row.mail_folder.indent;
                break;
            }
            row.update_expander (has_children, !collapsed.contains (row.mail_folder.full_name));
        }
    }

    private void set_message_actions_enabled (bool enabled) {
        if (!enabled) {
            string[] names = {
                "reply", "reply-all", "forward", "send-again", "move", "archive", "delete",
                "mark-unread", "mark-read", "bookmark", "mark-important", "mark-spam", "print"
            };
            foreach (var name in names)
                set_win_action_enabled (name, false);
            this.message_reader?.set_bookmarked (false);
            this.message_reader?.set_seen (false, false);
            this.message_reader?.set_outgoing (false);
            this.message_reader?.set_important (false, false);
            return;
        }

        update_message_actions ();
    }

    private async void respond_invitation (Invitation invitation, InvitationStatus status) {
        var app = get_application () as Application;
        var account = this.selected_account;
        if (app == null || account == null)
            return;

        var identity = this.mail_session.get_identity (account);
        var email = identity != null ? identity.address : account.email;
        if (email == null || email.length == 0) {
            this.toast_overlay.add_toast (new Adw.Toast (_("This account has no sending identity.")) {
                timeout = 4,
            });
            return;
        }

        /* Accept/Decline: update UI and trash immediately. Calendar receive/send
         * (especially Google) can take many seconds — do not block the mailbox. */
        var leave_mailbox = status != InvitationStatus.TENTATIVE;
        this.message_reader.show_invitation_status (status);
        if (leave_mailbox)
            delete_open_message.begin ();
        else
            this.message_reader.set_invitation_busy (true);

        if (answer_invitation_in_calendar (account, invitation, status)) {
            if (!leave_mailbox)
                this.message_reader.set_invitation_busy (false);
            return;
        }

        var t0 = Utils.sync_tick ();
        try {
            yield app.calendars.respond (invitation, email, account.source_uid, status, null);
            Utils.sync_log ("calendar respond %s".printf (Utils.sync_ms (t0)));
        } catch (Error e) {
            Utils.sync_log ("calendar respond FAILED %s: %s".printf (Utils.sync_ms (t0), e.message));
            this.toast_overlay.add_toast (new Adw.Toast (e.message) {
                timeout = 4,
            });
        } finally {
            if (!leave_mailbox)
                this.message_reader.set_invitation_busy (false);
        }
    }

    private void update_message_actions () {
        /* Disabling the button that was just clicked moves the focus, and
         * notify::focus-widget calls back in here. A second pass changes the
         * button's action while GTK is still walking the first pass's list. */
        if (this.updating_message_actions)
            return;
        this.updating_message_actions = true;
        update_message_actions_now ();
        this.updating_message_actions = false;
    }

    private void update_message_actions_now () {
        var thread_n = selected_thread_count ();
        if (this.thread_action_bar != null)
            this.thread_action_bar.visible = thread_n > 1 && this.thread_revealer.reveal_child;

        var n = selected_count ();
        if (n > 1 && thread_n <= 1) {
            var messages = selected_listed_messages ();
            var has = messages.length > 0;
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
            set_win_action_enabled ("reply", false);
            set_win_action_enabled ("reply-all", false);
            set_win_action_enabled ("forward", false);
            set_win_action_enabled ("send-again", false);
            set_win_action_enabled ("move", has);
            set_win_action_enabled ("archive", any_archive);
            set_win_action_enabled ("delete", has && !focus_in_text_input ());
            set_win_action_enabled ("mark-unread", any_read);
            set_win_action_enabled ("mark-read", any_unread);
            set_win_action_enabled ("bookmark", false);
            set_win_action_enabled ("mark-important", false);
            set_win_action_enabled ("mark-spam", false);
            set_win_action_enabled ("print", false);
            sync_action_bars (!any_unread && any_read, any_unread || any_read, false, false, false, false);
            this.message_reader?.set_priority_badge (false);
            return;
        }

        var bulk_messages = thread_n > 1 ? selected_thread_messages () : null;
        var message = this.open_message;
        var folder = folder_for_message (message);
        var has_message = message != null;
        var has = has_message && this.open_content != null;
        var outgoing = has_message && message.outgoing;
        var draft = is_draft_message (message);
        var outbox = is_outbox_message (message);
        var archived = folder != null && folder.is_archive_mailbox;
        var junk = folder != null && folder.kind == FolderKind.JUNK;
        var any_archive = has_message && !outgoing && !archived && !outbox;
        if (bulk_messages != null) {
            any_archive = false;
            for (uint i = 0; i < bulk_messages.length; i++) {
                if (bulk_messages[i].outgoing || is_outbox_message (bulk_messages[i]))
                    continue;
                var source = folder_for_message (bulk_messages[i]);
                if (source == null || !source.is_archive_mailbox)
                    any_archive = true;
            }
        }

        set_win_action_enabled ("reply", has_message && !outgoing && !draft && !outbox);
        set_win_action_enabled ("reply-all", has_message && !draft && !outbox);
        set_win_action_enabled ("forward", has_message && !draft && !outbox);
        set_win_action_enabled (
            "send-again",
            has_message && ((outgoing && !message.is_placeholder) || draft || outbox)
        );
        set_win_action_enabled ("move", !outbox && (has_message || thread_n > 1));
        set_win_action_enabled ("archive", any_archive);
        set_win_action_enabled ("delete", (has_message || thread_n > 1) && !focus_in_text_input ());
        set_win_action_enabled ("mark-unread", has_message && !outgoing && !outbox && message.seen);
        set_win_action_enabled ("mark-read", has_message && !outgoing && !outbox && !message.seen);
        set_win_action_enabled ("bookmark", has_message && !message.is_placeholder && !outbox);
        var can_important = is_gmail_account () && has_message && !outgoing && !outbox && !message.is_placeholder
            && find_folder_kind (FolderKind.IMPORTANT) != null;
        set_win_action_enabled ("mark-important", can_important);
        set_win_action_enabled ("mark-spam", has_message && !outgoing && !outbox && !junk && find_folder_kind (FolderKind.JUNK) != null);
        set_win_action_enabled ("print", has && !outbox);
        sync_action_bars (
            has_message && message.seen,
            has_message && !outgoing && !outbox,
            has_message && message.flagged,
            can_important,
            has_message && message.important,
            outgoing || outbox,
            draft || outbox
        );
        this.message_reader?.set_priority_badge (has_message && message.important);
    }

    private void sync_action_bars (
        bool seen,
        bool seen_enabled,
        bool bookmarked,
        bool important_visible,
        bool important,
        bool outgoing,
        bool draft = false
    ) {
        this.message_reader?.set_seen (seen, seen_enabled);
        this.message_reader?.set_outgoing (outgoing, draft);
        this.message_reader?.set_bookmarked (bookmarked);
        this.message_reader?.set_important (important_visible, important);
    }

    /* Delete is a window accelerator. While a text field has the cursor it
     * must edit that field; a disabled action lets the key through. */
    private bool focus_in_text_input () {
        for (Gtk.Widget? widget = this.focus_widget; widget != null; widget = widget.parent) {
            if (widget is Gtk.Editable || widget is Gtk.TextView)
                return true;
        }
        return false;
    }

    private void schedule_message_action_refresh () {
        if (this.message_action_refresh_source != 0)
            return;
        this.message_action_refresh_source = Idle.add (() => {
            this.message_action_refresh_source = 0;
            update_message_actions ();
            return Source.REMOVE;
        });
    }

    private void set_win_action_enabled (string name, bool enabled) {
        var action = lookup_action (name) as SimpleAction;
        action?.set_enabled (enabled);
    }

    private void restart_sync_timer () {
        if (this.sync_source != 0) {
            Source.remove (this.sync_source);
            this.sync_source = 0;
        }

        var seconds = this.settings.get_int ("sync-interval");
        if (seconds <= 0)
            return;
        seconds = seconds.clamp (60, 1800);
        this.sync_source = Timeout.add_seconds (seconds, () => {
            Utils.sync_log ("timer fired (%d s)".printf (seconds));
            schedule_mail_check.begin (false);
            return Source.CONTINUE;
        });
    }

    private uint show_sync_status (string text) {
        this.sync_status_token++;
        this.foreground_status_token = this.sync_status_token;
        this.folder_status_label.label = text;
        this.folder_status_bar.visible = true;
        return this.sync_status_token;
    }

    private void hide_sync_status (uint token) {
        if (token != this.sync_status_token)
            return;

        this.foreground_status_token = 0;
        if (this.background_status_text != null) {
            this.folder_status_label.label = this.background_status_text;
            this.folder_status_bar.visible = true;
            return;
        }
        this.folder_status_bar.visible = false;
    }

    /* Startup sync and scheduled sync. A folder click does not push: the bar
     * would flash on every open. While one of these walks is up, the folder
     * it is actually reading replaces the line. */
    private void push_background_status (string text) {
        this.background_status_holders++;
        note_background_status (text);
    }

    private void note_background_status (string text) {
        if (this.background_status_holders <= 0)
            return;
        this.background_status_text = text;
        if (this.foreground_status_token != 0)
            return;
        this.folder_status_label.label = text;
        this.folder_status_bar.visible = true;
    }

    private void pop_background_status () {
        if (this.background_status_holders > 0)
            this.background_status_holders--;
        if (this.background_status_holders > 0)
            return;
        this.background_status_text = null;
        if (this.foreground_status_token != 0)
            return;
        this.folder_status_bar.visible = false;
    }

    private void append_folder_row (Folder folder) {
        var row = new FolderRow (folder);
        connect_folder_row (row);
        this.folder_list.append (row);
    }

    private void connect_folder_row (FolderRow row) {
        /* The row is the signal sender. A lambda capturing it would keep the
         * row alive after the folder list is rebuilt. */
        row.context_pressed.connect (popup_folder_menu);
        row.expander_toggled.connect (toggle_folder_collapsed);

        var target = new Gtk.DropTarget (typeof (MessageDragPayload), Gdk.DragAction.MOVE);
        target.preload = true;
        target.accept.connect (on_folder_drop_accept);
        target.enter.connect (on_folder_drop_enter);
        target.leave.connect (on_folder_drop_leave);
        target.drop.connect (on_folder_drop);
        row.add_controller (target);
    }

    private MessageDragPayload? payload_from_drop_target (Gtk.DropTarget target) {
        var value = target.get_value ();
        if (value.holds (typeof (MessageDragPayload))) {
            var payload = value.get_object () as MessageDragPayload;
            if (payload != null)
                return payload;
        }
        return this.active_message_drag;
    }

    private bool on_folder_drop_accept (Gtk.DropTarget target, Gdk.Drop drop) {
        var row = target.widget as FolderRow;
        if (row == null)
            return false;
        return folder_accepts_message_drop (row.folder, payload_from_drop_target (target));
    }

    private Gdk.DragAction on_folder_drop_enter (Gtk.DropTarget target, double x, double y) {
        var row = target.widget as FolderRow;
        if (row == null)
            return 0;

        var payload = payload_from_drop_target (target);
        clear_folder_drop_highlights ();
        if (!folder_accepts_message_drop (row.folder, payload)) {
            target.reject ();
            return 0;
        }

        row.add_css_class ("folder-drop");
        return Gdk.DragAction.MOVE;
    }

    private void on_folder_drop_leave (Gtk.DropTarget target) {
        var row = target.widget as FolderRow;
        row?.remove_css_class ("folder-drop");
    }

    private bool on_folder_drop (Gtk.DropTarget target, Value value, double x, double y) {
        var row = target.widget as FolderRow;
        row?.remove_css_class ("folder-drop");
        if (row == null)
            return false;

        var payload = value.get_object () as MessageDragPayload;
        if (payload == null)
            payload = this.active_message_drag;
        if (!folder_accepts_message_drop (row.folder, payload))
            return false;

        /* Local optimistic move + deferred registry only — no server flush. */
        transfer_messages (payload.messages, row.folder, false, false);
        this.active_message_drag = null;
        return true;
    }

    private bool on_folder_key_pressed (uint keyval) {
        var row = this.folder_list.get_selected_row () as FolderRow;
        if (row == null || !row.folder.has_children)
            return false;

        var collapsed = folder_is_collapsed (row.folder);
        if ((keyval == Gdk.Key.Left || keyval == Gdk.Key.minus) && !collapsed) {
            toggle_folder_collapsed (row);
            return true;
        }
        if ((keyval == Gdk.Key.Right || keyval == Gdk.Key.plus) && collapsed) {
            toggle_folder_collapsed (row);
            return true;
        }
        return false;
    }

    private string collapse_key (string folder_full) {
        var account = this.selected_account;
        var uid = account != null ? (account.source_uid ?? account.uid) : "";
        return "%s\n%s".printf (uid, folder_full);
    }

    private bool folder_is_collapsed (Folder folder) {
        return this.collapsed_folders.contains (collapse_key (folder.full_name));
    }

    private void toggle_folder_collapsed (FolderRow row) {
        if (!row.folder.has_children)
            return;

        var key = collapse_key (row.folder.full_name);
        if (this.collapsed_folders.contains (key))
            this.collapsed_folders.remove (key);
        else
            this.collapsed_folders.set (key, 1);
        persist_collapsed_folders ();
        apply_folder_collapse ();
    }

    private void persist_collapsed_folders () {
        string[] items = {};
        this.collapsed_folders.foreach ((key, value) => {
            items += key;
        });
        this.settings.set_strv ("collapsed-folders", items);
    }

    private void refresh_folder_expanders () {
        for (int i = 0; this.folder_list.get_row_at_index (i) != null; i++) {
            var row = this.folder_list.get_row_at_index (i) as FolderRow;
            if (row == null)
                continue;
            var has_children = next_folder_indent (i) > row.folder.indent;
            row.update_expander (has_children, !folder_is_collapsed (row.folder));
        }
    }

    private uint next_folder_indent (int index) {
        for (int i = index + 1; this.folder_list.get_row_at_index (i) != null; i++) {
            var row = this.folder_list.get_row_at_index (i) as FolderRow;
            if (row == null || row.folder.is_virtual_view)
                continue;
            return row.folder.indent;
        }
        return 0;
    }

    private void expand_ancestors_of (string? full_name) {
        if (full_name == null || full_name.length == 0)
            return;

        var changed = false;
        for (int i = 0; this.folder_list.get_row_at_index (i) != null; i++) {
            var row = this.folder_list.get_row_at_index (i) as FolderRow;
            if (row == null || !row.folder.has_children)
                continue;
            if (!full_name.has_prefix (row.folder.full_name + "/"))
                continue;
            var key = collapse_key (row.folder.full_name);
            if (!this.collapsed_folders.contains (key))
                continue;
            this.collapsed_folders.remove (key);
            changed = true;
        }
        if (changed)
            persist_collapsed_folders ();
    }

    private void apply_folder_collapse () {
        Folder? hide_under = null;
        uint hide_indent = 0;
        FolderRow? hidden_selected = null;
        FolderRow? collapse_parent = null;

        for (int i = 0; this.folder_list.get_row_at_index (i) != null; i++) {
            var row = this.folder_list.get_row_at_index (i) as FolderRow;
            if (row == null)
                continue;

            var folder = row.folder;
            if (hide_under != null && folder.indent > hide_indent) {
                row.visible = false;
                if (row.is_selected ())
                    hidden_selected = collapse_parent;
                continue;
            }

            hide_under = null;
            row.visible = true;
            row.update_expander (folder.has_children, !folder_is_collapsed (folder));

            if (folder.has_children && folder_is_collapsed (folder)) {
                hide_under = folder;
                hide_indent = folder.indent;
                collapse_parent = row;
            }
        }

        if (hidden_selected != null) {
            this.folder_list.select_row (hidden_selected);
            on_folder_activated (hidden_selected);
        }
    }
}
