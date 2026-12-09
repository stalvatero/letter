/* Mail.Window — reading pane, split widths, folder pane breakpoints, main menu, fullscreen. */

public partial class Mail.Window {
    private void apply_reading_pane () {
        var mode = this.settings.get_string ("reading-pane");
        var split = mode == "right";
        if (split != this.reading_pane_split) {
            if (split)
                enter_split_reading_headers ();
            else
                enter_unified_reading_headers ();
            this.reading_pane_split = split;
            sync_toolbar_header_sizes ();
            if (this.shell_stack != null && this.shell_stack.visible_child_name != "mail")
                place_main_menu (this.shell_stack.visible_child_name);
        }

        if (mode == "bottom") {
            this.message_split.orientation = Gtk.Orientation.VERTICAL;
            this.reader_bin.visible = true;
            this.reader_mail.visible = true;
        } else if (mode == "hidden") {
            this.reader_bin.visible = false;
            this.reader_mail.visible = false;
        } else {
            this.message_split.orientation = Gtk.Orientation.HORIZONTAL;
            this.reader_bin.visible = true;
            this.reader_mail.visible = true;
        }

        sync_window_controls ();
        update_window_width_request ();
        ensure_split_reader_min ();
    }

    private int measure_reader_chrome_min () {
        Gtk.Widget bar = this.reading_pane_split
            ? (Gtk.Widget) this.reader_header
            : this.conversation_header;
        int minimum;
        int natural;
        int minimum_baseline;
        int natural_baseline;
        bar.measure (
            Gtk.Orientation.HORIZONTAL,
            -1,
            out minimum,
            out natural,
            out minimum_baseline,
            out natural_baseline
        );
        return int.max (READER_PANE_MIN, minimum);
    }

    private int split_shell_floor_without_folders () {
        return ACCOUNT_RAIL_WIDTH + MESSAGE_PANE_MIN + measure_reader_chrome_min ();
    }

    private int split_shell_floor_with_folders () {
        return ACCOUNT_RAIL_WIDTH
            + FOLDER_PANE_MIN_WITH_CONTROLS
            + MESSAGE_PANE_MIN
            + measure_reader_chrome_min ();
    }

    private void update_window_width_request () {
        /* Left-side window controls: keep the folder pane (and its HeaderBar)
         * so start buttons never land on the message list when the window
         * shrinks. Floor stays above the former auto-collapse width. */
        if (window_controls_on_start ()) {
            width_request = int.max (
                (int) FOLDER_PANE_NARROW_SP + 1,
                split_shell_floor_with_folders ()
            );
            return;
        }

        /* Hard floor after folders are gone — resize bumps into this instead
         * of clipping menu / minimize / maximize / close (native GTK feel). */
        if (this.reading_pane_split)
            width_request = int.max (WINDOW_MIN_WIDTH, split_shell_floor_without_folders ());
        else
            width_request = WINDOW_MIN_WIDTH;
    }

    private void ensure_split_reader_min () {
        if (!this.reading_pane_split || !this.split_mail.visible || this.clamping_split_mail)
            return;

        var reader_min = measure_reader_chrome_min ();
        this.reader_mail.width_request = reader_min;
        apply_message_pane_preferred ();
    }

    private const int MAIL_SPLIT_HANDLE = 12;

    /* Largest list width the split may use at this size: the reader keeps
     * its chrome minimum and at least (1 − SHARE) of the space. */
    private int message_list_cap (int total, int reader_min) {
        var usable = int.max (0, total - MAIL_SPLIT_HANDLE);
        var cap = int.min (total - reader_min, (int) (usable * MESSAGE_LIST_SHARE));
        return cap.clamp (MESSAGE_PANE_MIN, MESSAGE_PANE_MAX);
    }

    /* Preference while it fits under the cap; under pressure the list follows
     * the cap (1px list per 2px reader) and grows back to the preference. */
    private int message_list_target_width (int total, int reader_min) {
        return int.min (this.message_pane_preferred, message_list_cap (total, reader_min));
    }

    private int split_mail_list_width_for (ListReaderSplit frame, int size) {
        if (!this.reading_pane_split || size <= MAIL_SPLIT_HANDLE)
            return -1;
        return message_list_target_width (size, measure_reader_chrome_min ());
    }

    private int message_split_list_width_for (ListReaderSplit frame, int size) {
        if (this.reading_pane_split
            || this.message_split.orientation != Gtk.Orientation.HORIZONTAL
            || size <= MAIL_SPLIT_HANDLE)
            return -1;
        return message_list_target_width (size, READER_PANE_MIN);
    }

    /* Handle drag: save what the user chose. Dragging against the cap must
     * not lower a wider saved preference. */
    private void commit_message_pane_preferred (int pos, int total, int reader_min) {
        var clamped = pos.clamp (MESSAGE_PANE_MIN, MESSAGE_PANE_MAX);
        if (total > MAIL_SPLIT_HANDLE) {
            var cap = message_list_cap (total, reader_min);
            if (clamped >= cap)
                clamped = int.max (this.message_pane_preferred, cap);
        }
        if (clamped == this.message_pane_preferred)
            return;
        this.message_pane_preferred = clamped;
        this.settings.set_int ("message-pane-width", clamped);
    }

    private void apply_message_pane_preferred () {
        this.split_mail.queue_allocate ();
        this.message_split.queue_allocate ();
    }

    private void enter_split_reading_headers () {
        detach_mail_chrome ();
        this.message_split.start_child = null;
        this.message_split.end_child = null;
        this.list_mail_slot.child = this.list_bin;
        this.reader_mail_slot.child = this.reader_bin;

        this.list_header.title_widget = this.conversation_title;
        this.list_header.pack_start (this.folder_pane_button);
        this.list_header.pack_end (this.search_toggle_button);
        this.list_header.pack_end (this.unread_filter_button);
        this.list_header.pack_end (this.conversation_button);

        this.reader_header.pack_start (this.compose_button);
        if (this.controls_pad != null)
            this.reader_header.pack_end (this.controls_pad);
        this.reader_header.pack_end (this.menu_button);
        this.reader_header.pack_end (this.conversation_sync_spinner);

        this.unified_mail.visible = false;
        this.split_mail.visible = true;
        this.clamping_split_mail = true;
        this.split_mail.position = this.message_pane_preferred.clamp (MESSAGE_PANE_MIN, MESSAGE_PANE_MAX);
        this.clamping_split_mail = false;
    }

    private void enter_unified_reading_headers () {
        detach_mail_chrome ();
        this.list_mail_slot.child = null;
        this.reader_mail_slot.child = null;
        this.message_split.start_child = this.list_bin;
        this.message_split.end_child = this.reader_bin;

        this.conversation_header.pack_start (this.folder_pane_button);
        this.conversation_header.pack_start (this.compose_button);
        this.conversation_header.pack_start (this.conversation_button);
        this.conversation_header.pack_start (this.unread_filter_button);
        this.conversation_header.pack_start (this.search_toggle_button);
        this.conversation_header.title_widget = this.conversation_title;
        if (this.controls_pad != null)
            this.conversation_header.pack_end (this.controls_pad);
        this.conversation_header.pack_end (this.menu_button);
        this.conversation_header.pack_end (this.conversation_sync_spinner);

        this.split_mail.visible = false;
        this.unified_mail.visible = true;
        this.clamping_message_pane = true;
        this.message_split.position = this.message_pane_preferred.clamp (MESSAGE_PANE_MIN, MESSAGE_PANE_MAX);
        this.clamping_message_pane = false;
    }

    private void detach_mail_chrome () {
        header_detach (this.compose_button);
        header_detach (this.folder_pane_button);
        header_detach (this.unread_filter_button);
        header_detach (this.conversation_button);
        header_detach (this.search_toggle_button);
        header_detach (this.menu_button);
        header_detach (this.conversation_sync_spinner);
        header_detach (this.controls_pad);
        if (this.conversation_header.title_widget == this.conversation_title)
            this.conversation_header.title_widget = null;
        if (this.list_header.title_widget == this.conversation_title)
            this.list_header.title_widget = null;
        if (this.reader_header.title_widget == this.conversation_title)
            this.reader_header.title_widget = null;
    }

    private static void header_detach (Gtk.Widget? widget) {
        if (widget == null)
            return;
        var parent = widget.get_parent ();
        if (parent == null)
            return;
        var bar = parent as Adw.HeaderBar;
        if (bar != null)
            bar.remove (widget);
        else if (parent is Gtk.Box)
            ((Gtk.Box) parent).remove (widget);
    }

    private void on_message_pane_resized () {
        if (this.clamping_message_pane || this.reading_pane_split
            || this.message_split_frame.allocating
            || this.message_split.orientation != Gtk.Orientation.HORIZONTAL)
            return;
        commit_message_pane_preferred (
            this.message_split.position, this.message_split.get_width (), READER_PANE_MIN);
    }

    private void on_split_mail_resized () {
        if (this.clamping_split_mail || !this.reading_pane_split
            || this.split_mail_frame.allocating)
            return;
        commit_message_pane_preferred (
            this.split_mail.position, this.split_mail.get_width (), measure_reader_chrome_min ());
    }

    private void bind_folder_pane_narrow_breakpoint () {
        if (this.folder_pane_narrow_break != null)
            return;

        var width = window_controls_on_start () ? 0 : FOLDER_PANE_NARROW_SP;
        var bp = new Adw.Breakpoint (new Adw.BreakpointCondition.length (
            Adw.BreakpointConditionLengthType.MAX_WIDTH,
            width,
            Adw.LengthUnit.SP
        ));
        /* Only setter — Adw animates collapsed; do not also set it in Vala. */
        bp.add_setter (this.folder_pane_split, "collapsed", true);
        add_breakpoint (bp);
        this.folder_pane_narrow_break = bp;
    }

    private void on_folder_pane_window_mapped () {
        if (!this.folder_pane_surface_bound) {
            var surface = get_surface ();
            if (surface != null) {
                surface.notify["width"].connect (queue_folder_pane_width_sync);
                surface.notify["height"].connect (queue_folder_pane_width_sync);
                this.folder_pane_surface_bound = true;
            }
        }
        queue_folder_pane_width_sync ();
    }

    private void queue_folder_pane_width_sync () {
        if (this.folder_pane_width_idle != 0 || this.tearing_down)
            return;
        this.folder_pane_width_idle = Idle.add (() => {
            this.folder_pane_width_idle = 0;
            if (!this.tearing_down)
                sync_folder_pane_to_window_width ();
            return Source.REMOVE;
        });
    }

    private void cancel_folder_pane_hide () {
        if (this.folder_pane_hide_source == 0)
            return;
        Source.remove (this.folder_pane_hide_source);
        this.folder_pane_hide_source = 0;
    }

    /* Breakpoint owns collapsed (animated). On collapse: keep sidebar visible
     * briefly so Adw can run dock→overlay, then close the overlay (slide-out).
     * On expand: restore preference — Adw runs overlay/dock slide-in. */
    private void on_folder_pane_collapsed () {
        if (window_controls_on_start ()) {
            /* Start controls need the folder HeaderBar — undo any collapse. */
            cancel_folder_pane_hide ();
            this.folder_pane_narrow = false;
            this.folder_pane_overlay_wanted = false;
            if (this.folder_pane_split.collapsed)
                this.folder_pane_split.collapsed = false;
            if (!this.folder_pane_split.show_sidebar)
                set_folder_pane_sidebar (true);
            sync_window_controls ();
            update_window_width_request ();
            return;
        }

        if (this.folder_pane_split.collapsed) {
            this.folder_pane_narrow = true;
            this.folder_pane_overlay_wanted = false;
            cancel_folder_pane_hide ();
            if (this.folder_pane_split.show_sidebar) {
                this.folder_pane_hide_source = Timeout.add (280, () => {
                    this.folder_pane_hide_source = 0;
                    if (this.tearing_down
                        || !this.folder_pane_split.collapsed
                        || this.folder_pane_overlay_wanted
                        || window_controls_on_start ())
                        return Source.REMOVE;
                    set_folder_pane_sidebar (false);
                    return Source.REMOVE;
                });
            } else {
                sync_folder_pane_button (false);
            }
        } else {
            cancel_folder_pane_hide ();
            this.folder_pane_narrow = false;
            this.folder_pane_overlay_wanted = false;
            apply_folder_pane (this.settings.get_boolean ("show-mail-folders-pane"));
        }
        sync_window_controls ();
        update_window_width_request ();
    }

    private void sync_folder_pane_to_window_width () {
        if (this.tearing_down)
            return;

        /* Adw reallocates the sidebar from fraction×width on its own —
         * do not rewrite max/fraction here or the pane stays pinned. */
        update_window_width_request ();
        ensure_split_reader_min ();
    }

    private void apply_folder_pane_chrome () {
        this.folder_pane_split.sidebar_width_unit = Adw.LengthUnit.SP;
        this.folder_pane_split.min_sidebar_width = FOLDER_PANE_MIN;
        this.folder_pane_split.max_sidebar_width = FOLDER_PANE_MAX;
        this.folder_pane_split.sidebar_width_fraction = FOLDER_PANE_FRACTION;
        sync_window_controls ();
    }

    private void sync_folder_pane_button (bool show) {
        this.syncing_folder_pane_toggle = true;
        this.folder_pane_button.active = show;
        this.syncing_folder_pane_toggle = false;
        this.folder_pane_button.tooltip_text = show
            ? _("Hide folders")
            : _("Show folders");
    }

    private void set_folder_pane_sidebar (bool show) {
        if (this.folder_pane_split.show_sidebar == show) {
            sync_folder_pane_button (show);
            return;
        }
        this.syncing_folder_pane_toggle = true;
        this.folder_pane_split.show_sidebar = show;
        this.syncing_folder_pane_toggle = false;
        sync_folder_pane_button (show);
    }

    private void apply_folder_pane (bool show) {
        if (!this.folder_pane_split.collapsed)
            apply_folder_pane_chrome ();
        set_folder_pane_sidebar (show);
    }

    private void on_folder_pane_show_sidebar () {
        if (this.syncing_folder_pane_toggle)
            return;

        var show = this.folder_pane_split.show_sidebar;
        sync_folder_pane_button (show);
        /* Overlay open/close while collapsed is temporary; docked toggles
         * persist the preference for restore when the breakpoint lifts. */
        if (this.folder_pane_split.collapsed)
            this.folder_pane_overlay_wanted = show;
        else
            this.settings.set_boolean ("show-mail-folders-pane", show);
        sync_window_controls ();
    }

    private void on_folder_pane_toggled () {
        if (this.syncing_folder_pane_toggle)
            return;

        var show = this.folder_pane_button.active;
        /* Left-side window controls live on the folder HeaderBar — keep it. */
        if (window_controls_on_start () && !show) {
            sync_folder_pane_button (true);
            return;
        }

        this.folder_pane_button.tooltip_text = show
            ? _("Hide folders")
            : _("Show folders");
        if (this.folder_pane_split.collapsed) {
            this.folder_pane_overlay_wanted = show;
            cancel_folder_pane_hide ();
            this.folder_pane_split.show_sidebar = show;
            return;
        }

        this.folder_pane_overlay_wanted = false;
        this.folder_pane_split.show_sidebar = show;
        this.settings.set_boolean ("show-mail-folders-pane", show);
        sync_window_controls ();
        update_window_width_request ();
        ensure_split_reader_min ();
    }

    private void on_toggle_sidebar () {
        if (!ACCOUNT_LIST_PANE_ENABLED) {
            this.folder_pane_button.active = !this.folder_pane_button.active;
            return;
        }
        this.sidebar_button.active = !this.sidebar_button.active;
    }

    private void bind_primary_menu () {
        this.primary_menu_model = this.menu_button.menu_model;
        var popover = new Gtk.PopoverMenu.from_model (this.primary_menu_model);
        popover.add_child (new ThemeSelector (this.settings), "theme");
        this.menu_button.popover = popover;

        var app = get_application () as Application;
        if (app != null)
            app.notify["update-available"].connect (sync_update_badges);
        sync_update_badges ();
    }

    private void sync_update_badges () {
        var app = get_application () as Application;
        var show = app != null && app.update_available;
        if (show)
            this.menu_button.add_css_class ("has-update-badge");
        else
            this.menu_button.remove_css_class ("has-update-badge");
        this.menu_button.tooltip_text = show
            ? _("Main Menu — update available")
            : _("Main Menu");
        set_updates_menu_badged (show);
    }

    /* Native GMenu row keeps Adw padding; badge is a label prefix when needed. */
    private void set_updates_menu_badged (bool badged) {
        var plain = _("Check for _Updates…");
        var marked = "🔴 " + _("Check for _Updates…");
        var want = badged ? marked : plain;
        if (this.primary_menu_model != null)
            replace_updates_menu_label (this.primary_menu_model, want);
    }

    private bool replace_updates_menu_label (MenuModel model, string want) {
        var menu = model as Menu;
        var n = model.get_n_items ();
        for (int i = 0; i < n; i++) {
            var section = model.get_item_link (i, Menu.LINK_SECTION);
            if (section != null) {
                if (replace_updates_menu_label (section, want))
                    return true;
                continue;
            }

            var action = model.get_item_attribute_value (i, Menu.ATTRIBUTE_ACTION, VariantType.STRING);
            if (action == null || action.get_string () != "app.check-updates")
                continue;

            var label = model.get_item_attribute_value (i, Menu.ATTRIBUTE_LABEL, VariantType.STRING);
            var current = label != null ? label.get_string () : "";
            if (current == want)
                return true;
            if (menu == null)
                return false;

            var item = new MenuItem (want, "app.check-updates");
            menu.remove (i);
            menu.insert_item (i, item);
            return true;
        }
        return false;
    }

    private void on_fullscreen () {
        if (fullscreened)
            unfullscreen ();
        else
            fullscreen ();
    }

    private void sync_fullscreen_action () {
        var action = lookup_action ("fullscreen") as SimpleAction;
        action?.set_state (new Variant.boolean (fullscreened));
    }
}
