/* Mail.Window — list view state, account rail and sidebar, header bar and window-control chrome. */

public partial class Mail.Window {
    private bool viewing_bookmarks () {
        if (this.selected_folder == null)
            return false;
        if (this.selected_folder.is_bookmarks_view)
            return true;
        return is_gmail_account () && this.selected_folder.kind == FolderKind.STARRED;
    }

    private bool viewing_outbox () {
        return this.selected_folder != null && this.selected_folder.is_local_outbox;
    }

    private bool is_gmail_account () {
        var account = this.selected_account;
        if (account == null)
            return false;
        if (account.kind == AccountKind.GOOGLE)
            return true;
        /* Identity letter-imap may still be kind=IMAP until catalog remap. */
        var email = (account.email ?? "").down ();
        return email.has_suffix ("@gmail.com") || email.has_suffix ("@googlemail.com");
    }

    private void redisplay_current_list () {
        var account = this.selected_account;
        var folder = this.selected_folder;
        if (account == null || folder == null)
            return;

        if (folder.is_local_outbox) {
            show_outbox_messages ();
            return;
        }
        if (folder.is_bookmarks_view) {
            show_bookmarked_messages ();
            return;
        }

        var cache = this.message_cache.get (message_cache_key (account, folder));
        if (cache == null) {
            load_messages.begin (folder);
            return;
        }

        display_messages (account, folder, cache);
    }

    private void highlight_selected_folder () {
        var folder = this.selected_folder;
        if (folder == null)
            return;

        for (int i = 0; this.folder_list.get_row_at_index (i) != null; i++) {
            var row = this.folder_list.get_row_at_index (i) as FolderRow;
            if (row == null || row.folder.full_name != folder.full_name)
                continue;
            this.folder_list.select_row (row);
            return;
        }
    }

    private void on_unread_filter_toggled () {
        this.unread_only = this.unread_filter_button.active;
        this.unread_filter_button.tooltip_text = this.unread_only
            ? _("Showing unread messages")
            : _("Show unread only");
        if (this.search_text.length > 0 && this.search_results != null)
            display_search_results (this.search_results);
        else
            redisplay_current_list ();
    }

    private void on_conversation_toggled () {
        this.settings.set_boolean ("conversation-view", this.conversation_button.active);
    }

    private void on_conversation_view_setting () {
        var enabled = this.settings.get_boolean ("conversation-view");
        if (this.conversation_button.active != enabled)
            this.conversation_button.active = enabled;
        this.conversation_view = enabled;
        this.conversation_button.tooltip_text = enabled
            ? _("Showing conversations")
            : _("Group by conversation");
        if (this.search_text.length > 0 && this.search_results != null)
            display_search_results (this.search_results);
        else
            redisplay_current_list ();
    }

    private void schedule_mark_seen (Account account, Folder folder, Message message) {
        cancel_mark_seen ();
        if (message.seen)
            return;

        var mode = this.settings.get_string ("mark-as-read");
        if (mode == "never")
            return;

        if (mode != "delay") {
            commit_mark_seen (account, folder, message);
            return;
        }

        var uid = message.uid;
        this.mark_seen_source = Timeout.add_seconds (5, () => {
            this.mark_seen_source = 0;
            if (this.open_message_uid != uid || this.open_message == null)
                return Source.REMOVE;
            if (!is_current_account (account))
                return Source.REMOVE;
            commit_mark_seen (account, folder, this.open_message);
            return Source.REMOVE;
        });
    }

    private void commit_mark_seen (Account account, Folder folder, Message message) {
        if (message.seen)
            return;

        mark_message_seen (message, folder);
        this.mail_session.queue_mark_seen (account, folder, message.uid);
    }

    private void cancel_mark_seen () {
        if (this.mark_seen_source != 0) {
            Source.remove (this.mark_seen_source);
            this.mark_seen_source = 0;
        }
    }

    private void on_mark_as_read_setting () {
        if (this.settings.get_string ("mark-as-read") == "never")
            cancel_mark_seen ();
    }

    private Folder? folder_for_message (Message? message) {
        if (message != null && message.folder_full_name != null) {
            var folders = folders_from_tree ();
            for (uint i = 0; i < folders.length; i++) {
                if (folders[i].full_name == message.folder_full_name)
                    return folders[i];
            }
        }

        return this.selected_folder;
    }

    private bool is_current_folder (Folder folder) {
        return this.selected_folder != null && this.selected_folder.full_name == folder.full_name;
    }

    private void on_account_activated (Gtk.ListBoxRow row) {
        var account_row = row as AccountRow;
        if (account_row == null)
            return;
        activate_account (account_row.account);
    }

    private void activate_account (Account account) {
        if (this.selecting_account && this.selected_account != null
            && accounts_are_same (this.selected_account, account))
            return;

        /* Close the previous account's undo window only. Deferred moves/flags
         * stay in the registry until the sync timer or F5. */
        if (this.selected_account != null && !accounts_are_same (this.selected_account, account)) {
            commit_pending_transfer_undo ();
            remember_folder_tree (this.selected_account, folders_from_tree (false));
        }

        this.selecting_account = true;
        this.selected_account = account;
        this.selected_folder = null;
        this.bookmarks_folder = null;
        clear_search_state ();
        this.settings.set_string ("last-account-uid", account.source_uid ?? account.uid);
        this.folder_title.title = account.display_name;
        this.folder_title.subtitle = account.has_mail
            ? account.kind.label ()
            : _("Offline");
        this.idle_cancellable?.cancel ();
        this.idle_cancellable = new Cancellable ();
        this.folder_sync_pending_name = null;
        this.folder_sync_serial++;
        this.mail_session?.unwatch_all_folders ();
        bind_reader_mailbox ();
        sync_account_selection (account);
        this.selecting_account = false;
        load_folders.begin (account);
    }

    private void sync_account_selection (Account account) {
        for (int i = 0; this.account_list.get_row_at_index (i) != null; i++) {
            var row = this.account_list.get_row_at_index (i) as AccountRow;
            if (row != null && accounts_are_same (row.account, account)) {
                this.account_list.select_row (row);
                break;
            }
        }

        for (var child = this.account_rail_list.get_first_child (); child != null; child = child.get_next_sibling ()) {
            var button = rail_button_from_child (child);
            if (button == null)
                continue;
            var rail_account = button.get_data<Account> ("account");
            button.active = rail_account != null && accounts_are_same (rail_account, account);
        }
    }

    private Gtk.ToggleButton? rail_button_from_child (Gtk.Widget child) {
        var button = child as Gtk.ToggleButton;
        if (button != null)
            return button;

        var box = child as Gtk.Box;
        if (box == null)
            return null;
        return box.get_first_child () as Gtk.ToggleButton;
    }

    private void fill_account_rail () {
        var guard = this.selecting_account;
        this.selecting_account = true;
        this.account_rail_generation++;

        Gtk.Widget? child = this.account_rail_list.get_first_child ();
        while (child != null) {
            var next = child.get_next_sibling ();
            this.account_rail_list.remove (child);
            child = next;
        }

        Gtk.ToggleButton? group = null;
        for (int i = 0; this.account_list.get_row_at_index (i) != null; i++) {
            var row = this.account_list.get_row_at_index (i) as AccountRow;
            if (row == null)
                continue;

            var account = row.account;
            var tooltip = account.email != null && account.email.length > 0
                ? account.email
                : account.display_name;
            var button = new Gtk.ToggleButton () {
                tooltip_text = tooltip,
                valign = Gtk.Align.CENTER,
                halign = Gtk.Align.CENTER,
                hexpand = true,
            };
            button.add_css_class ("flat");
            button.add_css_class ("account-rail-icon");
            if (!account.has_mail)
                button.add_css_class ("account-offline");
            if (group != null)
                button.group = group;
            else
                group = button;
            button.set_data ("account", account);
            if (this.settings.get_boolean ("account-avatars")) {
                button.child = new Adw.Avatar (28, account_avatar_label (account), true);
                show_account_avatar.begin (button, account, this.account_rail_generation);
            } else {
                /* Brand only on the rail — provenance is in the expanded list. */
                button.child = Utils.account_brand_image (account, 28);
            }
            button.tooltip_text = tooltip;
            button.toggled.connect (() => {
                if (!button.active || this.selecting_account)
                    return;
                show_shell_mode ("mail");
                if (this.selected_account != null && accounts_are_same (this.selected_account, account))
                    return;
                activate_account (account);
            });
            if (this.selected_account != null && accounts_are_same (this.selected_account, account))
                button.active = true;

            this.account_rail_list.append (button);
        }

        sync_toolbar_header_sizes ();
        if (this.selected_account != null)
            sync_account_selection (this.selected_account);
        this.selecting_account = guard;
    }

    private static string account_avatar_label (Account account) {
        if (account.display_name != null && account.display_name.strip ().length > 0)
            return account.display_name;
        if (account.email != null && account.email.length > 0)
            return account.email;
        return "?";
    }

    private async void show_account_avatar (Gtk.ToggleButton button, Account account, uint generation) {
        var goa = (get_application () as Application)?.accounts.goa;
        var picture = yield this.account_avatars.load_for_account (account, goa);
        if (generation != this.account_rail_generation || picture == null)
            return;
        if (button.get_parent () == null)
            return;
        var avatar = button.child as Adw.Avatar;
        if (avatar != null) {
            avatar.custom_image = picture;
        } else {
            avatar = new Adw.Avatar (28, account_avatar_label (account), true);
            avatar.custom_image = picture;
            button.child = avatar;
        }
    }

    /* Align folder / list / reader headers (account list pane optional). */
    private void sync_toolbar_header_sizes () {
        this.account_header_sizes = new Gtk.SizeGroup (Gtk.SizeGroupMode.VERTICAL);
        if (ACCOUNT_LIST_PANE_ENABLED)
            this.account_header_sizes.add_widget (this.account_header);
        this.account_header_sizes.add_widget (this.folder_header);
        if (this.reading_pane_split) {
            this.account_header_sizes.add_widget (this.list_header);
            this.account_header_sizes.add_widget (this.reader_header);
        } else {
            this.account_header_sizes.add_widget (this.conversation_header);
        }
    }

    /* Multipane chrome: only the leftmost HeaderBar may show start window
     * controls, and only the rightmost may show end controls. GTK then
     * places close/minimize/maximize from gtk-decoration-layout (Tweaks).
     * Without start on the folder pane, left-side decorations vanish. */
    private void sync_window_controls () {
        this.account_header.show_start_title_buttons = false;
        this.account_header.show_end_title_buttons = false;
        this.folder_header.show_start_title_buttons = false;
        this.folder_header.show_end_title_buttons = false;
        this.list_header.show_start_title_buttons = false;
        this.list_header.show_end_title_buttons = false;
        this.reader_header.show_start_title_buttons = false;
        this.reader_header.show_end_title_buttons = false;
        this.conversation_header.show_start_title_buttons = false;
        this.conversation_header.show_end_title_buttons = false;

        reserve_window_controls ();

        if (!this.folder_pane_split.collapsed) {
            this.folder_pane_split.min_sidebar_width = window_controls_on_start ()
                ? FOLDER_PANE_MIN_WITH_CONTROLS
                : FOLDER_PANE_MIN;
        }
        sync_folder_pane_for_start_controls ();
    }

    private Adw.HeaderBar? leftmost_chrome_header () {
        if (ACCOUNT_LIST_PANE_ENABLED
            && this.account_pane.visible
            && this.folder_split.show_sidebar)
            return this.account_header;

        /* Folder list is the natural left chrome (account list pane is off). */
        if (this.folder_pane_split.show_sidebar)
            return this.folder_header;

        if (this.reading_pane_split)
            return this.list_header;
        return this.conversation_header;
    }

    private Adw.HeaderBar? rightmost_chrome_header () {
        if (this.reading_pane_split && this.reader_mail.visible)
            return this.reader_header;
        return this.conversation_header;
    }

    /* gtk-decoration-layout start segment non-empty → Tweaks put controls left.
     * The “icon” token is only the app mark, not a window button. */
    private static bool window_controls_on_start () {
        var settings = Gtk.Settings.get_default ();
        if (settings == null)
            return false;
        var layout = settings.gtk_decoration_layout ?? "";
        var colon = layout.index_of_char (':');
        if (colon <= 0)
            return false;
        return decoration_side_has_controls (layout.substring (0, colon));
    }

    /* True when the setting changed and a follow-up notify will run the sync. */
    private static bool hide_header_app_icon () {
        var settings = Gtk.Settings.get_default ();
        if (settings == null)
            return false;
        var layout = settings.gtk_decoration_layout ?? "";
        var stripped = decoration_layout_without_icon (layout);
        if (stripped == layout)
            return false;
        settings.gtk_decoration_layout = stripped;
        return true;
    }

    private static string decoration_layout_without_icon (string layout) {
        var colon = layout.index_of_char (':');
        if (colon < 0)
            return strip_decoration_icon_tokens (layout);
        var start = strip_decoration_icon_tokens (layout.substring (0, colon));
        var end = strip_decoration_icon_tokens (layout.substring (colon + 1));
        return "%s:%s".printf (start, end);
    }

    private static string strip_decoration_icon_tokens (string side) {
        var builder = new StringBuilder ();
        foreach (var part in side.split (",")) {
            var token = part.strip ();
            if (token.length == 0 || token == "icon")
                continue;
            if (builder.len > 0)
                builder.append_c (',');
            builder.append (token);
        }
        return builder.str;
    }

    private static bool decoration_side_has_controls (string side) {
        foreach (var part in side.split (",")) {
            var token = part.strip ();
            if (token.length > 0 && token != "icon")
                return true;
        }
        return false;
    }

    /* With left-side window controls the folder pane must stay docked: if it
     * collapses, start buttons jump onto the message list and clip it.
     * ApplicationWindow cannot remove breakpoints — idle the narrow one with
     * max-width 0 instead. */
    private void sync_folder_pane_for_start_controls () {
        bind_folder_pane_narrow_breakpoint ();
        if (this.folder_pane_narrow_break == null)
            return;

        if (window_controls_on_start ()) {
            this.folder_pane_narrow_break.condition = new Adw.BreakpointCondition.length (
                Adw.BreakpointConditionLengthType.MAX_WIDTH,
                0,
                Adw.LengthUnit.SP
            );
            cancel_folder_pane_hide ();
            this.folder_pane_narrow = false;
            this.folder_pane_overlay_wanted = false;
            if (this.folder_pane_split.collapsed)
                this.folder_pane_split.collapsed = false;
            if (!this.folder_pane_split.show_sidebar)
                set_folder_pane_sidebar (true);
            return;
        }

        this.folder_pane_narrow_break.condition = new Adw.BreakpointCondition.length (
            Adw.BreakpointConditionLengthType.MAX_WIDTH,
            FOLDER_PANE_NARROW_SP,
            Adw.LengthUnit.SP
        );
    }

    private void apply_account_sidebar (bool expanded) {
        if (!ACCOUNT_LIST_PANE_ENABLED) {
            this.account_pane.visible = false;
            this.folder_split.show_sidebar = false;
            this.sidebar_button.visible = false;
            apply_account_rail ();
            sync_window_controls ();
            return;
        }

        this.account_pane.visible = true;
        this.sidebar_button.visible = true;
        this.folder_split.show_sidebar = expanded;
        this.folder_split.min_sidebar_width = ACCOUNT_PANE_MIN;
        this.folder_split.max_sidebar_width = ACCOUNT_PANE_MAX;
        this.folder_split.sidebar_width_fraction = 0.22f;
        this.sidebar_button.tooltip_text = expanded
            ? _("Hide account list")
            : _("Show account list");
        apply_account_rail ();
        sync_window_controls ();
    }

    private void apply_account_rail () {
        /* Legacy: "hide" was a colour-mode choice; migrate to the enable switch. */
        if (this.settings.get_string ("account-rail") == "hide") {
            this.settings.set_boolean ("account-rail-enabled", false);
            this.settings.set_string ("account-rail", "default");
        }

        var enabled = this.settings.get_boolean ("account-rail-enabled");
        var mode = this.settings.get_string ("account-rail");
        this.account_rail.remove_css_class ("rail-theme");
        this.account_rail.remove_css_class ("rail-custom");
        clear_account_rail_custom_css ();

        if (!enabled) {
            this.account_rail.visible = false;
            return;
        }

        this.account_rail.visible = true;
        if (mode == "theme") {
            this.account_rail.add_css_class ("rail-theme");
        } else if (mode == "custom") {
            this.account_rail.add_css_class ("rail-custom");
            apply_account_rail_custom_css (this.settings.get_string ("account-rail-color"));
        }
    }

    private void clear_account_rail_custom_css () {
        if (this.account_rail_css == null)
            return;
        Gtk.StyleContext.remove_provider_for_display (
            this.account_rail.get_display (),
            this.account_rail_css
        );
        this.account_rail_css = null;
    }

    private void apply_account_rail_custom_css (string color) {
        var hex = color.strip ();
        if (hex.length == 0)
            hex = "#3584e4";
        if (!hex.has_prefix ("#"))
            hex = "#" + hex;

        var rgba = Gdk.RGBA ();
        if (!rgba.parse (hex))
            rgba.parse ("#3584e4");
        var fg = rail_contrast_fg (rgba);

        clear_account_rail_custom_css ();
        this.account_rail_css = new Gtk.CssProvider ();
        this.account_rail_css.load_from_string (
            ".account-rail.rail-custom { --letter-rail-bg: %s; --letter-rail-fg: %s; }".printf (
                hex,
                fg
            )
        );
        Gtk.StyleContext.add_provider_for_display (
            this.account_rail.get_display (),
            this.account_rail_css,
            Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION + 1
        );
    }

    private static string rail_contrast_fg (Gdk.RGBA bg) {
        /* Relative luminance (sRGB). */
        double lum = 0.2126 * bg.red + 0.7152 * bg.green + 0.0722 * bg.blue;
        return lum > 0.55 ? "#1c1c1c" : "#ffffff";
    }

    private void on_folder_split_collapsed () {
        if (!this.folder_split.collapsed)
            return;
        /* On narrow widths the account pane becomes an overlay. Keep the rail
         * pinned; do not leave the account list covering the mailbox. */
        if (this.sidebar_button.active)
            this.sidebar_button.active = false;
    }

    private void set_conversation_heading (string title, string? subtitle) {
        this.conversation_title.title = title;
        this.conversation_title.subtitle = subtitle ?? "";
        apply_offline_heading ();
    }

    private void apply_offline_heading () {
        if (this.selected_account == null || this.selected_account.has_mail)
            return;

        if (this.conversation_title.title == null || this.conversation_title.title.length == 0)
            this.conversation_title.title = _("Offline");
        this.conversation_title.subtitle = _("Offline — enable the service in Online Accounts settings");
    }
}
