/* Mail.Window — message list display, list items, drag and drop, selection, bulk reader. */

public partial class Mail.Window {
    private GenericArray<Message> visible_messages (Account account, Folder folder, GenericArray<Message> messages) {
        var visible = new GenericArray<Message> ();
        var present = new HashTable<string, uint8> (str_hash, str_equal);
        for (uint i = 0; i < messages.length; i++) {
            present.set (messages[i].uid, 1);
            if (this.hidden_uids.contains (hide_key (account, folder, messages[i].uid)))
                continue;
            visible.add (messages[i]);
        }

        /* While archive/delete is still flushing, never forget hides — a partial
         * Camel list during folder switch would otherwise drop them and the
         * next full list resurrects the mail as “new”. */
        var keep_hides = this.mail_session != null
            && this.mail_session.folder_has_pending_flags (account, folder);
        if (keep_hides)
            return visible;

        var drop = new GenericArray<string> ();
        var prefix = "%s\n%s\n".printf (account.source_uid ?? account.uid, folder.full_name);
        this.hidden_uids.foreach ((key, value) => {
            if (!key.has_prefix (prefix))
                return;
            var uid = key.substring (prefix.length);
            if (!present.contains (uid))
                drop.add (key);
        });
        for (uint i = 0; i < drop.length; i++)
            this.hidden_uids.remove (drop[i]);

        return visible;
    }

    private void maybe_harvest_sent_recipients (
        Account account,
        Folder folder,
        GenericArray<Message> messages
    ) {
        if (folder.kind != FolderKind.SENT || messages.length == 0)
            return;
        var routing = this.mail_session as RoutingMailBackend;
        if (routing != null
            && routing.restore_sent_address_headers (account, folder, messages))
            queue_header_list_cache_save (account, folder, messages);
        var app = get_application () as Application;
        app?.contacts.harvest_sent_messages (account, messages);
    }

    /* Sent/Drafts is paging once so stripped rows get their mailbox back.
     * A warm tip must not stop that walk after the first page. */
    private bool graph_address_header_repair () {
        var routing = this.mail_session as RoutingMailBackend;
        return routing != null && routing.address_header_repair;
    }

    private void display_messages (Account account, Folder folder, GenericArray<Message> messages) {
        if (this.search_text.length > 0)
            return;

        var with_pending = ensure_optimistic_dest_headers (account, folder, messages) ?? messages;
        var stored = visible_messages (account, folder, with_pending);
        Conversation.prune_duplicate_sends (stored);
        sort_messages_by_date (stored);
        this.message_cache.set (message_cache_key (account, folder), stored);
        for (uint i = 0; i < stored.length; i++)
            stored[i].show_folder = false;
        int total;
        int unread;
        message_counts (stored, out total, out unread);
        /* Partial tip or mid-walk list must not publish as mailbox total. */
        apply_folder_counts_from_list (account, folder, total, unread, stored.length);

        if (this.conversation_view) {
            /* Always group when conversation-view is on — including Archive.
             * Large lists run async with Idle yields so the UI stays responsive.
             * A list already showing this folder is updated in place. */
            if (stored.length >= MailSession.HEADER_LIST_LARGE) {
                if (this.conversation_grouping
                    && this.conversation_grouping_folder == folder.full_name) {
                    this.conversation_grouping_dirty = true;
                    return;
                }
                var has_optimistic = this.optimistic_dest_headers.contains (
                    message_cache_key (account, folder)
                );
                /* Optimistic moves must paint now — quiet regroup can run after
                 * a Camel tip that briefly lacked the local_only header. */
                if (showing_this_folder (folder) && !this.conversation_apply_quiet
                    && !has_optimistic) {
                    schedule_quiet_regroup ();
                    return;
                }
                /* Click lands on rows at once. Threading then updates the model. */
                if (!showing_this_folder (folder) || has_optimistic)
                    show_known_folder_list (account, folder, stored);
                var gen = ++this.display_messages_generation;
                this.conversation_regroup_not_before =
                    get_monotonic_time () + CONVERSATION_REGROUP_GAP_US;
                display_messages_grouped.begin (account, folder, stored, gen);
                return;
            }
            var conversations = Conversation.group (
                stored,
                extra_thread_messages (account, folder)
            );
            finish_display_conversations (
                folder, stored, conversations, showing_this_folder (folder), true
            );
            return;
        }

        finish_display_conversations (folder, stored, Conversation.as_singles (stored));
    }

    /* Paint this folder before threading finishes. A list already built in
     * this session comes back as threads; otherwise the messages themselves. */
    private void show_known_folder_list (
        Account account,
        Folder folder,
        GenericArray<Message> stored
    ) {
        var remembered = this.grouped_list_cache.get (message_cache_key (account, folder));
        if (remembered != null && remembered.length > 0) {
            finish_display_conversations (folder, stored, remembered);
        } else {
            finish_display_conversations (folder, stored, Conversation.as_singles (stored));
        }
        restore_list_scroll (0);
    }

    private void remember_grouped_list (
        Folder folder,
        GenericArray<Conversation> conversations
    ) {
        var account = this.selected_account;
        if (account == null || conversations.length == 0)
            return;
        this.grouped_list_cache.set (
            message_cache_key (account, folder),
            conversations
        );
    }

    private async void display_messages_grouped (
        Account account,
        Folder folder,
        GenericArray<Message> stored,
        uint generation
    ) {
        if (generation != this.display_messages_generation)
            return;
        if (!is_current_folder (folder) || this.search_text.length > 0)
            return;

        var keep_scroll = showing_this_folder (folder);

        this.conversation_grouping = true;
        this.conversation_grouping_folder = folder.full_name;
        try {
            Idle.add (display_messages_grouped.callback);
            yield;
            if (generation != this.display_messages_generation
                || !is_current_folder (folder)
                || this.search_text.length > 0)
                return;

            var extras = extra_thread_messages (account, folder);
            Idle.add (display_messages_grouped.callback);
            yield;
            if (generation != this.display_messages_generation
                || !is_current_folder (folder)
                || this.search_text.length > 0)
                return;

            var conversations = yield Conversation.group_async (stored, extras);
            if (generation != this.display_messages_generation
                || !is_current_folder (folder)
                || this.search_text.length > 0)
                return;

            finish_display_conversations (folder, stored, conversations, keep_scroll, true);
        } finally {
            if (generation == this.display_messages_generation) {
                this.conversation_grouping = false;
                if (!is_current_folder (folder) || this.search_text.length > 0) {
                    this.conversation_grouping_dirty = false;
                } else if (this.conversation_grouping_dirty) {
                    this.conversation_grouping_dirty = false;
                    schedule_quiet_regroup ();
                }
            }
        }
    }

    private void finish_display_conversations (
        Folder folder,
        GenericArray<Message> stored,
        GenericArray<Conversation> conversations,
        bool keep_scroll = false,
        bool remember = false
    ) {
        if (remember)
            remember_grouped_list (folder, conversations);
        var listed = listed_conversations (conversations);
        refresh_folder_badge (folder);
        update_folder_heading (folder, listed.length);

        if (listed.length == 0) {
            this.message_store.remove_all ();
            if (stored.length == 0) {
                show_conversation_placeholder (
                    _("No Messages"),
                    _("This folder is empty.")
                );
            } else {
                show_conversation_placeholder (
                    _("No Unread Messages"),
                    _("Turn off the unread filter to see the rest of this folder.")
                );
            }
            return;
        }

        /* Only skip a full model rebuild when this folder's rows are already
         * on screen — leftover Inbox ids must not block painting Sett. */
        if (showing_this_folder (folder) && same_conversation_ids (listed)) {
            apply_conversation_seen (listed);
            schedule_garbled_preview_repair (folder);
            if (this.unread_only) {
                var still = listed_conversations (listed);
                if (still.length != listed.length) {
                    if (still.length == 0) {
                        this.message_store.remove_all ();
                        show_conversation_placeholder (
                            _("No Unread Messages"),
                            _("Turn off the unread filter to see the rest of this folder.")
                        );
                    } else {
                        show_conversation_list (still, keep_scroll);
                    }
                }
            }
            return;
        }

        show_conversation_list (listed, keep_scroll);
        schedule_garbled_preview_repair (folder);
    }

    /* A just-sent Gmail row stored BODY[1] decoded as base64. The sentence
     * was only letters and spaces, so the list showed symbol soup while the
     * opened body was fine. Replace that snippet from the saved body. */
    private void schedule_garbled_preview_repair (Folder folder) {
        var account = this.selected_account;
        if (account == null || this.mail_session == null)
            return;
        if (!showing_this_folder (folder))
            return;
        uint started = 0;
        var n = this.message_store.n_items;
        for (uint i = 0; i < n && started < 12; i++) {
            var conversation = this.message_store.get_item (i) as Conversation;
            if (conversation == null)
                continue;
            var message = conversation.latest;
            if (message == null || message.uid == null || message.uid.length == 0)
                continue;
            if (message.preview == null || Utils.preview_is_human_text (message.preview))
                continue;
            started++;
            repair_garbled_preview.begin (account, folder, conversation, message);
        }
    }

    private async void repair_garbled_preview (
        Account account,
        Folder folder,
        Conversation conversation,
        Message message
    ) {
        if (this.mail_session == null || message.uid == null)
            return;
        if (message.preview != null && Utils.preview_is_human_text (message.preview))
            return;
        try {
            var content = yield this.mail_session.try_load_body_from_disk (
                account, folder, message.uid, null
            );
            if (content == null)
                return;
            apply_plain_preview (conversation, message, content.plain_text);
        } catch (Error e) {
        }
    }

    private void note_body_preview (Message message, MessageContent content) {
        if (message.preview != null && Utils.preview_is_human_text (message.preview))
            return;
        var n = this.message_store.n_items;
        for (uint i = 0; i < n; i++) {
            var conversation = this.message_store.get_item (i) as Conversation;
            if (conversation == null)
                continue;
            for (uint j = 0; j < conversation.messages.length; j++) {
                var row_message = conversation.messages[j];
                if (row_message.uid != message.uid)
                    continue;
                if ((row_message.folder_full_name ?? "") != (message.folder_full_name ?? ""))
                    continue;
                apply_plain_preview (conversation, row_message, content.plain_text);
                return;
            }
        }
    }

    private void apply_plain_preview (Conversation? conversation, Message message, string? plain) {
        if (message.preview != null && Utils.preview_is_human_text (message.preview))
            return;
        var preview = Utils.sanitize_message_preview (plain);
        if (preview == null || !Utils.preview_is_human_text (preview))
            return;
        if (preview.length > 140)
            preview = preview.substring (0, 140);
        message.preview = preview;
        if (conversation != null && conversation.latest == message)
            conversation.prefer_preview (message);
    }

    private bool same_conversation_ids (GenericArray<Conversation> conversations) {
        if (this.message_store.n_items != conversations.length)
            return false;

        for (uint i = 0; i < conversations.length; i++) {
            var item = this.message_store.get_item (i) as Conversation;
            if (item == null || item.id != conversations[i].id)
                return false;
            if (!same_conversation_messages (item, conversations[i]))
                return false;
        }

        return true;
    }

    private static bool same_conversation_messages (Conversation a, Conversation b) {
        if (a.messages.length != b.messages.length)
            return false;

        var keys = new HashTable<string, uint8> (str_hash, str_equal);
        for (uint i = 0; i < a.messages.length; i++)
            keys.set (message_flag_key (a.messages[i]), 1);
        for (uint i = 0; i < b.messages.length; i++) {
            if (!keys.contains (message_flag_key (b.messages[i])))
                return false;
        }
        return true;
    }

    private static string message_flag_key (Message message) {
        return "%s\n%s".printf (message.folder_full_name ?? "", message.uid);
    }

    private void apply_conversation_seen (GenericArray<Conversation> conversations) {
        var flags = new HashTable<string, bool> (str_hash, str_equal);
        var previews = new HashTable<string, string> (str_hash, str_equal);
        for (uint i = 0; i < conversations.length; i++) {
            var messages = conversations[i].messages;
            for (uint j = 0; j < messages.length; j++) {
                var incoming = messages[j];
                var key = message_flag_key (incoming);
                flags.set (key, incoming.seen);
                if (incoming.preview != null && Utils.preview_is_human_text (incoming.preview))
                    previews.set (key, incoming.preview);
            }
        }

        for (uint i = 0; i < this.message_store.n_items; i++) {
            var conversation = this.message_store.get_item (i) as Conversation;
            if (conversation == null)
                continue;
            for (uint j = 0; j < conversation.messages.length; j++) {
                var message = conversation.messages[j];
                var key = message_flag_key (message);
                if (!flags.contains (key))
                    continue;
                var seen = flags.get (key);
                if (message.seen != seen)
                    message.seen = seen;
                var better = previews.get (key);
                if (better != null
                    && better != message.preview
                    && (message.preview == null || !Utils.preview_is_human_text (message.preview)))
                    message.preview = better;
            }
            conversation.refresh ();
        }
    }

    private void apply_seen_flags (GenericArray<Message> messages) {
        var seen = new HashTable<string, bool> (str_hash, str_equal);
        var flagged = new HashTable<string, bool> (str_hash, str_equal);
        var important = new HashTable<string, bool> (str_hash, str_equal);
        for (uint i = 0; i < messages.length; i++) {
            var key = message_flag_key (messages[i]);
            seen.set (key, messages[i].seen);
            flagged.set (key, messages[i].flagged);
            important.set (key, messages[i].important);
        }

        for (uint i = 0; i < this.message_store.n_items; i++) {
            var conversation = this.message_store.get_item (i) as Conversation;
            if (conversation == null)
                continue;
            for (uint j = 0; j < conversation.messages.length; j++) {
                var message = conversation.messages[j];
                var key = message_flag_key (message);
                if (!seen.contains (key))
                    continue;
                var next_seen = seen.get (key);
                if (message.seen != next_seen)
                    message.seen = next_seen;
                var next_flagged = flagged.get (key);
                if (message.flagged != next_flagged)
                    message.flagged = next_flagged;
                var next_important = important.get (key);
                if (message.important != next_important)
                    message.important = next_important;
            }
            conversation.refresh ();
        }
    }

    private void on_camel_folder_changed (string account_key, string folder_name) {
        var account = this.selected_account;
        if (this.mail_session == null || account == null)
            return;
        if ((account.source_uid ?? account.uid) != account_key)
            return;

        var folder = folder_by_full_name (folder_name);
        if (folder == null)
            return;

        var key = message_cache_key (account, folder);
        var cache = this.message_cache.get (key);
        /* Never install a live-only stub when Letter already has a large index
         * on disk / high-water — that wiped Archive (9k → ~400) after a move
         * flush while the RAM list had been evicted during a header walk. */
        if (cache == null) {
            var from_disk = load_header_list_cache (account, folder);
            if (from_disk != null && from_disk.length > 0) {
                this.message_cache.set (key, from_disk);
                touch_message_cache_key (key);
                cache = from_disk;
                Utils.sync_log (
                    "live folder-changed prime “%s” from disk (%u)".printf (
                        folder.name,
                        from_disk.length
                    )
                );
            }
        }
        var created = cache == null;
        if (created)
            cache = new GenericArray<Message> ();

        var known = snapshot_uids (cache);

        var added = this.mail_session.append_live_headers (account, folder, cache);
        if (created) {
            if (added == 0)
                return;
            var water = header_high_water (account, folder);
            var hint = int.max (folder.total, 0);
            if (water >= MailSession.HEADER_LIST_LARGE
                || hint >= (int) MailSession.HEADER_LIST_LARGE) {
                Utils.sync_log (
                    "live folder-changed skip stub “%s” (+%u, water %u, hint %d)".printf (
                        folder.name,
                        added,
                        water,
                        hint
                    )
                );
                return;
            }
            this.message_cache.set (key, cache);
            touch_message_cache_key (key);
        }
        var removed = this.mail_session.apply_live_flags (account, folder, cache);
        for (uint i = 0; i < removed.length; i++) {
            var uid = removed[i];
            this.hidden_uids.set (hide_key (account, folder, uid), 1);
            for (uint j = 0; j < cache.length; j++) {
                if (cache[j].uid != uid)
                    continue;
                cache.remove_index (j);
                break;
            }
            if (is_current_folder (folder))
                remove_message_from_list (uid, folder.full_name);
        }

        apply_seen_flags (cache);
        if (this.open_message != null)
            update_message_actions ();
        refresh_thread_rows ();
        int total;
        int unread;
        message_counts (cache, out total, out unread);
        apply_folder_counts_from_list (account, folder, total, unread, cache.length);
        refresh_folder_badge (folder);
        sync_bookmarks_folder ();
        sync_important_markers ();
        if (is_current_folder (folder) && this.search_text.length == 0) {
            if (added > 0 || removed.length > 0)
                display_messages (account, folder, cache);
            else if (this.unread_only)
                redisplay_current_list ();
        }
        if (added > 0 && !created)
            notify_new_arrivals (account, folder, cache, known);
    }

    private void show_conversation_list (
        GenericArray<Conversation> conversations,
        bool keep_scroll = false
    ) {
        var scroll_y = keep_scroll ? this.message_scrolled.vadjustment.value : 0;
        var keep_uid = this.open_message_uid;
        var keep_folder = this.open_message != null ? this.open_message.folder_full_name : null;
        var items = new Object[conversations.length];
        uint match = Gtk.INVALID_LIST_POSITION;
        for (uint i = 0; i < conversations.length; i++) {
            items[i] = conversations[i];
            if (keep_uid != null && conversations[i].contains (keep_uid, keep_folder))
                match = i;
        }

        this.restoring_selection = true;
        this.message_selection.unselect_all ();
        this.message_store.splice (0, this.message_store.n_items, items);
        this.list_body.child = this.message_scrolled;
        if (this.list_bin.child != this.list_pane)
            this.list_bin.child = this.list_pane;
        if (match != Gtk.INVALID_LIST_POSITION)
            this.message_selection.select_item (match, true);
        this.selection_anchor = match;
        this.restoring_selection = false;

        if (match != Gtk.INVALID_LIST_POSITION)
            on_message_selection_changed ();
        if (keep_scroll)
            restore_list_scroll (scroll_y);
    }

    private void restore_list_scroll (double y) {
        Idle.add (() => {
            var adj = this.message_scrolled.vadjustment;
            var max = adj.upper - adj.page_size;
            if (max < adj.lower)
                max = adj.lower;
            adj.value = y.clamp (adj.lower, max);
            return Source.REMOVE;
        });
    }

    private void on_message_item_setup (Object object) {
        var item = object as Gtk.ListItem;
        if (item == null)
            return;

        var row = new MessageRow ();
        /* Methods, not lambdas. A closure capturing the row (and its gesture)
         * would keep every discarded list row alive. */
        row.mark_read_clicked.connect (mark_row_read);
        var click = new Gtk.GestureClick () {
            button = Gdk.BUTTON_SECONDARY,
        };
        click.pressed.connect (on_message_secondary_pressed);
        row.add_controller (click);

        /* MOVE — valid folders show the move cursor; invalid ones (and the
         * message list) show the forbidden cursor instead of copy “+”. */
        var drag = new Gtk.DragSource () {
            actions = Gdk.DragAction.MOVE,
        };
        drag.prepare.connect (on_message_drag_prepare);
        drag.drag_begin.connect (on_message_drag_begin);
        drag.drag_end.connect (on_message_drag_end);
        drag.drag_cancel.connect (on_message_drag_cancel);
        row.add_controller (drag);
        item.child = row;
    }

    private void on_message_item_bind (Object object) {
        var item = object as Gtk.ListItem;
        var row = item != null ? item.child as MessageRow : null;
        var conversation = item != null ? item.item as Conversation : null;
        if (row == null || conversation == null)
            return;

        row.list_position = item.position;
        row.bind (conversation, this.search_text.length > 0 ? this.search_tokens : null);
    }

    private void on_message_item_unbind (Object object) {
        var item = object as Gtk.ListItem;
        var row = item != null ? item.child as MessageRow : null;
        if (row != null) {
            row.list_position = Gtk.INVALID_LIST_POSITION;
            row.unbind ();
        }
    }

    private void on_message_secondary_pressed (Gtk.GestureClick click, int n, double x, double y) {
        unowned MessageRow? row = click.widget as MessageRow;
        if (row == null)
            return;
        /* This call may recycle the row. The extra ref lasts until return. */
        row.ref ();
        var conversation = row.conversation;
        var position = position_of_conversation (conversation);
        if (position != Gtk.INVALID_LIST_POSITION)
            row.list_position = position;
        click.set_state (Gtk.EventSequenceState.CLAIMED);
        if (position != Gtk.INVALID_LIST_POSITION && !this.message_selection.is_selected (position))
            this.message_selection.select_item (position, true);
        popup_message_menu (row, x, y, conversation, null);
        row.unref ();
    }

    private uint position_of_conversation (Conversation? conversation) {
        if (conversation == null)
            return Gtk.INVALID_LIST_POSITION;
        var n = this.message_store.n_items;
        for (uint i = 0; i < n; i++) {
            var item = this.message_store.get_item (i) as Conversation;
            if (item == null)
                continue;
            if (item == conversation || item.id == conversation.id)
                return i;
        }
        return Gtk.INVALID_LIST_POSITION;
    }

    private Gdk.ContentProvider? on_message_drag_prepare (Gtk.DragSource drag, double x, double y) {
        unowned MessageRow? row = drag.widget as MessageRow;
        if (row == null)
            return null;
        if (this.selected_folder != null && this.selected_folder.is_local_outbox)
            return null;

        /* Never trust row.list_position after a splice — ListView can lag on
         * rebind, and selecting by a stale index drags the wrong mail. */
        var conversation = row.conversation;
        var position = position_of_conversation (conversation);
        if (position == Gtk.INVALID_LIST_POSITION)
            return null;
        row.list_position = position;
        if (!this.message_selection.is_selected (position))
            this.message_selection.select_item (position, true);

        var messages = selected_listed_messages ();
        var movable = new GenericArray<Message> ();
        for (uint i = 0; i < messages.length; i++) {
            if (is_outbox_message (messages[i]) || messages[i].is_placeholder)
                continue;
            movable.add (messages[i]);
        }
        if (movable.length == 0)
            return null;

        this.active_message_drag = new MessageDragPayload (movable);
        return new Gdk.ContentProvider.for_value (this.active_message_drag);
    }

    private void on_message_drag_begin (Gtk.DragSource drag, Gdk.Drag gdk_drag) {
        this.message_list.add_css_class ("message-list-dragging");
        var count = this.active_message_drag != null ? this.active_message_drag.count : 1;
        /* Frozen Cairo texture — a live DragIcon/widget re-composites every
         * motion frame and fringes a 1px hairline on the card edge (Wayland).
         * Bake @scale pixels, but report logical size so GTK does not show it at 200%. */
        var scale = drag.widget != null ? drag.widget.get_scale_factor () : 1;
        var icon = build_message_drag_paintable (count, scale);
        drag.set_icon (icon, icon.get_intrinsic_width () / 2, icon.get_intrinsic_height () / 2);
    }

    private void on_message_drag_end (Gtk.DragSource drag, Gdk.Drag gdk_drag, bool delete_data) {
        this.message_list.remove_css_class ("message-list-dragging");
        this.active_message_drag = null;
        clear_folder_drop_highlights ();
    }

    private bool on_message_drag_cancel (Gtk.DragSource drag, Gdk.Drag gdk_drag, Gdk.DragCancelReason reason) {
        this.message_list.remove_css_class ("message-list-dragging");
        this.active_message_drag = null;
        clear_folder_drop_highlights ();
        return false;
    }

    private Gdk.DragAction on_message_list_drop_enter (Gtk.DropTarget target, double x, double y) {
        return 0;
    }

    private Gdk.DragAction on_message_list_drop_motion (Gtk.DropTarget target, double x, double y) {
        return 0;
    }

    private static void drag_rounded_rect (Cairo.Context cr, double x, double y, double w, double h, double r) {
        cr.new_sub_path ();
        cr.arc (x + w - r, y + r, r, -Math.PI / 2, 0);
        cr.arc (x + w - r, y + h - r, r, 0, Math.PI / 2);
        cr.arc (x + r, y + h - r, r, Math.PI / 2, Math.PI);
        cr.arc (x + r, y + r, r, Math.PI, 3 * Math.PI / 2);
        cr.close_path ();
    }

    private static Gdk.Paintable build_message_drag_paintable (uint count, int scale) {
        if (scale < 1)
            scale = 1;
        const int width = 128;
        const int height = 56;
        var surface = new Cairo.ImageSurface (Cairo.Format.ARGB32, width * scale, height * scale);
        var cr = new Cairo.Context (surface);
        cr.scale (scale, scale);

        uint cards = uint.min (count < 1 ? 1 : count, 3);
        for (uint i = 0; i < cards; i++) {
            var depth = cards - 1 - i;
            double x = 8 + depth * 5;
            double y = 6 + depth * 4;
            double w = 100;
            double h = 40;
            drag_rounded_rect (cr, x, y, w, h, 8);
            if (depth == 0)
                cr.set_source_rgb (0.98, 0.98, 0.98);
            else
                cr.set_source_rgb (0.93, 0.93, 0.93);
            cr.fill_preserve ();
            cr.set_source_rgba (0.55, 0.55, 0.55, 0.35);
            cr.set_line_width (1.0);
            cr.stroke ();

            if (depth == 0) {
                cr.set_source_rgb (0.55, 0.72, 0.92);
                double ly = y + 10;
                drag_rounded_rect (cr, x + 10, ly, w - 20, 5, 2.5);
                cr.fill ();
                ly += 9;
                drag_rounded_rect (cr, x + 10, ly, w - 20, 5, 2.5);
                cr.fill ();
                ly += 9;
                drag_rounded_rect (cr, x + 10, ly, 48, 5, 2.5);
                cr.fill ();
            }
        }

        if (count > 1) {
            string label = count.to_string ();
            cr.select_font_face ("Sans", Cairo.FontSlant.NORMAL, Cairo.FontWeight.BOLD);
            cr.set_font_size (11);
            Cairo.TextExtents extents;
            cr.text_extents (label, out extents);
            double bw = double.max (22, extents.width + 12);
            double bh = 18;
            double bx = width - bw - 4;
            double by = 2;
            drag_rounded_rect (cr, bx, by, bw, bh, bh / 2);
            cr.set_source_rgb (0.26, 0.52, 0.96);
            cr.fill ();
            cr.set_source_rgb (1, 1, 1);
            cr.move_to (bx + (bw - extents.width) / 2 - extents.x_bearing,
                by + (bh - extents.height) / 2 - extents.y_bearing);
            cr.show_text (label);
        }

        surface.flush ();
        unowned uint8[] data = surface.get_data ();
        var copy = new uint8[surface.get_stride () * surface.get_height ()];
        Memory.copy (copy, data, copy.length);
        var texture = new Gdk.MemoryTexture (
            surface.get_width (),
            surface.get_height (),
            Gdk.MemoryFormat.B8G8R8A8_PREMULTIPLIED,
            new Bytes.take (copy),
            surface.get_stride ()
        );
        return new MessageDragPaintable (texture, width, height);
    }

    private void clear_folder_drop_highlights () {
        for (int i = 0; this.folder_list.get_row_at_index (i) != null; i++) {
            var row = this.folder_list.get_row_at_index (i) as FolderRow;
            row?.remove_css_class ("folder-drop");
        }
    }

    private bool folder_accepts_message_drop (Folder folder, MessageDragPayload? payload) {
        if (folder.is_virtual_view || folder.is_gmail_namespace)
            return false;
        if (payload == null || payload.messages.length == 0)
            return false;
        for (uint i = 0; i < payload.messages.length; i++) {
            var from = folder_for_message (payload.messages[i]);
            if (from != null && from.full_name != folder.full_name)
                return true;
        }
        return false;
    }

    private uint selected_count () {
        return (uint) this.message_selection.get_selection ().get_size ();
    }

    private uint first_selected_position () {
        var bitset = this.message_selection.get_selection ();
        if (bitset.is_empty ())
            return Gtk.INVALID_LIST_POSITION;
        return bitset.get_minimum ();
    }

    private Conversation? selected_conversation () {
        var position = first_selected_position ();
        if (position == Gtk.INVALID_LIST_POSITION)
            return null;
        return this.message_store.get_item (position) as Conversation;
    }

    private GenericArray<Conversation> selected_conversations () {
        var result = new GenericArray<Conversation> ();
        var bitset = this.message_selection.get_selection ();
        var size = bitset.get_size ();
        for (uint64 i = 0; i < size; i++) {
            var conversation = this.message_store.get_item (bitset.get_nth ((uint) i)) as Conversation;
            if (conversation != null)
                result.add (conversation);
        }
        return result;
    }

    private GenericArray<Message> listed_messages_of (Conversation conversation) {
        var listed = new GenericArray<Message> ();
        for (uint i = 0; i < conversation.messages.length; i++) {
            if (conversation.in_list_folder (conversation.messages[i]))
                listed.add (conversation.messages[i]);
        }
        return listed;
    }

    private GenericArray<Message> selected_listed_messages () {
        var messages = new GenericArray<Message> ();
        var conversations = selected_conversations ();
        for (uint i = 0; i < conversations.length; i++) {
            var listed = listed_messages_of (conversations[i]);
            for (uint j = 0; j < listed.length; j++)
                messages.add (listed[j]);
        }
        return messages;
    }

    private uint selected_thread_count () {
        return selected_thread_messages ().length;
    }

    private bool is_thread_bulk () {
        return selected_thread_count () > 1;
    }

    private GenericArray<Message> selected_thread_messages () {
        var messages = new GenericArray<Message> ();
        this.thread_list.selected_foreach ((box, row) => {
            var thread_row = row as ThreadRow;
            if (thread_row != null)
                messages.add (thread_row.message);
        });
        return messages;
    }

    private GenericArray<Message> action_target_messages () {
        var thread = selected_thread_messages ();
        if (thread.length > 1)
            return thread;
        return selected_listed_messages ();
    }

    private uint message_position_at (double x, double y) {
        var picked = this.message_list.pick (x, y, Gtk.PickFlags.DEFAULT);
        while (picked != null && picked != this.message_list) {
            var row = picked as MessageRow;
            if (row != null && row.list_position != Gtk.INVALID_LIST_POSITION)
                return row.list_position;
            picked = picked.get_parent ();
        }
        return Gtk.INVALID_LIST_POSITION;
    }

    private void apply_range_selection (uint position, bool add) {
        var anchor = this.selection_anchor;
        if (anchor == Gtk.INVALID_LIST_POSITION || anchor >= this.message_store.n_items)
            anchor = position;
        var start = uint.min (anchor, position);
        var end = uint.max (anchor, position);
        this.message_selection.select_range (start, end - start + 1, !add);
    }

    private void select_only_position (uint position) {
        if (position == Gtk.INVALID_LIST_POSITION || position >= this.message_store.n_items) {
            this.message_selection.unselect_all ();
            this.selection_anchor = Gtk.INVALID_LIST_POSITION;
            return;
        }

        this.message_selection.select_item (position, true);
        this.selection_anchor = position;
    }

    private void show_bulk_reader (uint n) {
        cancel_mark_seen ();
        this.body_cancellable?.cancel ();
        this.open_content = null;
        this.open_message = null;
        this.open_message_uid = null;
        this.open_conversation = null;
        this.thread_revealer.reveal_child = false;
        this.thread_list.remove_all ();
        this.reader_page.icon_name = Utils.icon ("checkbox-checked-symbolic");
        this.reader_page.title = ngettext (
            "%u conversation selected",
            "%u conversations selected",
            n
        ).printf (n);
        this.reader_page.description = null;
        this.reader_page.child = ensure_bulk_reader_actions ();
        this.reader_bin.child = this.reader_page;
        update_message_actions ();
    }

    private Gtk.Widget ensure_bulk_reader_actions () {
        if (this.bulk_reader_actions != null)
            return this.bulk_reader_actions;

        var box = new Adw.WrapBox () {
            child_spacing = 8,
            line_spacing = 8,
            justify = Adw.JustifyMode.FILL,
            align = 0.5f,
            halign = Gtk.Align.CENTER,
            hexpand = true,
        };
        box.add_css_class ("bulk-reader-actions");
        box.append (bulk_reader_button (
            "package-x-generic-symbolic",
            _("Archive"),
            "win.archive"
        ));
        box.append (bulk_reader_button (
            "folder-symbolic",
            _("Move"),
            "win.move"
        ));
        box.append (bulk_reader_button (
            "mail-read-symbolic",
            _("Mark as Read"),
            "win.mark-read"
        ));
        box.append (bulk_reader_button (
            "mail-unread-symbolic",
            _("Mark as Unread"),
            "win.mark-unread"
        ));
        box.append (bulk_reader_button (
            "user-trash-symbolic",
            _("Delete"),
            "win.delete"
        ));
        /* GTK CSS has no max-width — Adw.Clamp is the supported equivalent. */
        var clamp = new Adw.Clamp () {
            child = box,
            maximum_size = 380,
            tightening_threshold = 280,
            hexpand = true,
        };
        this.bulk_reader_actions = clamp;
        return clamp;
    }

    private static Gtk.Button bulk_reader_button (string icon, string label, string action) {
        var button = new Gtk.Button () {
            action_name = action,
            child = new Adw.ButtonContent () {
                icon_name = Utils.icon (icon),
                label = label,
            },
        };
        button.add_css_class ("pill");
        return button;
    }

    private void on_message_selection_changed () {
        if (this.restoring_selection)
            return;

        var n = selected_count ();
        if (n > 1) {
            show_bulk_reader (n);
            return;
        }
        if (n == 0)
            return;

        var position = first_selected_position ();
        if (position != Gtk.INVALID_LIST_POSITION)
            this.selection_anchor = position;

        var conversation = selected_conversation ();
        if (conversation == null)
            return;

        if (position != Gtk.INVALID_LIST_POSITION)
            remember_list_focus (conversation, position);

        var message = pick_listed_open (conversation);
        if (message == null)
            return;

        /* uid + folder identify the message; the reader conversation may be the
         * thread rather than the flat search row, so do not compare identity. */
        if (this.open_message_uid == message.uid
            && this.open_message != null
            && (this.open_message.folder_full_name ?? "") == (message.folder_full_name ?? "")
            && this.reader_bin.child == this.reader_pane) {
            update_message_actions ();
            return;
        }

        var reader_conversation = reader_conversation_for (conversation, message);
        this.open_conversation = reader_conversation;
        this.open_message_uid = message.uid;
        this.open_message = message;
        cancel_mark_seen ();
        /* White first. Building the conversation list on this same turn
         * would keep the previous mail on screen until that work returns. */
        this.message_reader.hold_white ();
        update_message_actions ();
        if (this.open_reader_source != 0)
            Source.remove (this.open_reader_source);
        this.open_reader_source = Idle.add (() => {
            this.open_reader_source = 0;
            if (this.open_message == null || this.open_message_uid != message.uid)
                return false;
            if ((this.open_message.folder_full_name ?? "") != (message.folder_full_name ?? ""))
                return false;
            fill_thread_list (reader_conversation, message);
            load_message_body.begin (message);
            if (this.search_results != null && this.conversation_view
                && reader_conversation.messages.length <= 1)
                hydrate_search_thread.begin (message, ++this.search_thread_generation);
            return false;
        }, Priority.DEFAULT_IDLE);
    }

    private void on_message_activated (uint position) {
        var conversation = this.message_store.get_item (position) as Conversation;
        if (conversation == null)
            return;

        Message? message;
        if (this.open_conversation == conversation && this.open_message != null
            && conversation.contains (this.open_message.uid, this.open_message.folder_full_name))
            message = this.open_message;
        else
            message = pick_listed_open (conversation);
        if (message == null)
            return;

        if (is_draft_message (message)) {
            edit_draft.begin (message);
            return;
        }

        open_message_window.begin (message);
    }

    private bool is_draft_message (Message? message) {
        if (message == null)
            return false;
        if (message.uid != null && message.uid.has_prefix ("local-draft-"))
            return true;
        var folder = folder_for_message (message);
        return folder != null && folder.kind == FolderKind.DRAFTS;
    }

    private async void edit_draft (Message message) {
        var app = get_application () as Application;
        var account = this.selected_account;
        var folder = folder_for_message (message);
        if (app == null || this.mail_session == null || account == null || folder == null)
            return;

        MessageContent? content = this.open_content;
        if (content == null || this.open_message_uid != message.uid)
            content = this.mail_session.peek_body (account, folder, message.uid);
        if (content == null) {
            try {
                content = yield this.mail_session.load_message (account, folder, message.uid, null);
            } catch (Error e) {
                this.toast_overlay.add_toast (new Adw.Toast (e.message) {
                    timeout = 4,
                });
                return;
            }
        }
        if (content == null)
            return;

        string to;
        string? cc;
        string? bcc;
        Utils.resend_addresses (content, out to, out cc, out bcc);
        var subject = content.subject;
        if (subject == _("(No subject)"))
            subject = "";

        var compose = new ComposeWindow (
            app,
            this.mail_session,
            app.accounts,
            account,
            to,
            cc,
            subject,
            content,
            false,
            bcc,
            false,
            message,
            folder
        );
        compose.present ();
    }
}
