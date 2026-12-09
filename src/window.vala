[GtkTemplate (ui = "/io/github/stalvatero/Letter/window.ui")]
public class Mail.Window : Adw.ApplicationWindow {
    static construct {
        typeof (SearchField).ensure ();
        typeof (ListReaderSplit).ensure ();
    }
    private const int ACCOUNT_PANE_MIN = 220;
    private const int ACCOUNT_PANE_MAX = 320;
    /* Online Accounts list pane (between rail and folders). Disabled while we
     * gather feedback — account switch stays on the rail; add accounts from
     * Preferences. Set true to restore the pane + header toggle. */
    private const bool ACCOUNT_LIST_PANE_ENABLED = false;
    /* Adw.OverlaySplitView: width = clamp(fraction×view, min, max).
     * At the 920sp collapse the split is ~870px wide (window − rail); with
     * 0.21 that lands near 180 — the usable minimum before hide. */
    private const int FOLDER_PANE_MIN = 180;
    /* Room for close/minimize/maximize when Tweaks puts window controls on
     * the start of the folder-pane HeaderBar (same idea as Files’ wider
     * sidebar with left decorations). */
    private const int FOLDER_PANE_MIN_WITH_CONTROLS = 220;
    private const int FOLDER_PANE_MAX = 260;
    private const double FOLDER_PANE_FRACTION = 0.21;
    /* Slightly above 900sp so header window controls are not clipped on
     * the last pixels of shrink before collapse. */
    private const double FOLDER_PANE_NARROW_SP = 920;
    private const int MESSAGE_PANE_MIN = 260;
    private const int MESSAGE_PANE_MAX = 560;
    /* Under window pressure the list may use at most this share of the
     * list+reader split (reader keeps the rest). ⅓ ⇒ ~1px list per 2px
     * reader while both shrink — starts well before the reader chrome min. */
    private const double MESSAGE_LIST_SHARE = 1.0 / 3.0;
    /* Compose + menu + window controls in the split reader header.
     * Action bar / important icon clip inside the reader; these must not. */
    private const int READER_PANE_MIN = 320;
    private const int ACCOUNT_RAIL_WIDTH = 48;
    private const int WINDOW_MIN_WIDTH = 800;
    private const int WINDOW_MIN_HEIGHT = 520;

    [GtkChild]
    private unowned Adw.ToastOverlay toast_overlay;
    [GtkChild]
    private unowned Adw.OverlaySplitView folder_split;
    [GtkChild]
    private unowned Gtk.Box account_rail;
    [GtkChild]
    private unowned Gtk.Box account_rail_list;
    [GtkChild]
    private unowned Gtk.Separator account_rail_separator;
    [GtkChild]
    private unowned Gtk.Box account_rail_modes;
    [GtkChild]
    private unowned Gtk.ToggleButton calendar_mode_button;
    [GtkChild]
    private unowned Gtk.ToggleButton contacts_mode_button;
    [GtkChild]
    private unowned Adw.ToolbarView account_pane;
    [GtkChild]
    private unowned Adw.HeaderBar account_header;
    [GtkChild]
    private unowned Adw.Bin sidebar_bin;
    [GtkChild]
    private unowned Adw.StatusPage no_accounts_page;
    [GtkChild]
    private unowned Adw.OverlaySplitView folder_pane_split;
    [GtkChild]
    private unowned Adw.ToolbarView folder_mail;
    [GtkChild]
    private unowned Gtk.Box account_source_hint;
    [GtkChild]
    private unowned Gtk.Label account_source_hint_label;
    [GtkChild]
    private unowned Adw.HeaderBar folder_header;
    [GtkChild]
    private unowned Gtk.ToggleButton sidebar_button;
    [GtkChild]
    private unowned Gtk.ToggleButton folder_pane_button;
    [GtkChild]
    private unowned Adw.WindowTitle folder_title;
    [GtkChild]
    private unowned Adw.Bin folder_bin;
    [GtkChild]
    private unowned Adw.StatusPage no_folders_page;
    [GtkChild]
    private unowned Gtk.Box mail_area;
    [GtkChild]
    private unowned Adw.ToolbarView unified_mail;
    [GtkChild]
    private unowned Adw.HeaderBar conversation_header;
    [GtkChild]
    private unowned Gtk.Button compose_button;
    [GtkChild]
    private unowned Gtk.Image compose_icon;
    [GtkChild]
    private unowned Gtk.Label compose_label;
    [GtkChild]
    private unowned Adw.WindowTitle conversation_title;
    [GtkChild]
    private unowned Gtk.ToggleButton unread_filter_button;
    [GtkChild]
    private unowned Gtk.ToggleButton conversation_button;
    [GtkChild]
    private unowned Gtk.ToggleButton search_toggle_button;
    private SearchField message_search;
    private Gtk.SearchBar message_search_bar;
    [GtkChild]
    private unowned Gtk.MenuButton menu_button;
    /* Blueprint menu model — keep a ref so badge label edits hit the live GMenu. */
    private MenuModel? primary_menu_model;
    [GtkChild]
    private unowned Gtk.Paned message_split;
    [GtkChild]
    private unowned ListReaderSplit message_split_frame;
    [GtkChild]
    private unowned Adw.Bin list_bin;
    [GtkChild]
    private unowned Adw.StatusPage conversation_page;
    [GtkChild]
    private unowned Adw.Bin reader_bin;
    [GtkChild]
    private unowned Adw.StatusPage reader_page;
    private Gtk.Widget? bulk_reader_actions;
    [GtkChild]
    private unowned Adw.Spinner conversation_sync_spinner;
    [GtkChild]
    private unowned Gtk.Paned split_mail;
    [GtkChild]
    private unowned ListReaderSplit split_mail_frame;
    [GtkChild]
    private unowned Adw.ToolbarView list_mail;
    [GtkChild]
    private unowned Adw.HeaderBar list_header;
    [GtkChild]
    private unowned Adw.Bin list_mail_slot;
    [GtkChild]
    private unowned Adw.ToolbarView reader_mail;
    [GtkChild]
    private unowned Adw.HeaderBar reader_header;
    [GtkChild]
    private unowned Adw.Bin reader_mail_slot;
    [GtkChild]
    private unowned Gtk.Box folder_status_bar;
    [GtkChild]
    private unowned Gtk.Label folder_status_label;
    private bool reading_pane_split;
    private bool clamping_split_mail;

    private Settings settings;
    private AccountAvatars account_avatars = new AccountAvatars ();
    private uint account_rail_generation;
    private Gtk.CssProvider? account_rail_css;
    private MessageDragPayload? active_message_drag;
    private Gtk.ListBox account_list;
    private Gtk.ListBox folder_list;
    private Gtk.ListView message_list;
    private GLib.ListStore message_store;
    private Gtk.MultiSelection message_selection;
    private uint selection_anchor = Gtk.INVALID_LIST_POSITION;
    private string? list_focus_conversation_id;
    private uint list_focus_index = Gtk.INVALID_LIST_POSITION;
    private Gtk.ScrolledWindow account_scrolled;
    private Gtk.ScrolledWindow folder_scrolled;
    private Gtk.ScrolledWindow message_scrolled;
    private Gtk.Box list_pane;
    private Adw.Bin list_body;
    private Gtk.Label search_cache_notice;
    private Gtk.Box search_actions;
    private Gtk.Button search_match_any_button;
    private Gtk.Button search_deeper_button;
    private Gtk.Revealer search_deeper_bar;
    private MailBackend? mail_session;
    private Account? selected_account;
    private bool selecting_account;
    private bool shell_mode_guard;
    private Gtk.Stack? shell_stack;
    private Gtk.WindowControls end_window_controls;
    private Gtk.WindowControls start_window_controls;
    private Gtk.Box controls_pad;
    private ContactsView? contacts_view;
    private CalendarView? calendar_view;
    private Folder? selected_folder;
    private Folder? bookmarks_folder;
    private Folder? outbox_folder;
    private MessageReader message_reader;
    private Gtk.Box reader_pane;
    private Gtk.Revealer thread_revealer;
    private Gtk.ScrolledWindow thread_scroll;
    private Gtk.ListBox thread_list;
    private Gtk.Box? thread_action_bar;
    private bool restoring_thread;
    private uint thread_scroll_source;
    /* Conversation rows are built after the reader has painted white. */
    private uint open_reader_source;
    private Cancellable? folder_cancellable;
    private Cancellable? body_cancellable;
    private Cancellable? idle_cancellable;
    private bool clamping_message_pane;
    /* User-chosen list width; window shrink may go below, grow stops here. */
    private int message_pane_preferred;
    private bool syncing_folder_pane_toggle;
    /* True while window is under the narrow breakpoint / chrome floor.
     * Restore runs only when stably wide again. */
    private bool folder_pane_narrow;
    /* User opened folders as overlay while narrow; cleared on widen/autohide. */
    private bool folder_pane_overlay_wanted;
    private uint folder_pane_width_idle;
    private uint folder_pane_hide_source;
    private bool folder_pane_surface_bound;
    private Adw.Breakpoint? folder_pane_narrow_break;
    private Adw.SpinnerPaintable folder_spinner;
    private Adw.SpinnerPaintable conversation_spinner;
    private HashTable<string, GenericArray<Message>> message_cache;
    private HashTable<string, int64?> message_cache_touched;
    private HashTable<string, uint> header_cache_save_sources;
    private HashTable<string, GenericArray<Folder>> folder_tree_cache;
    private Gtk.PopoverMenu? context_menu;
    private SimpleActionGroup? context_actions;
    private Gtk.Widget? context_host;
    private string? open_message_uid;
    private MessageContent? open_content;
    private Message? open_message;
    private Conversation? open_conversation;
    private uint sync_source;
    /* Max Letter headers ever seen per folder — survives a false shrink. */
    private HashTable<string, uint> header_count_high_water;
    /* Header refresh_info in flight. A short tip is left alone. A long
     * until-done walk can be cut for send or the timer: each finished Graph
     * page is already saved, so the next slice continues from that page. */
    private bool camel_align_busy;
    private string? camel_align_name;
    private string? camel_align_full_name;
    private Cancellable? camel_align_cancellable;
    private uint camel_align_had_headers;
    private bool camel_align_user_force;
    private bool camel_align_until_done;
    private string? last_align_error;
    /* Send asked a long header walk to stop at the last saved page. */
    private bool sync_yielded_for_send;
    /* Timer/F5 while a header slice or folder sync is running. */
    private bool mail_check_parked;
    private bool mail_check_parked_force_tree;
    private bool mail_check_wanted;
    private bool mailbox_bootstrapping;
    private bool folder_tree_needs_refresh;
    /* False only while the first cached folder of this account is shown.
     * That open is startup sync. A later click is folder sync. */
    private bool folder_clicks_sync;
    private bool startup_sync_active;
    private bool scheduled_sync_active;
    /* Accounts that already ran I1 this process — re-select → timer (I3), not
     * another full startup cascade. */
    private HashTable<string, uint8> startup_sync_done_accounts;
    private bool folder_sync_active;
    private uint folder_sync_serial;
    private uint folder_sync_running_serial;
    private string? folder_sync_pending_name;
    private bool body_fetch_active;
    private bool send_in_progress;
    /* startup sync opens the app, scheduled sync is the timer and F5,
     * folder sync is a click, body fetch is one missing message body. */
    private string sync_log_name = "startup sync";
    private HashTable<string, uint8> notified_uids;
    /* Aggregate sound: at most one beep per burst / mail-check cycle. */
    private int64 last_notification_sound_at;
    private bool restoring_selection;
    private string? pending_select_uid;
    private bool tearing_down;
    private HashTable<string, uint8> hidden_uids;
    /* Optimistic move headers keyed by message_cache_key — survive RAM/disk
     * eviction so opening the destination before F5 still lists them. */
    private HashTable<string, GenericArray<Message>> optimistic_dest_headers;
    private PendingTransferUndo? pending_transfer_undo;
    /* One toast for Queued → Sent (HIGH re-queues the previous toast; reuse). */
    private Adw.Toast? send_lifecycle_toast;
    /* Sticky “could not send” toasts — dismiss when the same item later sends. */
    private HashTable<string, Adw.Toast> outbox_attention_toasts;
    private HashTable<string, uint8> collapsed_folders;
    private Gtk.SizeGroup account_header_sizes;
    private uint sync_status_token;
    /* Foreground lines (send, search, open) own the bar. Startup sync and
     * scheduled sync keep a line underneath and show it again when the
     * foreground line goes away. */
    private uint foreground_status_token;
    private string? background_status_text;
    private int background_status_holders;
    private uint send_status_token;
    private bool unread_only;
    private bool conversation_view;
    private uint conversation_index_source;
    private uint message_action_refresh_source;
    private bool updating_message_actions;
    private uint mark_seen_source;
    /* Thousands missing — not Online Archive ±noise. */
    private const int LARGE_HEADER_GAP = 500;
    private SearchQuery search_query = new SearchQuery ();
    private string search_text = "";
    private GenericArray<string> search_tokens = new GenericArray<string> ();
    private uint search_source;
    private GenericArray<Message>? search_results;
    private HashTable<string, Conversation>? search_threads;
    private uint search_generation;
    private uint search_thread_generation;
    private bool clearing_search;
    private bool search_busy;
    private bool search_deeper_consumed;
    private const int SEARCH_LIMIT = 400;
    private uint display_messages_generation;
    /* A large conversation list is already on screen. Regroup in the
     * background and splice the model; do not cover the rows with the
     * grouping spinner. */
    private bool conversation_grouping;
    private bool conversation_grouping_dirty;
    private bool conversation_apply_quiet;
    private string? conversation_grouping_folder;
    private int64 conversation_regroup_not_before;
    private const int64 CONVERSATION_REGROUP_GAP_US = 4 * 1000 * 1000;
    /* Last threaded list for a folder, kept for this session so a click can
     * paint it at once. Not written to disk. */
    private HashTable<string, GenericArray<Conversation>> grouped_list_cache;

    private const ActionEntry[] WINDOW_ACTIONS = {
        { "toggle-sidebar", on_toggle_sidebar },
        { "compose", on_compose },
        { "refresh", on_refresh },
        { "search", on_search },
        { "reply", on_reply },
        { "reply-all", on_reply_all },
        { "forward", on_forward },
        { "send-again", on_send_again },
        { "move", on_move },
        { "archive", on_archive },
        { "delete", on_delete },
        { "mark-unread", on_mark_unread },
        { "mark-read", on_mark_read },
        { "bookmark", on_bookmark },
        { "mark-important", on_mark_important },
        { "mark-spam", on_mark_spam },
        { "print", on_print },
        { "zoom-in", on_zoom_in },
        { "zoom-out", on_zoom_out },
        { "zoom-reset", on_zoom_reset },
        { "fullscreen", on_fullscreen, null, "false" },
        { "undo", on_undo },
    };

    private enum ComposeKind {
        REPLY,
        REPLY_ALL,
        FORWARD,
        SEND_AGAIN
    }

    public Window (Application app) {
        Object (application: app);

        this.message_search = new SearchField () {
            hexpand = true,
            halign = Gtk.Align.FILL,
            width_request = 0,
            margin_start = 12,
            margin_end = 12,
            margin_top = 4,
            margin_bottom = 4,
            placeholder_text = _("Search"),
        };
        this.message_search.add_css_class ("mail-search-field");
        this.settings = new Settings (Config.APP_ID);
        add_action_entries (WINDOW_ACTIONS, this);
        Utils.add_mail_letter_shortcuts (this);
        set_message_actions_enabled (false);
        notify["focus-widget"].connect (() => update_message_actions ());
        notify["fullscreened"].connect (sync_fullscreen_action);
        bind_primary_menu ();

        if (Config.PROFILE == "development")
            add_css_class ("devel");

        this.title = Utils.app_display_name ();
        this.conversation_title.title = Utils.app_display_name ();
        /* Chrome icons apply at startup only — switching set asks for a restart. */
        apply_chrome_icons ();

        if (Environment.get_variable ("LETTER_SKIP_GOA") == "1") {
            this.account_source_hint_label.label = _(
                "Letter Identity only (LETTER_SKIP_GOA). Add mail with Add Account — GNOME Online Accounts are ignored."
            );
        }

        default_width = this.settings.get_int ("window-width")
            .clamp (WINDOW_MIN_WIDTH, 4000);
        default_height = this.settings.get_int ("window-height")
            .clamp (WINDOW_MIN_HEIGHT, 4000);
        maximized = this.settings.get_boolean ("window-maximized");
        height_request = WINDOW_MIN_HEIGHT;
        update_window_width_request ();
        if (ACCOUNT_LIST_PANE_ENABLED) {
            this.sidebar_button.active = this.settings.get_boolean ("show-folder-sidebar");
            this.sidebar_button.toggled.connect (() => {
                apply_account_sidebar (this.sidebar_button.active);
            });
            this.folder_split.notify["show-sidebar"].connect (() => {
                if (this.sidebar_button.active != this.folder_split.show_sidebar)
                    this.sidebar_button.active = this.folder_split.show_sidebar;
            });
            this.folder_split.notify["collapsed"].connect (on_folder_split_collapsed);
            apply_account_sidebar (this.sidebar_button.active);
            if (this.folder_split.collapsed)
                on_folder_split_collapsed ();
        } else {
            apply_account_sidebar (false);
        }
        this.settings.changed["account-rail-enabled"].connect (apply_account_rail);
        this.settings.changed["account-rail"].connect (apply_account_rail);
        this.settings.changed["account-rail-color"].connect (apply_account_rail);
        this.settings.changed["account-avatars"].connect (fill_account_rail);
        this.settings.changed["account-order"].connect (on_accounts_changed);
        apply_account_rail ();
        this.folder_pane_button.toggled.connect (on_folder_pane_toggled);
        this.folder_pane_split.notify["show-sidebar"].connect (on_folder_pane_show_sidebar);
        /* Same pattern as the account OverlaySplitView: breakpoint owns
         * collapsed (animated); we only mirror show-sidebar. */
        this.folder_pane_split.notify["collapsed"].connect (on_folder_pane_collapsed);
        var gtk_settings = Gtk.Settings.get_default ();
        if (gtk_settings != null) {
            /* KDE puts the app icon in the header via gtk-decoration-layout
             * (“icon:…”). Drop that token so Letter matches clients that do
             * not draw a second mark inside the window. */
            hide_header_app_icon ();
            gtk_settings.notify["gtk-decoration-layout"].connect (() => {
                if (hide_header_app_icon ())
                    return;
                sync_folder_pane_for_start_controls ();
                sync_window_controls ();
                update_window_width_request ();
            });
        }
        sync_folder_pane_for_start_controls ();
        apply_folder_pane_chrome ();
        if (this.folder_pane_split.collapsed && !window_controls_on_start ())
            on_folder_pane_collapsed ();
        else
            apply_folder_pane (this.settings.get_boolean ("show-mail-folders-pane"));
        this.map.connect (on_folder_pane_window_mapped);
        if (get_mapped ())
            on_folder_pane_window_mapped ();
        this.message_pane_preferred = this.settings.get_int ("message-pane-width")
            .clamp (MESSAGE_PANE_MIN, MESSAGE_PANE_MAX);
        this.message_split.position = this.message_pane_preferred;
        this.split_mail.position = this.message_pane_preferred;
        this.message_split.notify["position"].connect (on_message_pane_resized);
        this.split_mail.notify["position"].connect (on_split_mail_resized);
        this.split_mail_frame.list_width_for.connect (split_mail_list_width_for);
        this.message_split_frame.list_width_for.connect (message_split_list_width_for);
        this.settings.changed["reading-pane"].connect (apply_reading_pane);
        apply_reading_pane ();

        this.folder_spinner = new Adw.SpinnerPaintable (this.no_folders_page);
        this.conversation_spinner = new Adw.SpinnerPaintable (this.conversation_page);
        this.message_cache = new HashTable<string, GenericArray<Message>> (str_hash, str_equal);
        this.grouped_list_cache = new HashTable<string, GenericArray<Conversation>> (str_hash, str_equal);
        this.message_cache_touched = new HashTable<string, int64?> (str_hash, str_equal);
        this.header_cache_save_sources = new HashTable<string, uint> (str_hash, str_equal);
        this.folder_tree_cache = new HashTable<string, GenericArray<Folder>> (str_hash, str_equal);
        this.hidden_uids = new HashTable<string, uint8> (str_hash, str_equal);
        this.optimistic_dest_headers = new HashTable<string, GenericArray<Message>> (str_hash, str_equal);
        this.outbox_attention_toasts = new HashTable<string, Adw.Toast> (str_hash, str_equal);
        this.collapsed_folders = new HashTable<string, uint8> (str_hash, str_equal);
        this.account_header_sizes = new Gtk.SizeGroup (Gtk.SizeGroupMode.VERTICAL);
        sync_toolbar_header_sizes ();
        sync_window_controls ();
        foreach (var key in this.settings.get_strv ("collapsed-folders")) {
            if (key.length > 0)
                this.collapsed_folders.set (key, 1);
        }
        this.notified_uids = new HashTable<string, uint8> (str_hash, str_equal);
        this.startup_sync_done_accounts = new HashTable<string, uint8> (str_hash, str_equal);
        this.header_count_high_water = new HashTable<string, uint> (str_hash, str_equal);
        this.message_reader = new MessageReader ();
        this.message_reader.set_contacts (app.contacts);
        this.message_reader.invitation_respond.connect ((invitation, status) => {
            respond_invitation.begin (invitation, status);
        });
        this.message_reader.compose_to.connect (on_compose_to);
        this.message_reader.forward_image.connect (on_forward_image);
        this.thread_list = new Gtk.ListBox () {
            selection_mode = Gtk.SelectionMode.MULTIPLE,
            hexpand = true,
            show_separators = false,
            activate_on_single_click = false,
        };
        this.thread_list.add_css_class ("thread-list");
        this.thread_list.row_selected.connect (on_thread_row_selected);
        this.thread_list.row_activated.connect (on_thread_row_activated);
        this.thread_list.selected_rows_changed.connect (on_thread_selection_changed);
        var thread_keys = new Gtk.EventControllerKey ();
        thread_keys.key_pressed.connect ((keyval, keycode, state) => {
            if (keyval == Gdk.Key.a && (state & Gdk.ModifierType.CONTROL_MASK) != 0) {
                this.thread_list.select_all ();
                return true;
            }
            return false;
        });
        this.thread_list.add_controller (thread_keys);
        var thread_title = new Gtk.Label (_("Messages in this conversation")) {
            xalign = 0,
            wrap = true,
            hexpand = true,
            use_markup = false,
        };
        thread_title.add_css_class ("thread-strip-title");
        thread_title.add_css_class ("caption-heading");
        this.thread_action_bar = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) {
            valign = Gtk.Align.CENTER,
            visible = false,
        };
        this.thread_action_bar.add_css_class ("thread-action-bar");
        this.thread_action_bar.append (thread_action_button ("package-x-generic-symbolic", _("Archive"), "win.archive"));
        this.thread_action_bar.append (thread_action_button ("folder-symbolic", _("Move"), "win.move"));
        this.thread_action_bar.append (thread_action_button ("user-trash-symbolic", _("Delete"), "win.delete"));
        var thread_header = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8) {
            hexpand = true,
            valign = Gtk.Align.CENTER,
        };
        thread_header.add_css_class ("thread-strip-header");
        thread_header.append (thread_title);
        thread_header.append (this.thread_action_bar);
        this.thread_scroll = new Gtk.ScrolledWindow () {
            hscrollbar_policy = Gtk.PolicyType.NEVER,
            vscrollbar_policy = Gtk.PolicyType.AUTOMATIC,
            hexpand = true,
            max_content_height = 168,
            propagate_natural_height = true,
            child = this.thread_list,
        };
        var thread_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
        thread_box.add_css_class ("thread-strip");
        thread_box.append (thread_header);
        thread_box.append (this.thread_scroll);
        this.thread_revealer = new Gtk.Revealer () {
            child = thread_box,
            transition_type = Gtk.RevealerTransitionType.SLIDE_DOWN,
        };
        this.reader_pane = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
        this.reader_pane.append (this.thread_revealer);
        this.reader_pane.append (this.message_reader);

        this.account_list = new Gtk.ListBox () {
            selection_mode = Gtk.SelectionMode.SINGLE,
            valign = Gtk.Align.START,
            hexpand = true,
        };
        this.account_list.add_css_class ("navigation-sidebar");
        this.account_list.add_css_class ("account-list");
        this.account_list.row_activated.connect (on_account_activated);

        this.folder_list = new Gtk.ListBox () {
            selection_mode = Gtk.SelectionMode.SINGLE,
            valign = Gtk.Align.START,
            hexpand = true,
        };
        this.folder_list.add_css_class ("navigation-sidebar");
        this.folder_list.add_css_class ("folder-list");
        this.folder_list.row_activated.connect (on_folder_activated);
        var folder_keys = new Gtk.EventControllerKey ();
        folder_keys.key_pressed.connect ((keyval, keycode, state) => {
            return on_folder_key_pressed (keyval);
        });
        this.folder_list.add_controller (folder_keys);

        this.message_store = new ListStore (typeof (Conversation));
        this.message_selection = new Gtk.MultiSelection (this.message_store);
        var factory = new Gtk.SignalListItemFactory ();
        factory.setup.connect (on_message_item_setup);
        factory.bind.connect (on_message_item_bind);
        factory.unbind.connect (on_message_item_unbind);
        this.message_list = new Gtk.ListView (this.message_selection, factory) {
            hexpand = true,
            vexpand = true,
            single_click_activate = false,
        };
        this.message_list.add_css_class ("message-list");
        this.message_selection.selection_changed.connect ((pos, n) => {
            on_message_selection_changed ();
        });
        this.message_list.activate.connect (on_message_activated);
        var alt_click = new Gtk.GestureClick () {
            button = Gdk.BUTTON_PRIMARY,
        };
        alt_click.set_propagation_phase (Gtk.PropagationPhase.CAPTURE);
        alt_click.pressed.connect ((n_press, x, y) => {
            var state = alt_click.get_current_event_state ();
            if ((state & Gdk.ModifierType.ALT_MASK) == 0)
                return;
            var position = message_position_at (x, y);
            if (position == Gtk.INVALID_LIST_POSITION)
                return;
            apply_range_selection (position, (state & Gdk.ModifierType.CONTROL_MASK) != 0);
            alt_click.set_state (Gtk.EventSequenceState.CLAIMED);
        });
        this.message_list.add_controller (alt_click);
        var keys = new Gtk.EventControllerKey ();
        keys.key_pressed.connect ((keyval, keycode, state) => {
            if (keyval == Gdk.Key.a && (state & Gdk.ModifierType.CONTROL_MASK) != 0) {
                this.message_selection.select_all ();
                return true;
            }
            return false;
        });
        this.message_list.add_controller (keys);
        /* Own DropTarget that refuses our payload so Gtk.ListView never
         * arms its insertion dndtarget (thin line above/below the row). */
        var message_drop_reject = new Gtk.DropTarget (
            typeof (MessageDragPayload),
            Gdk.DragAction.MOVE
        );
        message_drop_reject.propagation_phase = Gtk.PropagationPhase.CAPTURE;
        message_drop_reject.enter.connect (on_message_list_drop_enter);
        message_drop_reject.motion.connect (on_message_list_drop_motion);
        this.message_list.add_controller (message_drop_reject);

        this.account_scrolled = new Gtk.ScrolledWindow () {
            hscrollbar_policy = Gtk.PolicyType.NEVER,
            hexpand = true,
            vexpand = true,
            child = this.account_list,
        };
        this.folder_scrolled = new Gtk.ScrolledWindow () {
            hscrollbar_policy = Gtk.PolicyType.NEVER,
            hexpand = true,
            vexpand = true,
            child = this.folder_list,
        };
        this.search_match_any_button = new Gtk.Button.with_label (_("Match any word"));
        this.search_match_any_button.add_css_class ("pill");
        this.search_match_any_button.clicked.connect (on_search_match_any);
        this.search_deeper_button = new Gtk.Button.with_label (_("Search earlier messages"));
        this.search_deeper_button.add_css_class ("pill");
        this.search_deeper_button.add_css_class ("suggested-action");
        this.search_deeper_button.clicked.connect (() => {
            deepen_local_search.begin ();
        });
        this.search_actions = new Gtk.Box (Gtk.Orientation.VERTICAL, 8) {
            halign = Gtk.Align.CENTER,
            margin_top = 8,
        };
        this.search_actions.append (this.search_match_any_button);
        this.search_actions.append (this.search_deeper_button);

        var deeper_footer = new Gtk.Box (Gtk.Orientation.VERTICAL, 8) {
            hexpand = true,
            margin_start = 0,
            margin_end = 0,
            margin_top = 0,
            margin_bottom = 0,
        };
        deeper_footer.add_css_class ("search-deeper-bar");
        this.search_cache_notice = new Gtk.Label (
            _("Can’t find what you’re looking for? Search more items by clicking the button below. It may take a few more seconds.")
        ) {
            wrap = true,
            justify = Gtk.Justification.CENTER,
            xalign = 0.5f,
            hexpand = true,
            margin_start = 16,
            margin_end = 16,
            margin_top = 10,
        };
        this.search_cache_notice.add_css_class ("caption");
        var deeper_button = new Gtk.Button.with_label (_("Search earlier messages")) {
            halign = Gtk.Align.CENTER,
            margin_bottom = 12,
        };
        deeper_button.add_css_class ("pill");
        deeper_button.clicked.connect (() => {
            deepen_local_search.begin ();
        });
        deeper_footer.append (this.search_cache_notice);
        deeper_footer.append (deeper_button);
        this.search_deeper_bar = new Gtk.Revealer () {
            child = deeper_footer,
            transition_type = Gtk.RevealerTransitionType.SLIDE_UP,
            hexpand = true,
            reveal_child = false,
        };
        /* ListView must be the ScrolledWindow child (it is GtkScrollable).
         * Nesting it in a Box broke virtualization — only the first few rows
         * painted, then blank scroll space on Archive/Sent. */
        this.message_scrolled = new Gtk.ScrolledWindow () {
            hscrollbar_policy = Gtk.PolicyType.NEVER,
            hexpand = true,
            vexpand = true,
            child = this.message_list,
        };
        var escape = new Gtk.EventControllerKey ();
        escape.set_propagation_phase (Gtk.PropagationPhase.CAPTURE);
        escape.key_pressed.connect (on_escape_key_pressed);
        /* Blueprint Window exposes add_controller(ShortcutController); cast to Widget. */
        ((Gtk.Widget) this).add_controller (escape);
        this.list_body = new Adw.Bin () {
            hexpand = true,
            vexpand = true,
            child = this.message_scrolled,
        };
        this.list_pane = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
        this.message_search_bar = new Gtk.SearchBar () {
            hexpand = true,
            search_mode_enabled = false,
            child = this.message_search,
        };
        this.list_pane.append (this.message_search_bar);
        this.list_pane.append (this.list_body);
        this.list_pane.append (this.search_deeper_bar);

        this.unread_filter_button.toggled.connect (on_unread_filter_toggled);
        this.search_toggle_button.toggled.connect (on_search_toggled);
        this.conversation_view = this.settings.get_boolean ("conversation-view");
        this.conversation_button.active = this.conversation_view;
        this.conversation_button.tooltip_text = this.conversation_view
            ? _("Showing conversations")
            : _("Group by conversation");
        this.conversation_button.toggled.connect (on_conversation_toggled);
        this.settings.changed["conversation-view"].connect (on_conversation_view_setting);
        this.message_search.query_changed.connect (on_search_query_edited);
        this.message_search.activated.connect (on_search_activated);
        this.message_search.stopped.connect (on_search_stopped);
        this.message_search.tooltip_text = SearchQuery.filter_hint ();
        this.message_search.bind_contacts (app.contacts);
        this.settings.changed["mark-as-read"].connect (on_mark_as_read_setting);

        install_shell_modes ();
        app.accounts.changed.connect (on_accounts_changed);
        on_accounts_changed ();

        this.settings.changed["sync-interval"].connect (restart_sync_timer);
        this.settings.changed["body-cache-days"].connect (() => {
            /* Expand/shrink preference window — reset cursors and pull the
             * open folder immediately (F5 alone only tips Inbox-tree). */
            this.mail_session?.reset_prefetch_progress ();
            var account = this.selected_account;
            var folder = this.selected_folder;
            if (account == null || folder == null || folder.is_virtual_view)
                return;
            if (this.idle_cancellable == null)
                this.idle_cancellable = new Cancellable ();
            prefetch_folder_bodies.begin (
                account,
                folder,
                this.idle_cancellable,
                false
            );
        });
        restart_sync_timer ();

        close_request.connect (on_close_request);
    }

    private void install_shell_modes () {
        var shell = this.folder_split.get_parent () as Gtk.Box;
        if (shell == null)
            return;
        shell.remove (this.folder_split);
        this.shell_stack = new Gtk.Stack () {
            hexpand = true,
            vexpand = true,
            hhomogeneous = false,
            vhomogeneous = false,
            transition_type = Gtk.StackTransitionType.NONE,
        };
        this.shell_stack.add_named (this.folder_split, "mail");
        this.contacts_view = new ContactsView ();
        this.contacts_view.compose_to.connect ((name, email) => {
            on_compose_to (new Recipient () {
                name = name,
                email = email,
            });
        });
        this.shell_stack.add_named (this.contacts_view, "contacts");
        this.calendar_view = new CalendarView ();
        this.shell_stack.add_named (this.calendar_view, "calendar");
        shell.append (this.shell_stack);
        install_window_controls ();

        this.contacts_mode_button.toggled.connect (on_contacts_mode_toggled);
        this.calendar_mode_button.toggled.connect (on_calendar_mode_toggled);
    }

    private void on_contacts_mode_toggled () {
        if (this.shell_mode_guard)
            return;
        if (this.contacts_mode_button.active)
            show_shell_mode ("contacts");
        else if (!this.calendar_mode_button.active)
            show_shell_mode ("mail");
    }

    private void on_calendar_mode_toggled () {
        if (this.shell_mode_guard)
            return;
        if (this.calendar_mode_button.active)
            show_shell_mode ("calendar");
        else if (!this.contacts_mode_button.active)
            show_shell_mode ("mail");
    }

    private void show_shell_mode (string mode) {
        if (this.shell_stack == null)
            return;
        this.shell_mode_guard = true;
        this.contacts_mode_button.active = mode == "contacts";
        this.calendar_mode_button.active = mode == "calendar";
        this.shell_mode_guard = false;
        this.shell_stack.visible_child_name = mode;
        place_main_menu (mode);
        if (mode == "mail") {
            if (this.selected_account != null)
                sync_account_selection (this.selected_account);
        } else {
            this.selecting_account = true;
            for (var child = this.account_rail_list.get_first_child (); child != null; child = child.get_next_sibling ()) {
                var button = rail_button_from_child (child);
                if (button != null)
                    button.active = false;
            }
            this.selecting_account = false;
            if (mode == "contacts")
                this.contacts_view?.ensure_open ();
            else if (mode == "calendar")
                this.calendar_view?.ensure_open ();
        }
        reserve_window_controls ();
    }

    /* The three window buttons sit on the window itself. Header bars stay
     * inside panes that KDE can clip; these do not. */
    private void install_window_controls () {
        var shell = this.toast_overlay.child;
        if (shell == null)
            return;
        this.toast_overlay.child = null;
        var layer = new Gtk.Overlay () {
            hexpand = true,
            vexpand = true,
        };
        layer.child = shell;
        this.end_window_controls = new Gtk.WindowControls (Gtk.PackType.END) {
            halign = Gtk.Align.END,
            valign = Gtk.Align.START,
            margin_top = 9,
            margin_end = 8,
        };
        this.end_window_controls.add_css_class ("letter-window-controls");
        this.start_window_controls = new Gtk.WindowControls (Gtk.PackType.START) {
            halign = Gtk.Align.START,
            valign = Gtk.Align.START,
            margin_top = 9,
        };
        this.start_window_controls.add_css_class ("letter-window-controls");
        layer.add_overlay (this.end_window_controls);
        layer.add_overlay (this.start_window_controls);
        this.toast_overlay.child = layer;
        this.controls_pad = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) {
            width_request = 108,
        };
        this.end_window_controls.notify["width"].connect (() => reserve_window_controls ());
        this.start_window_controls.notify["width"].connect (() => reserve_window_controls ());
        map.connect (() => reserve_window_controls ());
        place_main_menu (this.shell_stack.visible_child_name ?? "mail");
        reserve_window_controls ();
    }

    /* Natural width is valid before the first allocation. The allocated
     * width is used only when it is a real button cluster: the overlay can
     * report the whole window on the first pass, and that is what shoves
     * the menu away from minimize / maximize / close until a mode switch. */
    private int end_controls_reserve () {
        if (this.end_window_controls == null)
            return 108;
        int min_w = 0;
        int nat_w = 0;
        this.end_window_controls.measure (Gtk.Orientation.HORIZONTAL, -1,
            out min_w, out nat_w, null, null);
        int px = nat_w > 8 ? nat_w : min_w;
        int allocated = this.end_window_controls.get_width ();
        if (allocated > 8 && allocated < 200 && (px < 8 || allocated <= px + 8))
            px = allocated;
        if (px < 8 || px > 180)
            px = 108;
        return px + 6;
    }

    private void reserve_window_controls () {
        if (this.end_window_controls == null)
            return;
        int end_px = end_controls_reserve ();
        if (this.controls_pad != null)
            this.controls_pad.width_request = end_px;
        int start_px = this.start_window_controls.get_width ();
        if (start_px > 8)
            start_px += 8;
        else
            start_px = 0;
        int rail = this.account_rail.visible ? this.account_rail.get_width () : 0;
        if (rail < 8)
            rail = this.account_rail.visible ? 48 : 0;
        this.start_window_controls.margin_start = rail + 8;

        this.account_header.margin_start = 0;
        this.account_header.margin_end = 0;
        this.folder_header.margin_start = 0;
        this.folder_header.margin_end = 0;
        this.list_header.margin_start = 0;
        this.list_header.margin_end = 0;
        this.reader_header.margin_start = 0;
        this.reader_header.margin_end = 0;
        this.conversation_header.margin_start = 0;
        this.conversation_header.margin_end = 0;
        /* The pad lives inside the header. A margin is clipped by the
         * toolbar and the menu ends up on the close button. */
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

        var mode = this.shell_stack != null ? this.shell_stack.visible_child_name : "mail";
        this.calendar_view?.reserve_window_controls (mode == "calendar" ? start_px : 0, end_px);
        this.contacts_view?.reserve_window_controls (mode == "contacts" ? start_px : 0, end_px);
        var left = leftmost_chrome_header ();
        if (left != null)
            left.margin_start = start_px;
    }

    /* One hamburger for mail, contacts and calendar. */
    private void place_main_menu (string mode) {
        header_detach (this.menu_button);
        if (mode == "contacts") {
            this.contacts_view?.attach_main_menu (this.menu_button);
            return;
        }
        if (mode == "calendar") {
            this.calendar_view?.attach_main_menu (this.menu_button);
            return;
        }
        header_detach (this.conversation_sync_spinner);
        header_detach (this.controls_pad);
        var header = this.reading_pane_split ? this.reader_header : this.conversation_header;
        if (this.controls_pad != null)
            header.pack_end (this.controls_pad);
        header.pack_end (this.menu_button);
        header.pack_end (this.conversation_sync_spinner);
    }

    /** Called from Application after GOA preference changes. */
    public void on_accounts_changed_public () {
        on_accounts_changed ();
    }

    private void on_accounts_changed () {
        var app = get_application () as Application;
        if (app == null)
            return;

        var store = app.accounts;
        var previous_uid = this.selected_account?.source_uid ?? this.selected_account?.uid;

        while (this.account_list.get_row_at_index (0) != null)
            this.account_list.remove (this.account_list.get_row_at_index (0));

        var accounts = new GenericArray<Account> ();
        for (uint i = 0; i < store.items.get_n_items (); i++) {
            var account = (Account) store.items.get_item (i);
            if (account.kind == AccountKind.LOCAL)
                continue;
            accounts.add (account);
        }
        Account.sort_for_display (accounts, this.settings.get_strv ("account-order"));
        for (uint i = 0; i < accounts.length; i++)
            this.account_list.append (new AccountRow (accounts[i]));

        fill_account_rail ();
        this.contacts_view?.set_accounts (accounts);
        this.calendar_view?.set_accounts (accounts);
        var letter_accounts = store_has_letter_engine (store);
        this.account_rail_separator.visible = letter_accounts;
        this.account_rail_modes.visible = letter_accounts;
        if (!letter_accounts && this.shell_stack != null) {
            var mode = this.shell_stack.visible_child_name;
            if (mode == "contacts" || mode == "calendar")
                show_shell_mode ("mail");
        }

        if (this.account_list.get_row_at_index (0) == null) {
            if (store.error_message != null)
                this.no_accounts_page.description = Markup.escape_text (store.error_message);
            if (ACCOUNT_LIST_PANE_ENABLED)
                this.sidebar_bin.child = this.no_accounts_page;
            else
                this.folder_bin.child = this.no_accounts_page;
        } else if (ACCOUNT_LIST_PANE_ENABLED) {
            this.sidebar_bin.child = this.account_scrolled;
        }

        ensure_mail_backend (store);

        /* Warm disk trees into RAM before activating the last account so the
         * sidebar can paint from cache without a Camel round-trip. */
        preload_folder_trees_from_disk ();
        restore_account_selection (previous_uid);
    }

    public void show_toast (string message) {
        /* Adw.Toast parses the title as Pango markup — subjects with "&" (etc.)
         * otherwise yield an empty pill with only the dismiss "×". */
        this.toast_overlay.add_toast (new Adw.Toast (Markup.escape_text (message)) {
            timeout = 5,
        });
    }

    /* Queued / Sending / Sent share one toast. A second HIGH toast would push
     * the first into Adw’s queue and it would reappear after timeout. */
    public void show_send_toast (string message) {
        var title = Markup.escape_text (message);
        if (this.send_lifecycle_toast != null) {
            this.send_lifecycle_toast.title = title;
            this.send_lifecycle_toast.@ref ();
            this.toast_overlay.add_toast (this.send_lifecycle_toast);
            return;
        }

        var toast = new Adw.Toast (title) {
            timeout = 5,
            priority = Adw.ToastPriority.HIGH,
        };
        this.send_lifecycle_toast = toast;
        toast.dismissed.connect (() => {
            if (this.send_lifecycle_toast == toast)
                this.send_lifecycle_toast = null;
        });
        this.toast_overlay.add_toast (toast);
    }

    private void dismiss_send_lifecycle_toast () {
        var toast = this.send_lifecycle_toast;
        this.send_lifecycle_toast = null;
        toast?.dismiss ();
    }

    public MailBackend? peek_session () {
        return this.mail_session;
    }

    /**
     * Drop the current MailBackend so the next accounts refresh opens the
     * right engine (IMAP-only vs Routing vs Camel) after a GOA preference change.
     */
    public void release_mail_backend () {
        if (this.mail_session == null)
            return;
        try {
            this.mail_session.unwatch_all_folders ();
        } catch (Error e) {
        }
        this.mail_session.folder_changed.disconnect (on_camel_folder_changed);
        this.mail_session.send_starting.disconnect (on_send_starting);
        this.mail_session.send_finished.disconnect (on_send_finished);
        this.mail_session.message_sent.disconnect (on_message_sent);
        this.mail_session.draft_saved.disconnect (on_draft_saved);
        this.mail_session.draft_removed.disconnect (on_draft_removed);
        this.mail_session.transfer_failed.disconnect (on_transfer_failed);
        this.mail_session.flush_prefetch_progress ();
        this.mail_session = null;
    }

    /** Toolbar / status icons follow Preferences → Appearance → UI icons. */
    public void apply_chrome_icons () {
        this.no_accounts_page.icon_name = Utils.icon ("mail-unread-symbolic");
        this.no_folders_page.icon_name = Utils.icon ("folder-symbolic");
        this.conversation_page.icon_name = Utils.icon ("mail-unread-symbolic");
        this.reader_page.icon_name = Utils.icon ("mail-unread-symbolic");
        this.sidebar_button.icon_name = Utils.icon ("sidebar-show-symbolic");
        this.folder_pane_button.icon_name = Utils.icon ("sidebar-show-symbolic");
        this.unread_filter_button.icon_name = Utils.icon ("mail-unread-symbolic");
        this.conversation_button.icon_name = Utils.icon ("view-list-symbolic");
        this.search_toggle_button.icon_name = Utils.icon ("system-search-symbolic");
        this.menu_button.icon_name = Utils.icon ("open-menu-symbolic");
        this.compose_icon.icon_name = Utils.icon_compose_new_on_accent ();
        this.calendar_mode_button.icon_name = Utils.icon ("x-office-calendar-symbolic");
        this.contacts_mode_button.icon_name = Utils.icon ("x-office-address-book-symbolic");
    }

    private void ensure_mail_backend (AccountStore store) {
        var has_engine = store_has_letter_engine (store);
        if (this.mail_session == null) {
            if (store.registry == null && !has_engine)
                return;
            this.mail_session = MailBackend.open_for_store (store.registry, has_engine);
            if (has_engine)
                message ("Window: RoutingMailBackend (Identity IMAP/Graph + optional Camel)");
            else
                message ("Window: using Camel MailSession (GOA/EDS)");
            this.mail_session.folder_changed.connect (on_camel_folder_changed);
            this.mail_session.headers_arrived.connect (on_headers_arrived);
            this.mail_session.send_starting.connect (on_send_starting);
            this.mail_session.send_finished.connect (on_send_finished);
            this.mail_session.message_sent.connect (on_message_sent);
            this.mail_session.draft_saved.connect (on_draft_saved);
            this.mail_session.draft_removed.connect (on_draft_removed);
            this.mail_session.transfer_failed.connect (on_transfer_failed);
            bind_reader_mailbox ();
            ensure_outbox_store ();
            restore_mutation_registry ();
            return;
        }

        /* Already open — rebind if GOA was toggled and the shape no longer matches.
         * A routing backend opened before EDS existed still needs its Camel session. */
        var want_routing = has_engine;
        var want_camel = store.registry != null && !has_engine;
        var have_routing = this.mail_session is RoutingMailBackend;
        var have_camel = this.mail_session is MailSession && !have_routing;
        if (want_routing && have_routing) {
            var routing = this.mail_session as RoutingMailBackend;
            if (routing != null && store.registry != null && routing.attach_registry (store.registry)) {
                routing.foreach_queued_move_hide ((account, from, uid) => {
                    this.hidden_uids.set (hide_key (account, from, uid), 1);
                });
            }
            return;
        }
        if (want_camel && have_camel)
            return;
        release_mail_backend ();
        ensure_mail_backend (store);
    }

    /* Reload soft moves/flags left on disk from a previous quit/crash and
     * push them immediately so the next session starts from a clean registry
     * when the network cooperates. */
    private void restore_mutation_registry () {
        if (this.mail_session == null)
            return;
        var loaded = this.mail_session.load_mutation_registry ();
        if (loaded == 0)
            return;
        this.mail_session.foreach_queued_move_hide ((account, from, uid) => {
            this.hidden_uids.set (hide_key (account, from, uid), 1);
        });
        this.mail_session.flush_pending_local_changes ();
    }

    /* Best-effort drain before process exit: push pending moves/flags, then
     * clear the on-disk registry only when RAM queues are empty. Timeout or
     * offline leaves an accurate leftover file for the next start. */
    public async void prepare_quit () {
        commit_pending_transfer_undo ();
        flush_header_list_cache_saves_now ();
        if (this.mail_session == null)
            return;
        this.mail_session.persist_mutation_registry_now ();
        var ok = yield this.mail_session.flush_pending_local_changes_with_timeout (15);
        if (!ok)
            Utils.sync_log ("quit flush incomplete — registry kept for next start");
    }

    private void bind_reader_mailbox () {
        var account = this.selected_account;
        Identity? identity = null;
        if (this.mail_session != null && account != null)
            identity = this.mail_session.get_identity (account);
        this.message_reader.set_mailbox (account, identity);
    }

    public void handle_notification (string kind, string token) {
        present ();
        var app = get_application () as Application;
        if (app != null) {
            app.notifier.withdraw (token);
            app.withdraw_notification (app.notifier.remember (token));
        }

        string account_uid;
        string folder_name;
        string uid;
        if (!parse_notification_token (token, out account_uid, out folder_name, out uid))
            return;

        var account = this.selected_account;
        if (account == null || (account.source_uid ?? account.uid) != account_uid)
            return;

        var folder = folder_by_full_name (folder_name);
        var message = folder != null ? find_cached_message (account, folder, uid) : null;
        if (folder == null || message == null)
            return;

        if (kind == "open") {
            open_notified_message (folder, uid);
            return;
        }

        this.open_conversation = conversation_for_message (message);
        this.open_message = message;
        this.open_message_uid = message.uid;
        if (kind == "archive")
            archive_open_message.begin ();
        else if (kind == "delete")
            delete_open_message.begin ();
    }

    public void rebuild_account (Account account) {
        var prefix = "%s\n".printf (account.source_uid ?? account.uid);
        var message_keys = new GenericArray<string> ();
        this.message_cache.foreach ((key, messages) => {
            if (key.has_prefix (prefix))
                message_keys.add (key);
        });
        for (uint i = 0; i < message_keys.length; i++) {
            this.message_cache.remove (message_keys[i]);
            this.message_cache_touched.remove (message_keys[i]);
            this.grouped_list_cache.remove (message_keys[i]);
        }

        var hidden_keys = new GenericArray<string> ();
        this.hidden_uids.foreach ((key, value) => {
            if (key.has_prefix (prefix))
                hidden_keys.add (key);
        });
        for (uint i = 0; i < hidden_keys.length; i++)
            this.hidden_uids.remove (hidden_keys[i]);

        this.idle_cancellable?.cancel ();
        this.idle_cancellable = new Cancellable ();

        if (this.selected_account != null && accounts_are_same (this.selected_account, account))
            load_folders.begin (account);
    }

    private void restore_account_selection (string? previous_uid) {
        if (this.account_list.get_row_at_index (0) == null)
            return;

        var wanted = previous_uid;
        if (wanted == null || wanted.length == 0)
            wanted = this.settings.get_string ("last-account-uid");

        AccountRow? match = null;
        AccountRow? preferred = null;
        AccountRow? first = null;

        for (int i = 0; this.account_list.get_row_at_index (i) != null; i++) {
            var row = this.account_list.get_row_at_index (i) as AccountRow;
            if (row == null)
                continue;

            if (first == null)
                first = row;
            if (preferred == null && row.account.kind != AccountKind.LOCAL)
                preferred = row;
            if (account_matches_uid (row.account, wanted))
                match = row;
        }

        var row = match ?? preferred ?? first;
        if (row == null)
            return;

        this.account_list.select_row (row);
        if (this.selected_account != null && accounts_are_same (this.selected_account, row.account)) {
            this.selected_account = row.account;
            sync_account_selection (row.account);
            /* Account list rebuilds can cancel an in-flight load_folders before
             * the sidebar is filled. Retry when the tree is still empty. */
            if (folders_from_tree (false).length == 0 && row.account.kind != AccountKind.LOCAL)
                load_folders.begin (row.account);
            return;
        }

        on_account_activated (row);
    }

    private static bool store_has_letter_engine (AccountStore store) {
        for (uint i = 0; i < store.items.get_n_items (); i++) {
            var account = store.items.get_item (i) as Account;
            if (account == null || !account.has_mail)
                continue;
            if (Account.is_letter_engine_backend (account.backend_name))
                return true;
        }
        return false;
    }

    private static bool accounts_are_same (Account a, Account b) {
        return account_matches_uid (a, b.uid)
            || account_matches_uid (a, b.source_uid)
            || account_matches_uid (a, b.email)
            || account_matches_uid (a, b.goa_id);
    }

    private static bool account_matches_uid (Account account, string? uid) {
        if (uid == null || uid.length == 0)
            return false;

        return account.uid == uid
            || account.source_uid == uid
            || account.email == uid
            || account.goa_id == uid;
    }

    private bool is_current_account (Account account) {
        return this.selected_account != null && accounts_are_same (this.selected_account, account);
    }

    private bool is_showing_list () {
        return this.list_bin.child == this.list_pane && this.list_body.child == this.message_scrolled;
    }

    /* Rows already painted for this folder. Leftover rows from the folder
     * the user just left do not count. */
    private bool showing_this_folder (Folder folder) {
        if (!is_showing_list () || this.message_store.n_items == 0)
            return false;
        var first = this.message_store.get_item (0) as Conversation;
        return first != null && first.list_folder == folder.full_name;
    }

    private bool is_searching {
        get {
            return this.search_text.length > 0;
        }
    }

    private GenericArray<Conversation> listed_conversations (GenericArray<Conversation> conversations) {
        if (!this.unread_only)
            return conversations;

        var listed = new GenericArray<Conversation> ();
        for (uint i = 0; i < conversations.length; i++) {
            var conversation = conversations[i];
            if (conversation.seen
                && (this.open_conversation == null || conversation.id != this.open_conversation.id))
                continue;
            listed.add (conversation);
        }
        return listed;
    }

    /* Headers for thread/search scans: RAM if present, else Letter disk index
     * (not forced back into message_cache — Archive stays disk-backed). */
    private GenericArray<Message>? headers_for_folder_scan (Account account, Folder folder) {
        var cached = this.message_cache.get (message_cache_key (account, folder));
        if (cached != null && cached.length > 0)
            return cached;
        /* Cold start paints the open folder first. A disk read here walks
         * Archive (tens of MB) on the main thread and KDE grays the window. */
        if (this.mailbox_bootstrapping)
            return null;
        return load_header_list_cache (account, folder);
    }

    private GenericArray<Message> extra_thread_messages (Account account, Folder current) {
        var extras = new GenericArray<Message> ();

        var primary = headers_for_folder_scan (account, current);
        if (primary == null || primary.length == 0)
            return extras;

        /* Match related UIDs only (same approach as search related_thread_messages).
         * Scan other folders from RAM or Letter disk headers so Archive siblings
         * still join Inbox threads when conversation-view is on. */
        var hashes = new HashTable<string, uint8> (str_hash, str_equal);
        var keys = new HashTable<string, uint8> (str_hash, str_equal);
        var skip = new HashTable<string, uint8> (str_hash, str_equal);
        for (uint i = 0; i < primary.length; i++) {
            remember_thread_keys (primary[i], hashes, keys);
            skip.set (message_flag_key (primary[i]), 1);
        }

        var folders = folders_from_tree ();
        for (int pass = 0; pass < 2; pass++) {
            for (uint i = 0; i < folders.length; i++) {
                var folder = folders[i];
                if (folder.full_name == current.full_name)
                    continue;
                if (folder.kind == FolderKind.JUNK || folder.kind == FolderKind.TRASH
                    || folder.is_virtual_view)
                    continue;
                var cached = headers_for_folder_scan (account, folder);
                if (cached == null)
                    continue;
                for (uint j = 0; j < cached.length; j++) {
                    var message = cached[j];
                    var id = message_flag_key (message);
                    if (skip.contains (id))
                        continue;
                    if (!message_shares_thread (message, hashes, keys))
                        continue;
                    skip.set (id, 1);
                    extras.add (message);
                    remember_thread_keys (message, hashes, keys);
                }
            }
        }
        return extras;
    }


    private void store_folder_messages (
        Account account,
        Folder folder,
        GenericArray<Message> messages,
        HashTable<string, uint8>? known_uids = null,
        bool persist_disk = true,
        bool accept_empty = false,
        bool accept_server_shrink = false,
        bool announce_arrivals = true
    ) {
        var key = message_cache_key (account, folder);
        var previous = this.message_cache.get (key);
        var known = known_uids;
        if (known == null) {
            known = new HashTable<string, uint8> (str_hash, str_equal);
            if (previous != null) {
                for (uint i = 0; i < previous.length; i++)
                    known.set (previous[i].uid, 1);
            }
        }
        /* Always drop locally-hidden (archived/moved pending flush) so Camel
         * summaries and disk header caches cannot resurrect them. */
        var visible = visible_messages (account, folder, messages);
        var graph_authoritative = (accept_empty || accept_server_shrink)
            && account.backend_name == "letter-graph";
        /* Graph MERGE-SAFE (Regole Globali R4):
         * - accept_empty (Empty Trash/Spam / peer emptied): wipe optimistic and
         *   do not resurrect local_only — that fixed Trash/Inbox ghosts.
         * - authoritative non-empty: keep pending/local_only/optimistic until
         *   Graph shows the same msgid (or flush retires them). Wiping them
         *   here caused the Archive flash (paint → Graph before flush → empty). */
        if (graph_authoritative && accept_empty) {
            this.optimistic_dest_headers.remove (key);
            this.grouped_list_cache.remove (key);
        } else {
            /* Keep optimistic local headers when a disk/Camel/Graph list replaces
             * RAM before the move has been flushed (I4 / F5 / sync). */
            if (previous != null)
                visible = merge_pending_local_headers (previous, visible);
            visible = ensure_optimistic_dest_headers (account, folder, visible);
        }
        if (account.backend_name == "letter-graph") {
            if (previous != null)
                preserve_local_thread_refs (previous, visible);
            visible = dedupe_graph_headers_by_msgid (visible);
            visible = drop_resolved_local_sends (visible);
        }
        /* Scale-based shrink guard. accept_empty is a finished server walk
         * that returned no UIDs (Empty Trash / emptied elsewhere) — must
         * replace the list, not merge the old index back. accept_server_shrink
         * is a finished authoritative refresh (other client / Important). */
        if (accept_empty
            && previous != null
            && previous.length > 0
            && visible.length == 0) {
            Utils.sync_log (
                "header cache accept empty “%s” (cleared %u)".printf (
                    folder.name,
                    previous.length
                )
            );
        } else if (previous != null
            && HeaderListPolicy.ram_cache_refuses_shrink (
                previous.length,
                visible.length,
                header_high_water (account, folder),
                MailSession.HEADER_LIST_LARGE,
                (uint) LARGE_HEADER_GAP,
                accept_server_shrink
            )) {
            var kept = previous.length;
            visible = merge_header_lists_keep (previous, visible);
            Utils.sync_log (
                "RAM header cache skip shrink “%s” (keep %u, reject %u)".printf (
                    folder.name,
                    kept,
                    messages.length
                )
            );
        } else if (accept_server_shrink
            && previous != null
            && visible.length < previous.length) {
            Utils.sync_log (
                "header cache accept shrink “%s” (%u ← %u)".printf (
                    folder.name,
                    visible.length,
                    previous.length
                )
            );
        }
        var before_retired = visible.length;
        if (this.mail_session != null)
            visible = this.mail_session.without_retired_moves (account, folder, visible);
        var retired_drop = visible.length < before_retired;
        /* Tip-merge / local-archive appends land at the end; keep newest-first
         * so Archive (and every large list) is not scrolled “alla rinfusa”. */
        sort_messages_by_date (visible);
        this.message_cache.set (key, visible);
        touch_message_cache_key (key);
        /* Authoritative shrink must lower the watermark or the next tip will
         * still think Letter owns the pre-delete high-water. */
        if (accept_server_shrink || accept_empty) {
            clear_header_high_water (account, folder);
            note_header_high_water (account, folder, visible.length);
        } else {
            note_header_high_water (account, folder, visible.length);
        }
        int total;
        int unread;
        message_counts (visible, out total, out unread);
        /* An empty *local* summary must not wipe server-derived tree badges
         * (common for Trash on first open before align). Keep prior counts.
         * accept_empty is a finished server walk that returned no UIDs. */
        if (accept_empty || graph_authoritative
            || visible.length > 0 || (folder.total <= 0 && folder.unread <= 0)) {
            apply_folder_counts_from_list (account, folder, total, unread, visible.length);
            refresh_folder_badge (folder);
        }
        if (is_current_folder (folder) && this.search_text.length == 0)
            display_messages (account, folder, visible);
        else
            queue_conversation_refresh ();
        maybe_harvest_sent_recipients (account, folder, visible);
        sync_bookmarks_folder ();
        sync_important_markers ();
        if (announce_arrivals && known.length > 0)
            notify_new_arrivals (account, folder, visible, known);
        /* Finished Graph until-done: remember totalItemCount so msgid dedupe
         * (local count under Graph total) does not force a full re-walk. */
        if (persist_disk && account.backend_name == "letter-graph"
            && (accept_empty || accept_server_shrink)
            && folder.server_total >= 0) {
            var close = folder.server_total == 0
                || (int) visible.length + LARGE_HEADER_GAP >= folder.server_total;
            /* A finished delta used to record totalItemCount here while the
             * list still held a few hundred headers. That froze Archive. */
            if (accept_empty || close)
                save_graph_synced_total (account, folder, folder.server_total);
        }
        if (accept_empty && visible.length == 0)
            clear_header_high_water (account, folder);
        if (persist_disk && accept_empty && visible.length == 0) {
            /* Write now. A debounced save of the previous list, or a
             * click before the 1.5s timer, would put the old index back. */
            persist_empty_header_list_now (account, folder);
        } else if (retired_drop || (persist_disk && accept_server_shrink)
            || (persist_disk && graph_authoritative)) {
            /* Retired moves, finished Important, and authoritative server
             * shrinks (other client / Empty Trash) write now so the next
             * open cannot resurrect the longer index. */
            persist_trusted_header_list_now (account, folder, visible);
        } else if (persist_disk) {
            /* Never overwrite a larger on-disk header list with a Camel/Graph
             * partial — that dropped Archive from ~6k back to ~2.7k across
             * restarts while body cache (GiB) still looked full. */
            var prev_n = previous != null ? previous.length : 0;
            var disk_n = disk_header_list_count (account, folder);
            var floor = uint.max (prev_n, disk_n);
            var water = header_high_water (account, folder);
            var catastrophic = floor >= MailSession.HEADER_LIST_LARGE
                && visible.length + LARGE_HEADER_GAP < floor
                && (water == 0 || visible.length + LARGE_HEADER_GAP < water);
            if (catastrophic) {
                Utils.sync_log_detail (
                    "disk header cache skip shrink “%s” (%u ← floor %u ram %u disk %u, watermark %u)".printf (
                        folder.name,
                        visible.length,
                        floor,
                        prev_n,
                        disk_n,
                        water
                    )
                );
            } else if (visible.length == 0
                && !accept_empty
                && (folder.total > 0 || folder.unread > 0 || folder.server_total > 0)) {
                /* Hydrate/partial must not persist “empty” over a STATUS count
                 * (Hotmail Trash wrote 0 while until-done was still walking). */
                Utils.sync_log_detail (
                    "disk header cache skip empty write “%s” (tree total %d)".printf (
                        folder.name,
                        int.max (folder.total, folder.server_total)
                    )
                );
            } else if (account.backend_name == "letter-graph"
                && visible.length > (previous != null ? previous.length : 0)) {
                /* Graph until-done chunks: write now so a quit mid-Archive
                 * keeps the grown index (debounce used to re-save the old
                 * count and the next launch re-walked from the head). */
                persist_trusted_header_list_now (account, folder, visible);
            } else {
                queue_header_list_cache_save (account, folder, visible);
            }
        }
        enforce_message_cache_ceiling ();
    }

    /* Drop persisted optimistic / pre-move rows that Graph totalItemCount
     * already says are gone — otherwise open paints a ghost until align. */
    private GenericArray<Message> scrub_graph_disk_headers (
        Account account,
        Folder folder,
        GenericArray<Message> disk
    ) {
        var list = dedupe_graph_headers_by_msgid (disk);
        if (folder.server_total < 0)
            return list;
        if (folder.server_total == 0) {
            if (list.length == 0)
                return list;
            Utils.sync_log (
                "graph disk scrub “%s” — drop %u (server_total 0)".printf (
                    folder.name, list.length
                )
            );
            return new GenericArray<Message> ();
        }
        if ((int) list.length <= folder.server_total)
            return list;
        var kept = new GenericArray<Message> ();
        for (uint i = 0; i < list.length; i++) {
            if (list[i].local_only)
                continue;
            kept.add (list[i]);
        }
        if (kept.length == list.length)
            return list;
        Utils.sync_log (
            "graph disk scrub “%s” — drop local_only (%u → %u, server %d)".printf (
                folder.name, list.length, kept.length, folder.server_total
            )
        );
        return kept;
    }

    /* Graph move mints a new id; Letter may briefly hold both the optimistic
     * pre-move UID and the server id (same Message-ID). Keep the newest
     * non-local_only row so the heading matches the conversation list. */
    private static GenericArray<Message> dedupe_graph_headers_by_msgid (
        GenericArray<Message> messages
    ) {
        if (messages.length < 2)
            return messages;
        var best = new HashTable<string, Message> (str_hash, str_equal);
        var order = new GenericArray<string> ();
        for (uint i = 0; i < messages.length; i++) {
            var message = messages[i];
            if (message.msgid_hash == 0) {
                order.add ("uid:" + (message.uid ?? "%u".printf (i)));
                best.set (order[order.length - 1], message);
                continue;
            }
            var key = message.msgid_hash.to_string ();
            var prior = best.get (key);
            if (prior == null) {
                best.set (key, message);
                order.add (key);
                continue;
            }
            var prefer = message;
            if (prior.local_only && !message.local_only)
                prefer = message;
            else if (!prior.local_only && message.local_only)
                prefer = prior;
            else if (message.date >= prior.date)
                prefer = message;
            else
                prefer = prior;
            best.set (key, prefer);
        }
        if (order.length == messages.length)
            return messages;
        var out = new GenericArray<Message> ();
        for (uint i = 0; i < order.length; i++)
            out.add (best.get (order[i]));
        return out;
    }

    /* Keep every prior header; append UIDs present only in incoming (tips).
     * Overlay attachment/seen/flagged from the tip onto matching prior UIDs so
     * F5 can promote paperclips without replacing the whole large list. */
    private static GenericArray<Message> merge_header_lists_keep (
        GenericArray<Message> previous,
        GenericArray<Message> incoming
    ) {
        var have = new HashTable<string, Message> (str_hash, str_equal);
        var result = new GenericArray<Message> ();
        for (uint i = 0; i < previous.length; i++) {
            result.add (previous[i]);
            if (previous[i].uid != null && previous[i].uid.length > 0)
                have.set (previous[i].uid, previous[i]);
        }
        for (uint i = 0; i < incoming.length; i++) {
            var uid = incoming[i].uid;
            if (uid == null || uid.length == 0)
                continue;
            var prior = have.get (uid);
            if (prior != null) {
                if (incoming[i].has_attachment)
                    prior.has_attachment = true;
                prior.seen = incoming[i].seen;
                prior.flagged = incoming[i].flagged;
                if (incoming[i].msgid_hash != 0)
                    prior.msgid_hash = incoming[i].msgid_hash;
                if (incoming[i].conversation_key != null
                    && incoming[i].conversation_key.length > 0)
                    prior.conversation_key = incoming[i].conversation_key;
                if (incoming[i].to != null && incoming[i].to.length > 0)
                    prior.to = incoming[i].to;
                if (incoming[i].outgoing) {
                    prior.outgoing = true;
                    if (prior.to != null && prior.to.length > 0)
                        prior.list_address = prior.to;
                }
                continue;
            }
            have.set (uid, incoming[i]);
            result.add (incoming[i]);
        }
        return result;
    }

    /* Re-attach optimistic move/draft headers missing from a disk/Camel list. */
    private static GenericArray<Message> merge_pending_local_headers (
        GenericArray<Message> previous,
        GenericArray<Message> incoming
    ) {
        var have = new HashTable<string, uint8> (str_hash, str_equal);
        for (uint i = 0; i < incoming.length; i++) {
            if (incoming[i].uid != null && incoming[i].uid.length > 0)
                have.set (incoming[i].uid, 1);
        }

        for (uint i = 0; i < previous.length; i++) {
            var message = previous[i];
            if (!message.local_only && !message.is_placeholder)
                continue;
            if (message.uid == null || message.uid.length == 0 || have.contains (message.uid))
                continue;
            /* Server Sent/Drafts row already landed — drop local-sent-* twin. */
            if (incoming_has_outgoing_send (incoming, previous, message))
                continue;
            have.set (message.uid, 1);
            incoming.add (message);
        }
        return incoming;
    }

    private static bool incoming_has_outgoing_send (
        GenericArray<Message> incoming,
        GenericArray<Message> locals,
        Message candidate
    ) {
        for (uint i = 0; i < incoming.length; i++) {
            if (candidate.msgid_hash != 0
                && candidate.msgid_hash == incoming[i].msgid_hash
                && !incoming[i].is_placeholder)
                return true;
            if (Conversation.server_replaces_local (candidate, incoming[i], locals, incoming))
                return true;
        }
        return false;
    }

    /* Graph sendMail (forwards) assigns a new conversationId and the header
     * tip does not carry References. The local-sent row still points at the
     * parent Message-ID; keep that link on the server row, including across
     * a later full refresh that builds new header objects. */
    private static void preserve_local_thread_refs (
        GenericArray<Message> previous,
        GenericArray<Message> incoming
    ) {
        var by_uid = new HashTable<string, Message> (str_hash, str_equal);
        for (uint i = 0; i < previous.length; i++) {
            var uid = previous[i].uid;
            if (uid != null && uid.length > 0)
                by_uid.set (uid, previous[i]);
        }
        for (uint i = 0; i < incoming.length; i++) {
            var uid = incoming[i].uid;
            if (uid == null || uid.length == 0)
                continue;
            var prior = by_uid.get (uid);
            if (prior != null)
                copy_thread_refs_if_empty (prior, incoming[i]);
        }
        for (uint i = 0; i < previous.length; i++) {
            var local = previous[i];
            if (local.uid == null || !local.uid.has_prefix ("local-sent-"))
                continue;
            if (local.msgid_refs == null || local.msgid_refs.length == 0)
                continue;
            for (uint j = 0; j < incoming.length; j++) {
                var other = incoming[j];
                if (!Conversation.server_replaces_local (local, other, previous, incoming))
                    continue;
                copy_thread_refs_if_empty (local, other);
                break;
            }
        }
    }

    private static void copy_thread_refs_if_empty (Message from, Message into) {
        if (into.msgid_refs != null && into.msgid_refs.length > 0)
            return;
        if (from.msgid_refs == null || from.msgid_refs.length == 0)
            return;
        uint64[] refs = new uint64[from.msgid_refs.length];
        for (uint i = 0; i < from.msgid_refs.length; i++)
            refs[i] = from.msgid_refs[i];
        into.msgid_refs = refs;
    }

    /* local-sent-* after the Graph Sent row arrives — keep the server UID. */
    private static GenericArray<Message> drop_resolved_local_sends (
        GenericArray<Message> messages
    ) {
        if (messages.length < 2)
            return messages;
        var drop = new HashTable<string, uint8> (str_hash, str_equal);
        for (uint i = 0; i < messages.length; i++) {
            var local = messages[i];
            if (!local.is_placeholder)
                continue;
            for (uint j = 0; j < messages.length; j++) {
                if (i == j)
                    continue;
                var other = messages[j];
                if (other.is_placeholder)
                    continue;
                if (!Conversation.server_replaces_local (local, other, messages))
                    continue;
                if (local.uid != null)
                    drop.set (local.uid, 1);
                break;
            }
        }
        if (drop.size () == 0)
            return messages;
        var kept = new GenericArray<Message> ();
        for (uint i = 0; i < messages.length; i++) {
            var uid = messages[i].uid;
            if (uid != null && drop.contains (uid))
                continue;
            kept.add (messages[i]);
        }
        return kept;
    }

    private bool folder_skips_body_prefetch (Folder folder) {
        /* Preferences body window applies to every real folder (Inbox, Archive,
         * Sent, Trash, Junk, custom). Only skip virtual UI nodes. */
        return folder.is_virtual_view || folder.is_gmail_namespace;
    }

    /* Objective scale: known headers (RAM, disk index, high-water, tree hint).
     * Used for list UX and shrink protection — not folder kind/name. */
    private uint folder_known_header_scale (Account account, Folder folder) {
        uint n = 0;
        var cached = this.message_cache.get (message_cache_key (account, folder));
        if (cached != null)
            n = cached.length;
        n = uint.max (n, disk_header_list_count (account, folder));
        n = uint.max (n, header_high_water (account, folder));
        if (folder.total > 0)
            n = uint.max (n, (uint) folder.total);
        return n;
    }

    private bool folder_is_large (Account account, Folder folder) {
        return folder_known_header_scale (account, folder) >= MailSession.HEADER_LIST_LARGE;
    }

    /* Special-use roles in the tree (sync rank, watch_new_mail under Archive…).
     * Distinct from folder_is_large (header count). */
    private static bool folder_is_bulk_storage (Folder folder) {
        return MailSession.folder_is_heavy (folder)
            || folder.kind == FolderKind.SENT;
    }

    private void note_header_high_water (Account account, Folder folder, uint count) {
        if (count == 0)
            return;
        /* Always consult disk first — otherwise the first in-memory note can
         * overwrite a higher persisted watermark with a partial list. */
        var prev = header_high_water (account, folder);
        if (count > prev) {
            this.header_count_high_water.set (message_cache_key (account, folder), count);
            save_header_high_water (account, folder, count);
        }
    }

    private uint header_high_water (Account account, Folder folder) {
        var key = message_cache_key (account, folder);
        if (this.header_count_high_water.contains (key))
            return this.header_count_high_water.get (key);
        var disk = load_header_high_water (account, folder);
        if (disk > 0)
            this.header_count_high_water.set (key, disk);
        return disk;
    }

    private static string header_high_water_file (Account account, Folder folder) {
        return MailSession.header_list_cache_file (
            account.source_uid ?? account.uid,
            folder.full_name
        ) + ".highwater";
    }

    private static uint load_header_high_water (Account account, Folder folder) {
        var path = header_high_water_file (account, folder);
        if (!FileUtils.test (path, FileTest.IS_REGULAR))
            return 0;
        string contents;
        try {
            FileUtils.get_contents (path, out contents);
        } catch (Error e) {
            return 0;
        }
        return (uint) int.parse (contents.strip ());
    }

    private static void save_header_high_water (Account account, Folder folder, uint count) {
        var path = header_high_water_file (account, folder);
        var dir = Path.get_dirname (path);
        try {
            File.new_for_path (dir).make_directory_with_parents ();
        } catch (Error e) {
            if (!(e is IOError.EXISTS)) {
                debug ("Could not write header high-water: %s", e.message);
                return;
            }
        }
        try {
            FileUtils.set_contents (path, "%u\n".printf (count));
        } catch (Error e) {
            debug ("Could not write header high-water: %s", e.message);
        }
    }

    private void clear_header_high_water (Account account, Folder folder) {
        this.header_count_high_water.set (message_cache_key (account, folder), 0);
        save_header_high_water (account, folder, 0);
    }

    /* Empty Trash / a finished server walk at zero. Cancels a pending save of
     * the previous list so that snapshot cannot land after this write. */
    private void persist_empty_header_list_now (Account account, Folder folder) {
        var key = message_cache_key (account, folder);
        var existing = this.header_cache_save_sources.get (key);
        if (existing != 0) {
            Source.remove (existing);
            this.header_cache_save_sources.remove (key);
        }
        clear_header_high_water (account, folder);
        save_header_list_cache (
            account.source_uid ?? account.uid,
            folder.full_name,
            folder.name,
            new GenericArray<Message> ()
        );
    }

    /* Finished Gmail Important refresh. Cancels a pending save of the longer
     * list and lowers the high-water to the list just accepted. */
    private void persist_trusted_header_list_now (
        Account account,
        Folder folder,
        GenericArray<Message> messages
    ) {
        var key = message_cache_key (account, folder);
        var existing = this.header_cache_save_sources.get (key);
        if (existing != 0) {
            Source.remove (existing);
            this.header_cache_save_sources.remove (key);
        }
        save_header_list_cache (
            account.source_uid ?? account.uid,
            folder.full_name,
            folder.name,
            messages,
            true
        );
        this.header_count_high_water.set (key, messages.length);
        save_header_high_water (account, folder, messages.length);
    }


    private static bool folder_is_incoming_watch (Folder folder) {
        if (folder.is_virtual_view || folder.is_gmail_namespace)
            return false;
        if (folder_is_bulk_storage (folder))
            return false;
        return folder.watch_new_mail || folder.kind == FolderKind.INBOX;
    }

    private async void hydrate_folder_headers (Account account, Folder folder, Cancellable cancellable) {
        if (this.mail_session == null || folder.is_virtual_view)
            return;

        var key = message_cache_key (account, folder);
        var existing = this.message_cache.get (key);
        if (existing != null && existing.length > 0) {
            if (!yield headers_lag_camel_summary (account, folder, existing.length, cancellable))
                return;
            Utils.sync_log (
                "RAM header cache stale “%s” (%u) — rebuilding from Camel".printf (
                    folder.name,
                    existing.length
                )
            );
        } else {
            /* Prefer Letter's on-disk header list (instant) over walking Camel's
             * full summary — unless that list lags far behind Camel's local UIDs. */
            var from_disk = load_header_list_cache (account, folder);
            if (from_disk != null && from_disk.length > 0) {
                note_header_high_water (account, folder, from_disk.length);
                var live = this.message_cache.get (key);
                if (live != null && live.length > 0) {
                    if (this.mail_session.header_sync_busy) {
                        /* Keep disk/RAM list; Camel lag check waits for the lock. */
                        return;
                    }
                    if (!yield headers_lag_camel_summary (account, folder, live.length, cancellable))
                        return;
                } else {
                    store_folder_messages (account, folder, from_disk, null, false);
                    Utils.sync_log_detail ("disk header cache hit “%s” → %u headers".printf (
                        folder.name,
                        from_disk.length
                    ));
                    if (this.mail_session.header_sync_busy) {
                        /* Usable list is on screen; defer Camel rebuild. */
                        return;
                    }
                    if (!yield headers_lag_camel_summary (account, folder, from_disk.length, cancellable))
                        return;
                    Utils.sync_log_detail (
                        "disk header cache stale “%s” (%u) — rebuilding from Camel".printf (
                            folder.name,
                            from_disk.length
                        )
                    );
                }
            }
        }

        var t0 = Utils.sync_tick ();
        try {
            var prior = this.message_cache.get (key);
            var cached = yield this.mail_session.list_messages (
                account,
                folder,
                false,
                cancellable,
                is_current_folder (folder),
                prior
            );
            if (cancellable.is_cancelled () || !is_current_account (account))
                return;
            /* Incomplete Graph waves shrink Camel's local summary. Never replace
             * a larger Letter list with that partial walk — that emptied Archive
             * after a good disk/RAM align. */
            prior = this.message_cache.get (key);
            if (prior != null
                && prior.length >= MailSession.HEADER_LIST_LARGE
                && cached.length + LARGE_HEADER_GAP < prior.length) {
                Utils.sync_log_detail (
                    "disk hydrate “%s” skip Camel shrink (%u ← %u)".printf (
                        folder.name,
                        cached.length,
                        prior.length
                    )
                );
                return;
            }
            store_folder_messages (account, folder, cached);
            Utils.sync_log_detail ("disk hydrate “%s” %s → %u headers".printf (
                folder.name,
                Utils.sync_ms (t0),
                cached.length
            ));
        } catch (Error e) {
            if (e is IOError.CANCELLED)
                return;
            Utils.sync_log ("disk hydrate “%s” FAILED %s: %s".printf (
                folder.name,
                Utils.sync_ms (t0),
                e.message
            ));
            debug ("Mailbox headers %s: %s", folder.name, e.message);
        }
    }

    /* True when Letter's header list is far behind Camel's local UID summary. */
    private async bool headers_lag_camel_summary (
        Account account,
        Folder folder,
        uint header_count,
        Cancellable? cancellable
    ) {
        if (this.mail_session == null)
            return false;
        try {
            var camel_total = yield this.mail_session.local_uid_count (account, folder, cancellable);
            if (cancellable != null && cancellable.is_cancelled ())
                return false;
            /* Drafts / Sent grow by one on compose save — the bulk incompleteness
             * heuristic would miss a single new UID and leave the list stale. */
            var lag = false;
            if (folder.kind == FolderKind.DRAFTS || folder.kind == FolderKind.SENT)
                lag = camel_total > (int) header_count;
            else
                lag = folder_summary_looks_incomplete (camel_total, header_count);
            if (!lag)
                return false;
            folder.total = int.max (folder.total, camel_total);
            refresh_folder_badge (folder);
            return true;
        } catch (Error e) {
            if (!(e is IOError.CANCELLED))
                debug ("Camel uid count %s: %s", folder.name, e.message);
            return false;
        }
    }

    private async void align_folder_with_server (
        Account account,
        Folder folder,
        Cancellable cancellable,
        bool high = false,
        uint refresh_timeout_seconds = 0
    ) {
        if (this.mail_session == null)
            return;

        var key = message_cache_key (account, folder);
        var cached = this.message_cache.get (key);
        var known = snapshot_uids (cached);
        var current = is_current_folder (folder);
        var t0 = Utils.sync_tick ();
        this.camel_align_until_done =
            refresh_timeout_seconds == MailSession.REFRESH_INFO_FORCE_UNTIL_DONE;
        var budget = refresh_timeout_seconds == MailSession.REFRESH_INFO_SKIP
            ? "skip"
            : (refresh_timeout_seconds == 0 ? "default" : "%us".printf (refresh_timeout_seconds));
        Utils.sync_log_detail ("align “%s” begin (watch=%s high=%s budget=%s had=%u)".printf (
            folder.name,
            current ? "current" : "bg",
            high ? "yes" : "no",
            budget,
            cached != null ? cached.length : 0
        ));
        try {
            var messages = yield this.mail_session.list_messages (
                account,
                folder,
                true,
                cancellable,
                current,
                cached,
                high,
                refresh_timeout_seconds
            );
            if (cancellable.is_cancelled () || !is_current_account (account))
                return;
            /* Same array reference ⇒ UID set unchanged; flags may still have
             * been refreshed in-place by merge. Keep badges/UI cache-first. */
            if (messages == cached) {
                touch_message_cache_key (key);
                int total;
                int unread;
                message_counts (cached, out total, out unread);
                apply_folder_counts_from_list (account, folder, total, unread, cached.length);
                refresh_folder_badge (folder);
                if (current && this.search_text.length == 0)
                    queue_conversation_refresh ();
                Utils.sync_log_detail ("align “%s” unchanged %s (flags/badges refreshed)".printf (
                    folder.name,
                    Utils.sync_ms (t0)
                ));
                return;
            }
            /* Finished + backend authoritative = source of truth (other clients win).
             * Camel: summary caught up. letter-imap: finished folder-sync walk.
             * letter-graph: any finished walk (!incomplete) is Graph truth —
             * totalItemCount and the message list agree; do not require the
             * Camel “summary caught up” bit (always false on Graph). */
            var accept_authoritative =
                refresh_timeout_seconds != MailSession.REFRESH_INFO_SKIP
                && !this.mail_session.last_list_refresh_incomplete
                && !this.mail_session.last_list_refresh_failed
                && (account.backend_name == "letter-graph"
                    || this.mail_session.last_list_refresh_authoritative);
            /* Graph: empty list while totalItemCount > 0 is a glitch / race —
             * never treat as authoritative empty (keeps badge, blanks the list). */
            if (accept_authoritative
                && messages.length == 0
                && account.backend_name == "letter-graph"
                && folder.server_total > 0) {
                Utils.sync_log_detail (
                    "align “%s” empty vs Graph total %d — not authoritative".printf (
                        folder.name,
                        folder.server_total
                    )
                );
                accept_authoritative = false;
            }
            var accept_empty = accept_authoritative && messages.length == 0;
            var accept_important = messages.length > 0
                && HeaderListPolicy.trust_gmail_important_refresh (
                    account.kind,
                    folder.kind,
                    this.mail_session.last_list_refresh_authoritative
                );
            store_folder_messages (
                account,
                folder,
                messages,
                known,
                true,
                accept_empty,
                accept_authoritative || accept_important
            );
            var stored = this.message_cache.get (key);
            if (account.backend_name == "letter-graph"
                && stored != null
                && !this.mail_session.last_list_refresh_incomplete
                && !this.mail_session.last_list_refresh_failed)
                note_graph_catalog_floor (
                    account,
                    folder,
                    messages.length,
                    stored.length
                );
            Utils.sync_log_detail ("align “%s” ok %s → %u headers (stored %u)".printf (
                folder.name,
                Utils.sync_ms (t0),
                messages.length,
                stored != null ? stored.length : 0
            ));
            this.mail_session.release_transient_memory ();
            this.last_align_error = null;
        } catch (Error e) {
            if (Utils.is_cancelled_error (e))
                return;
            this.last_align_error = e.message;
            Utils.sync_log ("align “%s” FAILED %s: %s".printf (folder.name, Utils.sync_ms (t0), e.message));
            debug ("Mailbox sync %s: %s", folder.name, e.message);
        }
    }

    /* Align failed (or finished with no list): never leave the full-page
     * “Aligning local cache” spinner up after folder sync says finished. */
    private void present_folder_sync_failure (Account account, Folder folder, string? error_message) {
        if (!is_current_account (account) || !is_current_folder (folder))
            return;
        var cached = this.message_cache.get (message_cache_key (account, folder));
        if (cached != null && cached.length > 0) {
            display_messages (account, folder, cached);
            if (error_message != null && error_message.length > 0)
                show_toast (_("Could not refresh “%s”: %s").printf (folder.name, error_message));
            return;
        }
        var detail = (error_message != null && error_message.length > 0)
            ? error_message
            : _("Sync finished without a message list.");
        show_conversation_placeholder (
            _("Could not load “%s”").printf (folder.name),
            detail
        );
        show_toast (_("Could not refresh “%s”: %s").printf (folder.name, detail));
    }


    private bool begin_camel_align_slice (Folder folder, bool user_force) {
        /* A second slice waits. Send and the sync timer cancel a long
         * until-done themselves; Graph until-done persists each chunk. */
        if (this.camel_align_busy) {
            Utils.sync_log_detail (
                "camel align refuse begin “%s” — already busy on “%s” (no mid-slice cancel)".printf (
                    folder.name,
                    this.camel_align_name ?? "?"
                )
            );
            return false;
        }

        this.camel_align_busy = true;
        this.camel_align_name = folder.name;
        this.camel_align_full_name = folder.full_name;
        this.camel_align_user_force = user_force;
        this.camel_align_had_headers = 0;
        var account = this.selected_account;
        if (account != null) {
            var cached = this.message_cache.get (message_cache_key (account, folder));
            if (cached != null)
                this.camel_align_had_headers = cached.length;
        }
        this.camel_align_cancellable = new Cancellable ();
        var why = user_force ? "Update Folder" : this.sync_log_name;
        Utils.sync_log_detail (
            "camel align begin “%s” (%s, exclusive, had=%u)".printf (
                folder.name,
                why,
                this.camel_align_had_headers
            )
        );
        return true;
    }

    private void end_camel_align_slice () {
        if (!this.camel_align_busy)
            return;
        var why = this.camel_align_user_force ? "Update Folder" : this.sync_log_name;
        Utils.sync_log_detail (
            "camel align end “%s” (%s)".printf (
                this.camel_align_name ?? "?",
                why
            )
        );
        this.camel_align_busy = false;
        this.camel_align_name = null;
        this.camel_align_full_name = null;
        this.camel_align_cancellable = null;
        this.camel_align_user_force = false;
        this.camel_align_until_done = false;
    }

    /* Run a parked timer/F5 mail-check once Graph is free (settle or yield). */
    private void flush_parked_mail_check () {
        if (!this.mail_check_parked && !this.mail_check_wanted)
            return;
        if (this.camel_align_busy)
            return;
        var force = this.mail_check_parked_force_tree || this.mail_check_wanted;
        this.mail_check_parked = false;
        this.mail_check_parked_force_tree = false;
        this.mail_check_wanted = false;
        if (this.tearing_down)
            return;
        Utils.sync_log_detail (
            "mail check flush after camel align (%s)".printf (
                force ? "F5/manual" : "timer"
            )
        );
        schedule_mail_check.begin (force);
    }


    private void ensure_outbox_store () {
        var app = get_application () as Application;
        if (app == null || this.mail_session == null)
            return;
        if (app.outbox != null) {
            sync_outbox_folder ();
            return;
        }

        var store = new OutboxStore (this.mail_session);
        app.outbox = store;
        store.changed.connect (on_outbox_changed);
        store.item_sent.connect (on_outbox_item_sent);
        store.item_needs_attention.connect (on_outbox_needs_attention);
        store.start ();
        sync_outbox_folder ();
    }

    private void on_outbox_changed () {
        sync_outbox_folder ();
    }

    private void on_outbox_item_sent (PendingMail item) {
        dismiss_outbox_attention_toast (item.id);
        show_send_toast (_("Sent “%s”").printf (item.display_subject));
        sync_outbox_folder ();
    }

    private void on_outbox_needs_attention (PendingMail item, string message) {
        dismiss_send_lifecycle_toast ();
        dismiss_outbox_attention_toast (item.id);
        var toast = new Adw.Toast (
            Markup.escape_text (
                _("Could not send “%s”: %s").printf (item.display_subject, message)
            )
        ) {
            timeout = 0,
            priority = Adw.ToastPriority.HIGH,
            button_label = _("Outbox"),
        };
        toast.button_clicked.connect (() => {
            select_outbox_folder ();
        });
        toast.dismissed.connect (() => {
            if (this.outbox_attention_toasts.get (item.id) == toast)
                this.outbox_attention_toasts.remove (item.id);
        });
        this.outbox_attention_toasts.set (item.id, toast);
        this.toast_overlay.add_toast (toast);
        sync_outbox_folder ();
    }

    private void dismiss_outbox_attention_toast (string id) {
        Adw.Toast? toast = this.outbox_attention_toasts.take (id);
        toast?.dismiss ();
    }

    private void open_pending_compose (PendingMail item, bool from_outbox) {
        var app = get_application () as Application;
        if (app?.outbox == null || this.mail_session == null)
            return;

        Account? account = null;
        for (uint i = 0; i < app.accounts.items.get_n_items (); i++) {
            var a = app.accounts.items.get_item (i) as Account;
            if (a == null)
                continue;
            var uid = a.source_uid ?? a.uid;
            if (uid == item.account_uid) {
                account = a;
                break;
            }
        }
        if (account == null)
            account = this.selected_account;

        var attachments = app.outbox.load_outbox_attachments (item);
        var content = new MessageContent () {
            uid = item.id,
            subject = item.subject,
            to = item.to,
            cc = item.cc,
            bcc = item.bcc,
            html = item.html,
            plain_text = item.plain,
            message_id = item.reply_message_id,
            in_reply_to = item.reply_in_reply_to,
            attachments = attachments,
            high_priority = item.high_priority,
        };
        var compose = new ComposeWindow (
            app,
            this.mail_session,
            app.accounts,
            account,
            item.to,
            item.cc,
            item.subject,
            content,
            item.is_forward,
            item.bcc,
            true
        );
        compose.adopt_compose_id (item.id);
        if (from_outbox)
            app.outbox.delete_outbox_item (item.id);
        var thread = app.outbox.thread_content_for (item);
        if (thread != null)
            compose.set_thread_parent (thread);
        if (attachments.length > 0)
            compose.attach_pending_files (attachments);
        compose.present ();
    }

    private void on_send_starting () {
        this.send_in_progress = true;
        /* A long header walk has already saved each finished Graph page.
         * Cut it so the message can leave; the walk continues from that page.
         * A short tip is left running — send waits a moment for it. */
        if (this.camel_align_busy && this.camel_align_until_done
            && !this.camel_align_user_force
            && this.camel_align_cancellable != null
            && !this.camel_align_cancellable.is_cancelled ()) {
            this.sync_yielded_for_send = true;
            Utils.sync_log (
                "send interrupts header sync “%s” — page checkpoint kept".printf (
                    this.camel_align_name ?? "?"
                )
            );
            this.camel_align_cancellable.cancel ();
        } else if (this.camel_align_busy) {
            Utils.sync_log_detail (
                "send waiting — camel align “%s”".printf (
                    this.camel_align_name ?? "?"
                )
            );
        }
        this.send_status_token = show_sync_status (_("Sending…"));
    }

    private void on_send_finished () {
        var resume = this.sync_yielded_for_send;
        this.sync_yielded_for_send = false;
        this.send_in_progress = false;
        hide_sync_status (this.send_status_token);
        this.send_status_token = 0;
        if (this.tearing_down)
            return;
        if (resume) {
            if (this.mail_check_parked || this.mail_check_wanted)
                flush_parked_mail_check ();
            else
                schedule_mail_check.begin (false);
            return;
        }
        if (this.mail_check_parked || this.mail_check_wanted)
            flush_parked_mail_check ();
    }


    /* Preference window, not the 1500 tip. Newest-first: the index of the
     * first message older than body-cache-days, or the whole list when the
     * preference is “download all”. */
    private int body_prefetch_max_index (Account account, Folder folder) {
        var listed = this.message_cache.get (message_cache_key (account, folder));
        if (listed == null || listed.length == 0)
            return (int) MailSession.BODY_PREFETCH_TIP;
        return preference_body_horizon (listed, body_cache_days ());
    }

    private static int preference_body_horizon (GenericArray<Message> listed, int days) {
        if (days <= 0)
            return (int) listed.length;
        var cutoff = new DateTime.now_local ().add_days (-days).to_unix ();
        for (int i = 0; i < (int) listed.length; i++) {
            var date = listed[i].date;
            if (date > 0 && date < cutoff)
                return i;
        }
        return (int) listed.length;
    }


    private GenericArray<Folder> reuse_sidebar_folders (
        GenericArray<Folder> incoming,
        GenericArray<string> added
    ) {
        var current = folders_from_tree (false);
        var by_name = new HashTable<string, Folder> (str_hash, str_equal);
        for (uint i = 0; i < current.length; i++)
            by_name.set (current[i].full_name, current[i]);

        var resolved = new GenericArray<Folder> ();
        for (uint i = 0; i < incoming.length; i++) {
            var next = incoming[i];
            var existing = by_name.get (next.full_name);
            if (existing != null) {
                existing.name = next.name;
                existing.indent = next.indent;
                existing.flags = next.flags;
                existing.has_children = next.has_children;
                existing.watch_new_mail = next.watch_new_mail;
                var trust_graph = this.selected_account != null
                    && this.selected_account.backend_name == "letter-graph";
                if (next.server_total >= 0)
                    existing.server_total = next.server_total;
                if (next.server_unread >= 0)
                    existing.server_unread = next.server_unread;
                if (trust_graph) {
                    /* Graph totals may shrink after Outlook moves — never ratchet. */
                    if (next.total >= 0)
                        existing.total = next.total;
                    if (next.unread >= 0)
                        existing.unread = next.unread;
                } else {
                    if (next.total >= 0)
                        existing.total = int.max (next.total, existing.server_total);
                    if (next.unread >= 0)
                        existing.unread = next.server_unread >= 0
                            ? int.max (next.unread, next.server_unread)
                            : next.unread;
                }
                resolved.add (existing);
            } else {
                added.add (next.full_name);
                resolved.add (next);
            }
        }
        return resolved;
    }


    private int body_cache_days () {
        var days = this.settings.get_int ("body-cache-days");
        if (days > 0)
            days = days.clamp (60, 365);
        return days;
    }


    private void queue_conversation_refresh () {
        if (!this.conversation_view || this.search_text.length > 0 || this.selected_folder == null)
            return;

        var folder = this.selected_folder;
        if (showing_this_folder (folder) && open_folder_list_is_large ()) {
            if (this.conversation_grouping
                && this.conversation_grouping_folder == folder.full_name) {
                this.conversation_grouping_dirty = true;
                return;
            }
            schedule_quiet_regroup ();
            return;
        }

        if (this.conversation_index_source != 0)
            Source.remove (this.conversation_index_source);

        this.conversation_index_source = Timeout.add (200, () => {
            this.conversation_index_source = 0;
            redisplay_current_list ();
            return Source.REMOVE;
        });
    }

    private bool open_folder_list_is_large () {
        var account = this.selected_account;
        var folder = this.selected_folder;
        if (account == null || folder == null)
            return false;
        var cache = this.message_cache.get (message_cache_key (account, folder));
        return cache != null && cache.length >= MailSession.HEADER_LIST_LARGE;
    }

    /* One regroup of a list that is already showing. Further header slices
     * wait for this one; the next runs at most a few seconds later and reads
     * the latest cache. */
    private void schedule_quiet_regroup () {
        if (this.conversation_index_source != 0)
            return;

        var now = get_monotonic_time ();
        var wait_us = this.conversation_regroup_not_before - now;
        if (wait_us < 200 * 1000)
            wait_us = 200 * 1000;
        var ms = (uint) (wait_us / 1000);
        if (ms < 200)
            ms = 200;
        if (ms > 4000)
            ms = 4000;

        this.conversation_index_source = Timeout.add (ms, () => {
            this.conversation_index_source = 0;
            this.conversation_apply_quiet = true;
            redisplay_current_list ();
            this.conversation_apply_quiet = false;
            return Source.REMOVE;
        });
    }

    private bool message_matches_search (Message message) {
        if (this.search_query.is_empty)
            return this.search_text.length == 0;

        ensure_search_blob (message);
        return SearchQuery.matches_message (message, this.search_query);
    }

    private static void ensure_search_blob (Message message) {
        if (message.search_blob != null && message.search_blob.length > 0)
            return;

        var blob = new StringBuilder ();
        Utils.append_search_part (blob, message.subject);
        Utils.append_search_part (blob, message.from);
        Utils.append_search_part (blob, message.to);
        Utils.append_search_part (blob, message.cc);
        Utils.append_search_part (blob, message.list_address);
        Utils.append_search_part (blob, message.preview);
        message.search_blob = blob.str;
    }

    private void on_search () {
        this.search_toggle_button.active = true;
        this.message_search.grab_focus ();
    }

    private void on_search_toggled () {
        var active = this.search_toggle_button.active;
        this.message_search_bar.search_mode_enabled = active;
        this.search_toggle_button.tooltip_text = active ? _("Close Search") : _("Search");
        if (active)
            this.message_search.grab_focus ();
        else
            reset_message_search ();
    }

    private bool on_escape_key_pressed (uint keyval, uint keycode, Gdk.ModifierType state) {
        if (keyval != Gdk.Key.Escape)
            return false;
        if ((state & Gtk.accelerator_get_default_mod_mask ()) != 0)
            return false;
        if (this.folder_pane_split.collapsed && this.folder_pane_split.show_sidebar) {
            this.folder_pane_split.show_sidebar = false;
            return true;
        }
        if (!this.search_toggle_button.active)
            return false;
        on_search_stopped ();
        return true;
    }

    /* Typing updates suggestions. Search runs on Enter, when a chip is added
     * (space / suggestion), or when a chip is removed. */
    private void on_search_query_edited () {
        if (this.clearing_search)
            return;

        if (this.search_source != 0) {
            Source.remove (this.search_source);
            this.search_source = 0;
        }

        var query = this.message_search.query ();
        if (query.is_empty && this.search_text.length > 0)
            apply_search_query (query);
    }

    private void on_search_activated () {
        if (this.clearing_search)
            return;
        if (this.search_source != 0) {
            Source.remove (this.search_source);
            this.search_source = 0;
        }
        apply_search_query (this.message_search.query ());
    }

    private void reset_message_search () {
        if (this.search_source != 0) {
            Source.remove (this.search_source);
            this.search_source = 0;
        }
        this.message_search.clear ();
        apply_search_query (new SearchQuery ());
    }

    private void on_search_stopped () {
        if (this.search_toggle_button.active)
            this.search_toggle_button.active = false;
        else
            reset_message_search ();
    }

    private bool in_search_mode () {
        return this.search_text.length > 0;
    }

    private void apply_search_query (SearchQuery query) {
        var key = query.key;
        if (this.search_text == key)
            return;

        this.search_query = query;
        this.search_text = key;
        this.search_tokens = query.highlight_tokens ();
        this.search_generation++;
        this.search_deeper_consumed = false;
        if (query.is_empty) {
            this.search_results = null;
            this.search_tokens = new GenericArray<string> ();
            set_search_deeper_bar (false);
            highlight_selected_folder ();
            redisplay_current_list ();
            return;
        }

        /* Defer search-mode UI until results are ready — unselecting the folder
         * mid-scan raced Camel and crashed on submit. */
        run_global_search.begin ();
    }

    private void enter_search_mode () {
        this.folder_list.unselect_all ();
        this.conversation_title.title = _("Search Results");
        this.conversation_title.subtitle = "";
        apply_offline_heading ();
        if (this.list_bin.child != this.list_pane)
            this.list_bin.child = this.list_pane;
    }

    private void clear_search_state () {
        if (this.search_source != 0) {
            Source.remove (this.search_source);
            this.search_source = 0;
        }
        this.search_results = null;
        this.search_threads = null;
        this.search_thread_generation++;
        this.search_query = new SearchQuery ();
        this.search_text = "";
        this.search_tokens = new GenericArray<string> ();
        this.search_generation++;
        this.search_deeper_consumed = false;
        set_search_deeper_bar (false);
        this.clearing_search = true;
        this.message_search.clear ();
        this.clearing_search = false;
    }

    private async void run_global_search () {
        var account = this.selected_account;
        var query_key = this.search_text;
        if (this.mail_session == null || account == null || query_key.length == 0)
            return;

        var generation = this.search_generation;
        var query = this.search_query;
        var results = new GenericArray<Message> ();
        var folders = folders_from_tree ();
        var seen = new HashTable<string, uint8> (str_hash, str_equal);
        var token = show_sync_status (_("Searching…"));
        set_search_busy (true, _("Searching…"));
        Utils.sync_log ("search begin “%s”".printf (query_key));

        try {
            /* Phase 1 — Letter headers (subject/from/to/preview). Paint as soon
             * as this pass ends so from:/to: never wait on bodies. */
            for (uint i = 0; i < folders.length; i++) {
                if (generation != this.search_generation || this.search_text != query_key)
                    return;

                var folder = folders[i];
                if (!searchable_folder (folder))
                    continue;

                Idle.add (run_global_search.callback);
                yield;
                if (generation != this.search_generation || this.search_text != query_key)
                    return;

                if (results.length >= SEARCH_LIMIT)
                    break;

                Utils.sync_log_detail ("search headers “%s”…".printf (folder.name));
                yield scan_folder_headers_for_search (
                    account,
                    folder,
                    results,
                    seen,
                    generation,
                    query_key
                );
                if (generation != this.search_generation || this.search_text != query_key)
                    return;
            }

            sort_messages_by_date (results);
            trim_search_results (results);
            if (generation != this.search_generation || this.search_text != query_key)
                return;

            this.search_results = results;
            enter_search_mode ();
            display_search_results (results);
            Utils.sync_log (
                "search headers done “%s” → %u hits".printf (query_key, results.length)
            );

            if (!query_has_text_search (query) || results.length >= SEARCH_LIMIT)
                return;

            hide_sync_status (token);
            token = show_sync_status (_("Searching message bodies…"));
            set_search_busy (true, _("Searching message bodies…"));

            /* Phase 2 — local body-text index (cached MIME only). Yields inside
             * BodyTextIndex.scan_async so the list stays clickable. */
            for (uint i = 0; i < folders.length; i++) {
                if (generation != this.search_generation || this.search_text != query_key)
                    return;

                var folder = folders[i];
                if (!searchable_folder (folder))
                    continue;

                Idle.add (run_global_search.callback);
                yield;
                if (generation != this.search_generation || this.search_text != query_key)
                    return;

                var remaining = SEARCH_LIMIT > results.length
                    ? SEARCH_LIMIT - results.length
                    : 0;
                if (remaining == 0)
                    break;

                try {
                    Utils.sync_log_detail ("search bodies “%s”…".printf (folder.name));
                    var hits = yield this.mail_session.search_folder_local (
                        account,
                        folder,
                        query,
                        true,
                        remaining
                    );
                    if (generation != this.search_generation || this.search_text != query_key)
                        return;
                    uint added = 0;
                    for (uint j = 0; j < hits.length; j++) {
                        var hit = resolve_search_hit_message (account, folder, hits[j]);
                        /* IMAP stubs lack From/To — filter after RAM resolve. */
                        if (!SearchQuery.matches_header_filters (hit, query))
                            continue;
                        if (add_search_hit (results, seen, hit))
                            added++;
                    }
                    if (added > 0) {
                        sort_messages_by_date (results);
                        trim_search_results (results);
                        this.search_results = results;
                        display_search_results (results);
                        Utils.sync_log_detail (
                            "search bodies “%s” +%u (total %u)".printf (
                                folder.name,
                                added,
                                results.length
                            )
                        );
                    }
                } catch (Error e) {
                    Utils.sync_log (
                        "search bodies “%s” failed: %s".printf (folder.name, e.message)
                    );
                }
            }

            Utils.sync_log ("search done “%s” → %u hits".printf (query_key, results.length));
        } finally {
            set_search_busy (false);
            hide_sync_status (token);
        }
    }

    private void set_search_busy (bool busy, string? tip = null) {
        this.search_busy = busy;
        this.conversation_sync_spinner.visible = busy;
        if (busy && tip != null && tip.length > 0)
            this.conversation_sync_spinner.tooltip_text = tip;
        else if (!busy)
            this.conversation_sync_spinner.tooltip_text = _("Updating…");
    }

    private static bool searchable_folder (Folder folder) {
        if (folder.is_virtual_view || folder.is_gmail_namespace)
            return false;
        if (folder.kind == FolderKind.JUNK || folder.kind == FolderKind.TRASH)
            return false;
        return true;
    }

    private static bool query_has_text_search (SearchQuery query) {
        for (uint i = 0; i < query.clauses.length; i++) {
            if (query.clauses[i].kind == SearchFilterKind.TEXT
                && query.clauses[i].folded.length > 0)
                return true;
        }
        return false;
    }


    private async void scan_folder_headers_for_search (
        Account account,
        Folder folder,
        GenericArray<Message> results,
        HashTable<string, uint8> seen,
        uint generation,
        string query_key
    ) {
        var ram = this.message_cache.get (message_cache_key (account, folder));
        if (ram != null && ram.length > 0) {
            for (uint j = 0; j < ram.length; j++) {
                if (generation != this.search_generation || this.search_text != query_key)
                    return;
                if (message_matches_search (ram[j]))
                    add_search_hit (results, seen, ram[j]);
                if (results.length >= SEARCH_LIMIT)
                    return;
                if (j % 80 != 79)
                    continue;
                Idle.add (scan_folder_headers_for_search.callback);
                yield;
            }
            return;
        }

        /* Large / not-in-RAM: stream Letter disk index — no full-file split. */
        var path = MailSession.header_list_cache_file (
            account.source_uid ?? account.uid,
            folder.full_name
        );
        if (!FileUtils.test (path, FileTest.IS_REGULAR))
            return;

        DataInputStream? input = null;
        try {
            input = new DataInputStream (File.new_for_path (path).read (null));
        } catch (Error e) {
            Utils.sync_log ("search disk “%s” open failed: %s".printf (folder.name, e.message));
            return;
        }

        var outgoing = folder.kind == FolderKind.SENT
            || folder.kind == FolderKind.DRAFTS
            || folder.kind == FolderKind.OUTBOX;
        uint line_n = 0;
        try {
            string? line = input.read_line (null);
            if (line == null || line != "letter-headers-v1")
                return;
            while ((line = input.read_line (null)) != null) {
                if (generation != this.search_generation || this.search_text != query_key)
                    return;
                line_n++;
                if (line.length == 0) {
                    if (line_n % 120 == 0) {
                        Idle.add (scan_folder_headers_for_search.callback);
                        yield;
                    }
                    continue;
                }
                if (!disk_header_line_maybe_matches (line, this.search_query)) {
                    if (line_n % 120 == 0) {
                        Idle.add (scan_folder_headers_for_search.callback);
                        yield;
                    }
                    continue;
                }
                var parts = line.split ("\t", 11);
                var message = message_from_header_cache_parts (folder, parts, outgoing);
                if (message != null && message_matches_search (message))
                    add_search_hit (results, seen, message);
                if (results.length >= SEARCH_LIMIT)
                    return;
                if (line_n % 120 != 0)
                    continue;
                Idle.add (scan_folder_headers_for_search.callback);
                yield;
            }
        } catch (Error e) {
            Utils.sync_log ("search disk “%s” failed: %s".printf (folder.name, e.message));
        }
    }

    private static bool disk_header_line_maybe_matches (string line, SearchQuery query) {
        if (query.is_empty)
            return true;
        var folded = line.casefold ();
        var has_text = false;
        var text_ok = false;
        for (uint i = 0; i < query.clauses.length; i++) {
            var clause = query.clauses[i];
            if (clause.folded.length == 0)
                continue;
            if (clause.kind == SearchFilterKind.FROM || clause.kind == SearchFilterKind.TO) {
                if (!folded.contains (clause.folded))
                    return false;
                continue;
            }
            if (clause.kind != SearchFilterKind.TEXT)
                continue;
            has_text = true;
            var hit = SearchQuery.folded_matches_haystack (folded, clause.folded, false);
            if (query.match_any) {
                if (hit)
                    text_ok = true;
            } else if (!hit) {
                return false;
            } else {
                text_ok = true;
            }
        }
        return !has_text || text_ok;
    }

    private Message resolve_search_hit_message (
        Account account,
        Folder folder,
        Message camel_hit
    ) {
        var ram = this.message_cache.get (message_cache_key (account, folder));
        if (ram != null) {
            for (uint i = 0; i < ram.length; i++) {
                if (ram[i].uid == camel_hit.uid)
                    return ram[i];
            }
        }
        return camel_hit;
    }

    private static bool add_search_hit (
        GenericArray<Message> results,
        HashTable<string, uint8> seen,
        Message message
    ) {
        var key = "%s\n%s".printf (message.folder_full_name ?? "", message.uid);
        if (seen.contains (key))
            return false;
        seen.set (key, 1);
        results.add (message);
        return true;
    }

    private static void sort_messages_by_date (GenericArray<Message> messages) {
        messages.sort ((a, b) => {
            if (a.date < b.date)
                return 1;
            if (a.date > b.date)
                return -1;
            return 0;
        });
    }

    private static void trim_search_results (GenericArray<Message> results) {
        while (results.length > SEARCH_LIMIT)
            results.remove_index (results.length - 1);
    }

    private void display_search_results (GenericArray<Message> messages) {
        for (uint i = 0; i < messages.length; i++)
            messages[i].show_folder = true;

        /* Flat list: one row per real hit. The reader hydrates the thread on
         * click from RAM / Letter disk headers. */
        var conversations = Conversation.as_singles (messages);

        var listed = listed_conversations (conversations);
        this.conversation_title.title = _("Search Results");
        this.conversation_title.subtitle = ngettext (
            "%d match",
            "%d matches",
            (int) listed.length
        ).printf ((int) listed.length);
        apply_offline_heading ();
        set_search_deeper_bar (listed.length > 0);

        if (listed.length == 0) {
            this.message_store.remove_all ();
            var multi_text = this.search_query.text_clause_count > 1;
            string detail;
            if (multi_text && !this.search_query.match_any) {
                detail = _(
                    "No message contains every word. Try “Match any word”, or search earlier messages already downloaded on this device."
                );
            } else {
                detail = _(
                    "No cached messages match. Search earlier messages already on this device, or download more of the mailbox in Preferences."
                );
            }
            show_search_empty_placeholder (_("No Matches"), detail, multi_text && !this.search_query.match_any);
            return;
        }

        clear_search_empty_actions ();
        show_conversation_list (listed);
    }

    private void set_search_deeper_bar (bool visible) {
        if (this.search_deeper_bar == null)
            return;
        this.search_deeper_bar.reveal_child = visible
            && this.search_text.length > 0
            && !this.search_deeper_consumed;
    }

    private void show_search_empty_placeholder (string title, string description, bool offer_match_any) {
        this.search_match_any_button.visible = offer_match_any;
        this.search_deeper_button.visible = !this.search_deeper_consumed;
        this.conversation_page.paintable = null;
        this.conversation_page.icon_name = Utils.icon ("mail-unread-symbolic");
        this.conversation_page.title = title;
        this.conversation_page.description = Markup.escape_text (description);
        this.conversation_page.child = (offer_match_any || !this.search_deeper_consumed)
            ? this.search_actions
            : null;
        show_list_placeholder ();
        show_reader_empty ();
    }

    private void clear_search_empty_actions () {
        if (this.conversation_page.child == this.search_actions)
            this.conversation_page.child = null;
    }

    private void on_search_match_any () {
        if (this.search_query.is_empty)
            return;
        this.search_query.match_any = true;
        this.search_text = this.search_query.key;
        this.search_tokens = this.search_query.highlight_tokens ();
        this.search_generation++;
        run_global_search.begin ();
    }

    private async void deepen_local_search () {
        var account = this.selected_account;
        var query_key = this.search_text;
        if (this.mail_session == null || account == null || query_key.length == 0)
            return;
        if (this.search_busy || this.search_deeper_consumed)
            return;

        this.search_deeper_consumed = true;
        set_search_deeper_bar (false);

        var generation = this.search_generation;
        var token = show_sync_status (_("Indexing more local messages…"));
        set_search_busy (true, _("Indexing more local messages…"));
        uint indexed = 0;
        try {
            var folders = folders_from_tree ();
            for (uint i = 0; i < folders.length; i++) {
                if (generation != this.search_generation || this.search_text != query_key)
                    return;
                var folder = folders[i];
                if (!searchable_folder (folder))
                    continue;
                try {
                    indexed += yield this.mail_session.index_more_cached_bodies (
                        account,
                        folder,
                        400,
                        this.idle_cancellable
                    );
                } catch (Error e) {
                    Utils.sync_log (
                        "search deepen “%s” failed: %s".printf (folder.name, e.message)
                    );
                }
                Idle.add (deepen_local_search.callback);
                yield;
            }
            Utils.sync_log ("search deepen indexed +%u bodies".printf (indexed));
        } finally {
            hide_sync_status (token);
            set_search_busy (false);
        }

        if (generation != this.search_generation || this.search_text != query_key)
            return;
        if (indexed == 0) {
            var toast = new Adw.Toast (
                _("No more downloaded bodies to index. Widen the download window in Preferences, or open older folders.")
            ) {
                timeout = 5,
            };
            this.toast_overlay.add_toast (toast);
            return;
        }

        /* Re-run the same query so the new body index feeds into results. */
        this.search_generation++;
        run_global_search.begin ();
    }

    private GenericArray<Message> related_thread_messages (GenericArray<Message> hits) {
        var extras = new GenericArray<Message> ();
        var account = this.selected_account;
        if (account == null || hits.length == 0)
            return extras;

        var hashes = new HashTable<string, uint8> (str_hash, str_equal);
        var keys = new HashTable<string, uint8> (str_hash, str_equal);
        var skip = new HashTable<string, uint8> (str_hash, str_equal);
        for (uint i = 0; i < hits.length; i++) {
            remember_thread_keys (hits[i], hashes, keys);
            skip.set (message_flag_key (hits[i]), 1);
        }

        var folders = folders_from_tree ();
        for (int pass = 0; pass < 2; pass++) {
            for (uint i = 0; i < folders.length; i++) {
                var folder = folders[i];
                if (folder.kind == FolderKind.JUNK || folder.kind == FolderKind.TRASH
                    || folder.is_virtual_view)
                    continue;
                var cached = headers_for_folder_scan (account, folder);
                if (cached == null)
                    continue;
                for (uint j = 0; j < cached.length; j++) {
                    var message = cached[j];
                    var id = message_flag_key (message);
                    if (skip.contains (id))
                        continue;
                    if (!message_shares_thread (message, hashes, keys))
                        continue;
                    skip.set (id, 1);
                    extras.add (message);
                    remember_thread_keys (message, hashes, keys);
                }
            }
        }

        return extras;
    }

    private static void remember_thread_keys (
        Message message,
        HashTable<string, uint8> hashes,
        HashTable<string, uint8> keys
    ) {
        if (message.msgid_hash != 0)
            hashes.set (message.msgid_hash.to_string (), 1);
        var refs = message.msgid_refs;
        if (refs != null) {
            for (uint i = 0; i < refs.length; i++) {
                if (refs[i] != 0)
                    hashes.set (refs[i].to_string (), 1);
            }
        }
        if (message.conversation_key != null && message.conversation_key.length > 0)
            keys.set (message.conversation_key, 1);
    }

    private static bool message_shares_thread (
        Message message,
        HashTable<string, uint8> hashes,
        HashTable<string, uint8> keys
    ) {
        if (message.conversation_key != null && message.conversation_key.length > 0
            && keys.contains (message.conversation_key))
            return true;
        if (message.msgid_hash != 0 && hashes.contains (message.msgid_hash.to_string ()))
            return true;
        var refs = message.msgid_refs;
        if (refs == null)
            return false;
        for (uint i = 0; i < refs.length; i++) {
            if (refs[i] != 0 && hashes.contains (refs[i].to_string ()))
                return true;
        }
        return false;
    }

    /* In search results the list row holds a single message; the reader shows
     * the thread that message belongs to (hydrated on click). */
    private async void hydrate_search_thread (Message hit, uint generation) {
        var extras = yield collect_thread_siblings_async (hit);
        if (generation != this.search_thread_generation
            || this.search_results == null
            || this.open_message_uid != hit.uid)
            return;

        var primary = new GenericArray<Message> ();
        primary.add (hit);
        var threads = Conversation.group (primary, extras);
        if (threads.length == 0)
            return;
        var thread = threads[0];
        if (thread.messages.length <= 1)
            return;

        thread.list_folder = null;
        for (uint i = 0; i < thread.messages.length; i++)
            thread.messages[i].show_folder = true;
        thread.refresh ();

        if (this.search_threads == null)
            this.search_threads = new HashTable<string, Conversation> (str_hash, str_equal);
        this.search_threads.set (message_flag_key (hit), thread);

        if (this.open_message == null
            || this.open_message_uid != hit.uid
            || (this.open_message.folder_full_name ?? "") != (hit.folder_full_name ?? ""))
            return;
        this.open_conversation = thread;
        fill_thread_list (thread, hit);
        update_message_actions ();
    }

    private async GenericArray<Message> collect_thread_siblings_async (Message hit) {
        var extras = new GenericArray<Message> ();
        var account = this.selected_account;
        if (account == null)
            return extras;

        var hashes = new HashTable<string, uint8> (str_hash, str_equal);
        var keys = new HashTable<string, uint8> (str_hash, str_equal);
        var skip = new HashTable<string, uint8> (str_hash, str_equal);
        remember_thread_keys (hit, hashes, keys);
        skip.set (message_flag_key (hit), 1);

        var folders = folders_from_tree ();
        for (int pass = 0; pass < 2; pass++) {
            for (uint i = 0; i < folders.length; i++) {
                var folder = folders[i];
                if (folder.kind == FolderKind.JUNK || folder.kind == FolderKind.TRASH
                    || folder.is_virtual_view)
                    continue;
                var cached = headers_for_folder_scan (account, folder);
                if (cached == null)
                    continue;
                for (uint j = 0; j < cached.length; j++) {
                    var message = cached[j];
                    var id = message_flag_key (message);
                    if (skip.contains (id))
                        continue;
                    if (!message_shares_thread (message, hashes, keys))
                        continue;
                    skip.set (id, 1);
                    extras.add (message);
                    remember_thread_keys (message, hashes, keys);
                    if (j % 200 == 199) {
                        Idle.add (collect_thread_siblings_async.callback);
                        yield;
                    }
                }
                Idle.add (collect_thread_siblings_async.callback);
                yield;
            }
        }
        return extras;
    }

    private Conversation reader_conversation_for (Conversation listed, Message message) {
        if (this.search_threads == null || this.search_results == null)
            return listed;
        var thread = this.search_threads.get (message_flag_key (message));
        if (thread == null || !thread.contains (message.uid, message.folder_full_name))
            return listed;
        return thread;
    }

    private static Message? newest_search_hit (
        Conversation conversation,
        HashTable<string, uint8> hit_keys
    ) {
        Message? best = null;
        for (uint i = 0; i < conversation.messages.length; i++) {
            var message = conversation.messages[i];
            if (!hit_keys.contains (message_flag_key (message)))
                continue;
            if (best == null || message.date > best.date)
                best = message;
        }
        return best;
    }

    private Message? pick_listed_open (Conversation conversation) {
        if (this.search_results != null && this.search_results.length > 0) {
            var hit_keys = new HashTable<string, uint8> (str_hash, str_equal);
            for (uint i = 0; i < this.search_results.length; i++)
                hit_keys.set (message_flag_key (this.search_results[i]), 1);
            var hit = newest_search_hit (conversation, hit_keys);
            if (hit != null)
                return hit;
        }

        if (viewing_bookmarks ()) {
            if (this.open_conversation == conversation && this.open_message != null
                && conversation.contains (this.open_message.uid, this.open_message.folder_full_name)) {
                if (this.open_message.flagged)
                    return this.open_message;
                return conversation.pick_flagged (this.open_message)
                    ?? conversation.pick_flagged ()
                    ?? this.open_message;
            }
            return conversation.pick_flagged () ?? conversation.pick_open ();
        }

        return conversation.pick_open ();
    }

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

    private async void load_folders (Account account) {
        this.folder_cancellable?.cancel ();
        this.folder_cancellable = new Cancellable ();
        var cancellable = this.folder_cancellable;
        var current = account;

        if (current.kind == AccountKind.LOCAL)
            return;

        if (!current.has_mail && current.source_uid == null) {
            show_folder_status (
                _("Offline"),
                _("Enable the mail service in Online Accounts settings")
            );
            set_conversation_heading (_("Offline"), null);
            return;
        }

        if (this.mail_session == null) {
            show_folder_status (
                _("Evolution Data Server Unavailable"),
                _("Letter needs the same data server used by Calendar and Contacts.")
            );
            return;
        }

        var cached = cached_folder_tree (current);
        if (cached != null && cached.length > 0) {
            this.folder_tree_needs_refresh = true;
            present_folder_tree (current, cached, true, cancellable);
            return;
        }

        this.no_folders_page.title = _("Loading Folders");
        this.no_folders_page.description = "";
        show_folder_loading ();
        show_conversation_placeholder (
            _("Select a Folder"),
            _("Messages from the selected folder will appear here.")
        );

        /* Brand-new Online Accounts entries need a moment before EDS publishes
         * the Camel mail source and folder list. Letter IMAP Identity accounts
         * have no source_uid — skip the EDS wait. */
        if (current.has_mail
            && !Account.is_letter_engine_backend (current.backend_name)
            && (current.source_uid == null || current.source_uid.length == 0)) {
            this.no_folders_page.description = Markup.escape_text (
                _("Preparing mail for “%s”…").printf (current.display_name)
            );
            show_folder_loading ();
            current = yield wait_for_mail_source (current, cancellable);
            if (cancellable.is_cancelled () || !is_current_account (current))
                return;
            if (current.source_uid == null || current.source_uid.length == 0) {
                show_folder_status (
                    _("Mail Account Not Ready"),
                    _("Evolution Data Server has not published this account yet. Try again in a moment.")
                );
                return;
            }
        }

        try {
            var local = yield this.mail_session.list_folders (current, cancellable, false);
            if (cancellable.is_cancelled () || !is_current_account (current))
                return;
            if (local.length > 0) {
                this.folder_tree_needs_refresh = true;
                present_folder_tree (current, local, true, cancellable);
                return;
            }
        } catch (Error e) {
            debug ("Local folder tree: %s", e.message);
            if (cancellable.is_cancelled () || !is_current_account (current))
                return;
        }

        this.no_folders_page.title = _("Loading Folders");
        this.no_folders_page.description = Markup.escape_text (
            _("Connecting to “%s”…").printf (current.display_name)
        );
        show_folder_loading ();
        show_conversation_placeholder (
            _("Select a Folder"),
            _("Messages from the selected folder will appear here.")
        );

        try {
            var folders = yield list_folders_with_retry (current, cancellable);
            if (cancellable.is_cancelled () || !is_current_account (current))
                return;

            if (folders.length == 0) {
                show_folder_status (
                    _("No Folders"),
                    _("The account did not publish any subscribed folders.")
                );
                return;
            }

            present_folder_tree (current, folders, true, cancellable);
        } catch (Error e) {
            if (cancellable.is_cancelled () || !is_current_account (current))
                return;

            if (!current.has_mail) {
                show_folder_status (
                    _("Offline"),
                    _("Enable the mail service in Online Accounts settings")
                );
                set_conversation_heading (_("Offline"), null);
                return;
            }

            show_folder_status (_("Could Not Load Folders"), e.message);
            this.toast_overlay.add_toast (new Adw.Toast (e.message) {
                timeout = 5,
            });
        }
    }

    private async Account wait_for_mail_source (Account account, Cancellable? cancellable) {
        for (int attempt = 0; attempt < 45; attempt++) {
            if (cancellable != null && cancellable.is_cancelled ())
                return account;

            var live = live_account (account);
            if (live != null) {
                account = live;
                if (this.selected_account != null && accounts_are_same (this.selected_account, account))
                    this.selected_account = account;
                if (account.source_uid != null && account.source_uid.length > 0)
                    return account;
            }

            Timeout.add_seconds (1, () => {
                wait_for_mail_source.callback ();
                return Source.REMOVE;
            });
            yield;
        }
        return account;
    }

    private async GenericArray<Folder> list_folders_with_retry (
        Account account,
        Cancellable? cancellable
    ) throws Error {
        Error? last_error = null;
        for (int attempt = 0; attempt < 12; attempt++) {
            if (cancellable != null && cancellable.is_cancelled ())
                throw new IOError.CANCELLED ("Cancelled");

            var live = live_account (account);
            if (live != null)
                account = live;

            try {
                var folders = yield this.mail_session.list_folders (account, cancellable, true);
                if (folders.length > 0)
                    return folders;
            } catch (Error e) {
                last_error = e;
                if (e is IOError.CANCELLED)
                    throw e;
            }

            this.no_folders_page.title = _("Loading Folders");
            this.no_folders_page.description = Markup.escape_text (
                _("Waiting for folders from “%s”…").printf (account.display_name)
            );
            show_folder_loading ();

            Timeout.add_seconds (2, () => {
                list_folders_with_retry.callback ();
                return Source.REMOVE;
            });
            yield;
        }

        if (last_error != null)
            throw last_error;
        return new GenericArray<Folder> ();
    }

    private Account? live_account (Account account) {
        var app = get_application () as Application;
        if (app == null)
            return null;
        for (uint i = 0; i < app.accounts.items.get_n_items (); i++) {
            var item = app.accounts.items.get_item (i) as Account;
            if (item != null && accounts_are_same (item, account))
                return item;
        }
        return null;
    }

    private static string folder_tree_key (Account account) {
        return account.source_uid ?? account.uid;
    }

    private GenericArray<Folder>? cached_folder_tree (Account account) {
        string[] keys = folder_tree_keys (account);
        foreach (var key in keys) {
            var ram = this.folder_tree_cache.get (key);
            if (ram != null && ram.length > 0) {
                if (folder_tree_matches_engine (account, ram, null))
                    return ram;
                this.folder_tree_cache.remove (key);
                Utils.sync_log (
                    "folder tree RAM drop “%s” — engine mismatch (%s)".printf (
                        account.email ?? account.uid,
                        account.backend_name ?? "?"
                    )
                );
            }
        }

        foreach (var key in keys) {
            string? disk_engine = null;
            var disk = load_folder_tree_from_disk_key (key, out disk_engine);
            if (disk != null && disk.length > 0) {
                if (!folder_tree_matches_engine (account, disk, disk_engine)) {
                    Utils.sync_log (
                        "folder tree disk drop “%s” — was %s, now %s".printf (
                            account.email ?? account.uid,
                            disk_engine ?? "(none)",
                            account.backend_name ?? "?"
                        )
                    );
                    MailSession.delete_folder_tree_cache (key);
                    continue;
                }
                foreach (var store_key in keys)
                    this.folder_tree_cache.set (store_key, disk);
                return disk;
            }
        }
        return null;
    }

    /* Graph full_name=AQMk… vs IMAP full_name=Inbox — never reuse across engines. */
    private static bool folder_tree_matches_engine (
        Account account,
        GenericArray<Folder> folders,
        string? stored_engine
    ) {
        var engine = account.backend_name ?? "";
        if (stored_engine != null && stored_engine.length > 0 && stored_engine != engine)
            return false;
        var graph_ids = 0;
        for (uint i = 0; i < folders.length; i++) {
            if (Account.looks_like_graph_folder_id (folders[i].full_name))
                graph_ids++;
        }
        if (engine == "letter-imap" && graph_ids > 0)
            return false;
        if (engine == "letter-graph" && folders.length > 0 && graph_ids == 0)
            return false;
        return true;
    }

    private static string[] folder_tree_keys (Account account) {
        if (account.source_uid != null && account.source_uid.length > 0
            && account.source_uid != account.uid)
            return { account.source_uid, account.uid };
        return { folder_tree_key (account) };
    }

    private void remember_folder_tree (Account account, GenericArray<Folder> folders) {
        if (folders.length == 0)
            return;

        var stored = new GenericArray<Folder> ();
        for (uint i = 0; i < folders.length; i++)
            stored.add (folders[i]);
        foreach (var key in folder_tree_keys (account)) {
            this.folder_tree_cache.set (key, stored);
            save_folder_tree_to_disk_key (key, stored, account.backend_name);
        }
    }

    private void preload_folder_trees_from_disk () {
        var app = get_application () as Application;
        if (app == null)
            return;

        for (uint i = 0; i < app.accounts.items.get_n_items (); i++) {
            var account = app.accounts.items.get_item (i) as Account;
            if (account == null || account.kind == AccountKind.LOCAL || !account.has_mail)
                continue;
            cached_folder_tree (account);
        }
    }

    private static GenericArray<Folder>? load_folder_tree_from_disk_key (
        string account_uid,
        out string? engine
    ) {
        engine = null;
        var path = MailSession.folder_tree_cache_file (account_uid);
        if (!FileUtils.test (path, FileTest.IS_REGULAR))
            return null;

        try {
            var key = new KeyFile ();
            key.load_from_file (path, KeyFileFlags.NONE);
            if (key.get_integer ("tree", "version") != 1)
                return null;

            if (key.has_key ("tree", "engine"))
                engine = key.get_string ("tree", "engine");

            var count = key.get_integer ("tree", "count");
            if (count <= 0)
                return null;

            var folders = new GenericArray<Folder> ();
            for (int i = 0; i < count; i++) {
                var group = "folder%d".printf (i);
                var folder = new Folder () {
                    name = key.get_string (group, "name"),
                    full_name = key.get_string (group, "full-name"),
                    unread = key.get_integer (group, "unread"),
                    total = key.get_integer (group, "total"),
                    indent = (uint) key.get_integer (group, "indent"),
                    flags = (uint) key.get_integer (group, "flags"),
                };
                if (key.has_key (group, "server-total"))
                    folder.server_total = key.get_integer (group, "server-total");
                if (key.has_key (group, "server-unread"))
                    folder.server_unread = key.get_integer (group, "server-unread");
                /* Prefer persisted STATUS floor over a stale tip-sized total. */
                if (folder.server_total > folder.total)
                    folder.total = folder.server_total;
                if (folder.server_unread > folder.unread)
                    folder.unread = folder.server_unread;
                folders.add (folder);
            }
            return folders;
        } catch (Error e) {
            debug ("Could not read folder tree cache: %s", e.message);
            return null;
        }
    }

    private static void save_folder_tree_to_disk_key (
        string account_uid,
        GenericArray<Folder> folders,
        string? engine
    ) {
        try {
            File.new_for_path (MailSession.folder_tree_cache_dir ()).make_directory_with_parents ();
        } catch (Error e) {
            if (!(e is IOError.EXISTS)) {
                debug ("Could not create folder tree cache dir: %s", e.message);
                return;
            }
        }

        try {
            var key = new KeyFile ();
            key.set_integer ("tree", "version", 1);
            key.set_integer ("tree", "count", (int) folders.length);
            if (engine != null && engine.length > 0)
                key.set_string ("tree", "engine", engine);
            for (uint i = 0; i < folders.length; i++) {
                var folder = folders[i];
                var group = "folder%u".printf (i);
                key.set_string (group, "name", folder.name ?? "");
                key.set_string (group, "full-name", folder.full_name ?? "");
                key.set_integer (group, "unread", folder.unread);
                key.set_integer (group, "total", folder.total);
                key.set_integer (group, "server-total", folder.server_total);
                key.set_integer (group, "server-unread", folder.server_unread);
                key.set_integer (group, "indent", (int) folder.indent);
                key.set_integer (group, "flags", (int) folder.flags);
            }
            key.save_to_file (MailSession.folder_tree_cache_file (account_uid));
        } catch (Error e) {
            debug ("Could not write folder tree cache: %s", e.message);
        }
    }

    private void present_folder_tree (
        Account account,
        GenericArray<Folder> folders,
        bool restore,
        Cancellable cancellable
    ) {
        this.folder_bin.child = this.folder_scrolled;
        apply_folder_tree (folders);
        remember_folder_tree (account, folders);
        mark_inbox_tree_on_sidebar ();

        if (!restore)
            return;

        if (account.has_mail) {
            this.mailbox_bootstrapping = true;
            schedule_mailbox_after_first_frame (account, cancellable);
        } else {
            restore_folder_selection ();
            set_conversation_heading (
                this.selected_folder != null ? this.selected_folder.name : _("Offline"),
                null
            );
        }
    }

    /* Header files for Archive and Sent are tens of thousands of rows.
     * Reading them inside the constructor, or on an idle queued before the
     * first frame, kept the window invisible for several seconds. */
    private void schedule_mailbox_after_first_frame (Account account, Cancellable cancellable) {
        if (this.get_mapped ()) {
            present_mailbox_from_cache.begin (account, cancellable);
            return;
        }
        ulong hook = 0;
        hook = this.map.connect (() => {
            this.disconnect (hook);
            add_tick_callback (() => {
                Idle.add (() => {
                    if (!cancellable.is_cancelled () && is_current_account (account))
                        present_mailbox_from_cache.begin (account, cancellable);
                    return Source.REMOVE;
                });
                return Source.REMOVE;
            });
        });
    }

    private async void present_mailbox_from_cache (Account account, Cancellable cancellable) {
        /* Show the sidebar selection immediately. Full header-list preload used
         * to run first and made every account switch wait on disk I/O even when
         * the folder tree was already cached. The first open is startup sync;
         * a click after that is folder sync. */
        this.folder_clicks_sync = false;
        restore_folder_selection ();
        var token = show_sync_status (_("Loading local cache…"));
        try {
            yield preload_all_header_lists_from_disk (account, cancellable);
        } finally {
            hide_sync_status (token);
        }
        /* Server work starts only after the cached tree and lists are shown. */
        this.folder_clicks_sync = true;
        var session_key = account.source_uid ?? account.uid;
        if (session_key != null
            && session_key.length > 0
            && this.startup_sync_done_accounts.contains (session_key)) {
            /* Re-select in the same session: I3 (timer), not another I1. */
            Utils.sync_log (
                "account switch “%s” — startup already done this session, timer sync".printf (
                    account.display_name
                )
            );
            schedule_mail_check.begin (false);
            return;
        }
        if (session_key != null && session_key.length > 0)
            this.startup_sync_done_accounts.set (session_key, 1);
        yield startup_refresh (cancellable);
    }

    private async void preload_all_header_lists_from_disk (Account account, Cancellable cancellable) {
        var folders = folders_from_tree (false);
        uint loaded = 0;
        uint messages = 0;
        var t0 = Utils.sync_tick ();

        /* Let the just-mapped window answer the compositor before the first
         * large index. A multi-second parse with no iteration is what KDE
         * paints as “not responding”. */
        Idle.add (preload_all_header_lists_from_disk.callback);
        yield;

        for (uint i = 0; i < folders.length; i++) {
            if (cancellable.is_cancelled ())
                return;

            var folder = folders[i];
            if (folder.is_virtual_view || folder.is_gmail_namespace)
                continue;

            var key = message_cache_key (account, folder);
            var existing = this.message_cache.get (key);
            if (existing != null && existing.length > 0) {
                touch_message_cache_key (key);
                continue;
            }

            var disk = yield load_header_list_cache_paced (account, folder, cancellable);
            if (disk == null || disk.length == 0)
                continue;

            this.message_cache.set (key, disk);
            touch_message_cache_key (key);
            int total;
            int unread;
            message_counts (disk, out total, out unread);
            /* Tip length must not wipe STATUS floors (Important 9k → 2500). */
            apply_folder_counts_from_list (account, folder, total, unread, disk.length);
            refresh_folder_badge (folder);
            loaded++;
            messages += disk.length;

            Idle.add (preload_all_header_lists_from_disk.callback);
            yield;
        }

        sync_bookmarks_folder ();
        sync_important_markers ();
        enforce_message_cache_ceiling ();
        /* Indexes are in RAM now. Regroup the open folder so Sent/Archive
         * siblings join without another disk walk. */
        var open = this.selected_folder;
        if (open != null && is_current_account (account) && is_current_folder (open)) {
            var shown = this.message_cache.get (message_cache_key (account, open));
            if (shown != null && shown.length > 0)
                display_messages (account, open, shown);
        }
        Utils.sync_log ("preload header-lists: %u folders, %u messages %s (ceiling %s)".printf (
            loaded,
            messages,
            Utils.sync_ms (t0),
            format_byte_size (Utils.message_cache_ceiling_bytes ())
        ));
    }

    private static string sync_cursor_path () {
        return Path.build_filename (
            Environment.get_user_data_dir (),
            "letter",
            "sync-cursor"
        );
    }

    /* phase is "headers" or "bodies". Index is the next folder in that wave. */
    private void save_sync_cursor (Account account, string phase, uint index) {
        var path = sync_cursor_path ();
        var uid = account.source_uid ?? account.uid;
        try {
            var dir = File.new_for_path (Path.get_dirname (path));
            dir.make_directory_with_parents ();
        } catch (Error e) {
            if (!(e is IOError.EXISTS)) {
                Utils.sync_log ("startup sync cursor dir: %s".printf (e.message));
                return;
            }
        }
        try {
            FileUtils.set_contents (path, "%s\n%s\n%u\n".printf (uid, phase, index));
        } catch (Error e) {
            Utils.sync_log ("startup sync cursor write: %s".printf (e.message));
        }
    }

    private void clear_sync_cursor () {
        try {
            File.new_for_path (sync_cursor_path ()).delete ();
        } catch (Error e) {
            /* Missing file is the steady state after a finished startup. */
        }
        try {
            File.new_for_path (Path.build_filename (
                Environment.get_user_data_dir (),
                "letter",
                "ingresso1-cursor"
            )).delete ();
        } catch (Error e) {
        }
    }

    private bool load_sync_cursor (Account account, out string phase, out uint index) {
        phase = "headers";
        index = 0;
        var path = sync_cursor_path ();
        var migrated = false;
        if (!FileUtils.test (path, FileTest.IS_REGULAR)) {
            path = Path.build_filename (
                Environment.get_user_data_dir (),
                "letter",
                "ingresso1-cursor"
            );
            if (!FileUtils.test (path, FileTest.IS_REGULAR))
                return false;
            migrated = true;
        }
        try {
            string text;
            FileUtils.get_contents (path, out text);
            var lines = text.split ("\n");
            if (lines.length < 3)
                return false;
            var uid = account.source_uid ?? account.uid;
            if (lines[0] != uid)
                return false;
            if (lines[1] != "headers" && lines[1] != "bodies")
                return false;
            phase = lines[1];
            index = (uint) int.parse (lines[2]);
            if (migrated) {
                save_sync_cursor (account, phase, index);
                try {
                    File.new_for_path (path).delete ();
                } catch (Error migrate_error) {
                }
            }
            return true;
        } catch (Error e) {
            Utils.sync_log ("startup sync cursor read: %s".printf (e.message));
            return false;
        }
    }

    /* 0 inbox tree, 1 sent tree, 2 every other real folder, 3 trash and junk.
     * The group is the nearest ancestor role, not the folder's own name. */
    private static int sync_folder_group (GenericArray<Folder> folders, uint index) {
        uint idx = index;
        for (int guard = 0; guard < 64; guard++) {
            var folder = folders[idx];
            switch (folder.kind) {
                case FolderKind.INBOX:
                    return 0;
                case FolderKind.SENT:
                case FolderKind.ARCHIVE:
                case FolderKind.ALL:
                    /* Archive / All Mail with Sent — I1 must fill them before
                     * “other” so a cold click is cache-first, not empty. */
                    return 1;
                case FolderKind.TRASH:
                case FolderKind.JUNK:
                    return 3;
                default:
                    break;
            }
            if (folder.indent <= 0)
                return 2;
            bool found = false;
            for (int i = (int) idx - 1; i >= 0; i--) {
                if (folders[i].indent < folder.indent) {
                    idx = (uint) i;
                    found = true;
                    break;
                }
            }
            if (!found)
                return 2;
        }
        return 2;
    }

    private bool is_letter_imap_account (Account? account = null) {
        /* Name kept for call-site churn; means any Letter-owned engine. */
        return is_letter_engine_account (account);
    }

    private bool is_letter_engine_account (Account? account = null) {
        var a = account ?? this.selected_account;
        return a != null && Account.is_letter_engine_backend (a.backend_name);
    }

    private GenericArray<Folder> sync_folder_order (bool force_full_cascade = false) {
        var source = folders_from_tree (false);
        /* letter-graph I1 (startup): full cascade Inbox→Sent→Archive→other→
         * Trash/Junk (Regole Globali / New Identity). letter-graph I3 and
         * letter-imap timer: Inbox + real children only (+ open folder).
         * Peer labels (Gmail Importanti, Archivio SMS, …) and Archive/Sent
         * are I4 click tip / Update Folder — not the new-mail timer.
         * force_full_cascade: timer resume of an I1 cursor must use the same
         * order the cursor was written with — slim scout remaps index 5 from
         * Archivio to Posposto and aborts the Archive walk. */
        var graph_startup_full = this.selected_account != null
            && this.selected_account.backend_name == "letter-graph"
            && (force_full_cascade
                || this.startup_sync_active
                || this.sync_log_name == "startup sync");
        if (is_letter_imap_account () && !graph_startup_full) {
            var slim = new GenericArray<Folder> ();
            var seen = new HashTable<string, uint8> (str_hash, str_equal);
            Folder? open = this.selected_folder;
            for (uint i = 0; i < source.length; i++) {
                var folder = source[i];
                if (folder.is_virtual_view || folder.is_gmail_namespace)
                    continue;
                /* Group 0 = Inbox or descendant (indent / path), not flat labels. */
                if (sync_folder_group (source, i) != 0)
                    continue;
                if (seen.contains (folder.full_name))
                    continue;
                slim.add (folder);
                seen.set (folder.full_name, 1);
            }
            if (open != null
                && !open.is_virtual_view
                && !open.is_gmail_namespace
                && !seen.contains (open.full_name)) {
                slim.add (open);
                seen.set (open.full_name, 1);
            }
            Utils.sync_log (
                "%s order (inbox-tree scout tip): %u folder(s)".printf (
                    this.sync_log_name,
                    slim.length
                )
            );
            return slim;
        }

        var groups = new GenericArray<Folder>[4];
        for (int g = 0; g < 4; g++)
            groups[g] = new GenericArray<Folder> ();
        for (uint i = 0; i < source.length; i++) {
            var folder = source[i];
            if (folder.is_virtual_view || folder.is_gmail_namespace)
                continue;
            groups[sync_folder_group (source, i)].add (folder);
        }
        var ordered = new GenericArray<Folder> ();
        for (int g = 0; g < 4; g++) {
            for (uint i = 0; i < groups[g].length; i++)
                ordered.add (groups[g][i]);
        }
        Utils.sync_log (
            "%s order: inbox=%u sent/archive=%u other=%u trash/junk=%u".printf (
                this.sync_log_name,
                groups[0].length,
                groups[1].length,
                groups[2].length,
                groups[3].length
            )
        );
        return ordered;
    }

    private async bool refresh_sync_tree (Account account, Cancellable cancellable) {
        note_background_status (_("Checking folders…"));
        Utils.sync_log ("%s — refresh folder tree".printf (this.sync_log_name));
        GenericArray<Folder> folders;
        try {
            folders = yield this.mail_session.list_folders (account, cancellable, true);
        } catch (Error e) {
            Utils.sync_log ("%s — refresh folder tree failed: %s".printf (this.sync_log_name, e.message));
            /* Keep cached sidebar; drop any full-page align spinner left from open. */
            if (this.selected_folder != null)
                present_folder_sync_failure (account, this.selected_folder, e.message);
            else
                show_toast (_("Could not refresh folders: %s").printf (e.message));
            return false;
        }
        if (!is_current_account (account) || cancellable.is_cancelled () || folders.length == 0)
            return false;
        var added = new GenericArray<string> ();
        var resolved = reuse_sidebar_folders (folders, added);
        apply_folder_tree (resolved);
        remember_folder_tree (account, resolved);
        mark_inbox_tree_on_sidebar ();
        this.folder_tree_needs_refresh = false;
        Utils.sync_log (
            "%s — tree %s (%u folders)".printf (
                this.sync_log_name,
                added.length == 0 ? "unchanged" : "updated",
                resolved.length
            )
        );
        return true;
    }

    private async void flush_pending_before_sync (Folder? scope = null) {
        if (scope != null && this.selected_account != null) {
            Utils.sync_log (
                "%s — scoped flush for “%s”".printf (this.sync_log_name, scope.name)
            );
            yield this.mail_session.flush_pending_local_changes_for_folder (
                this.selected_account,
                scope
            );
            return;
        }
        Utils.sync_log ("%s — flush pending moves/flags".printf (this.sync_log_name));
        yield this.mail_session.flush_pending_local_changes_async ();
    }

    /* Startup and scheduled sync step aside while the clicked folder runs.
     * Not used from inside folder sync itself (that would wait on its own flag). */
    private async void wait_for_folder_sync () {
        if (this.folder_sync_pending_name == null && !this.folder_sync_active)
            return;
        Utils.sync_log (
            "%s paused — click on “%s”".printf (
                this.sync_log_name,
                this.folder_sync_pending_name ?? "?"
            )
        );
        while (!this.tearing_down
            && (this.folder_sync_pending_name != null || this.folder_sync_active)) {
            Timeout.add (200, wait_for_folder_sync.callback);
            yield;
        }
        if (!this.tearing_down)
            Utils.sync_log ("%s resume after click".printf (this.sync_log_name));
    }

    /* An opened message and search go ahead of background body downloads. */
    private async void wait_for_body_fetch () {
        if (!this.body_fetch_active && !this.search_busy)
            return;
        var why = this.body_fetch_active ? "open body" : "search";
        Utils.sync_log ("%s bodies paused — %s".printf (this.sync_log_name, why));
        while (!this.tearing_down && (this.body_fetch_active || this.search_busy)) {
            Timeout.add (200, wait_for_body_fetch.callback);
            yield;
        }
        if (!this.tearing_down)
            Utils.sync_log ("%s bodies resume".printf (this.sync_log_name));
    }

    private void request_folder_sync (Folder folder) {
        if (folder.is_virtual_view || folder.is_gmail_namespace || folder.is_local_outbox)
            return;
        var account = this.selected_account;
        if (this.mail_session == null || account == null || account.kind == AccountKind.LOCAL || !account.has_mail)
            return;
        if (!network_is_available ())
            return;
        this.folder_sync_pending_name = folder.full_name;
        var serial = ++this.folder_sync_serial;
        Utils.sync_log ("folder sync — cache “%s”".printf (folder.name));
        run_folder_sync.begin (folder, serial);
    }

    private async void run_folder_sync (Folder folder, uint serial) {
        var account = this.selected_account;
        if (this.mail_session == null || account == null)
            return;
        var logged_wait = false;
        var headers_already = false;
        while (!this.tearing_down && serial == this.folder_sync_serial) {
            if (this.camel_align_busy && this.camel_align_full_name == folder.full_name) {
                headers_already = true;
                Timeout.add (300, run_folder_sync.callback);
                yield;
                continue;
            }
            if (this.camel_align_busy) {
                if (!logged_wait) {
                    Utils.sync_log_detail (
                        "folder sync waits — headers “%s” still open (delta link)".printf (
                            this.camel_align_name ?? "?"
                        )
                    );
                    logged_wait = true;
                }
                Timeout.add (300, run_folder_sync.callback);
                yield;
                continue;
            }
            if (this.folder_sync_active && this.folder_sync_running_serial != serial) {
                Timeout.add (200, run_folder_sync.callback);
                yield;
                continue;
            }
            break;
        }
        if (this.tearing_down || serial != this.folder_sync_serial)
            return;

        this.folder_sync_active = true;
        this.folder_sync_running_serial = serial;
        var prev_log = this.sync_log_name;
        this.sync_log_name = "folder sync";
        try {
            /* I4 beat A — R4.1 scoped flush (from/dest = open folder) before
             * align. Timer / startup / F5 still use the full flush. */
            yield flush_pending_before_sync (folder);
            if (this.tearing_down || serial != this.folder_sync_serial
                || !is_current_account (account) || !is_current_folder (folder))
                return;
            var ok = headers_already;
            if (!headers_already)
                ok = yield align_folder_headers (account, folder);
            if (this.tearing_down || serial != this.folder_sync_serial || !is_current_account (account))
                return;
            if (!is_current_folder (folder))
                return;
            if (ok) {
                if (this.idle_cancellable == null)
                    this.idle_cancellable = new Cancellable ();
                yield prefetch_folder_bodies (account, folder, this.idle_cancellable, false);
            } else if (is_current_folder (folder)) {
                /* Tip/until-done returned false without painting — drop spinner. */
                present_folder_sync_failure (account, folder, this.last_align_error);
            }
            if (serial == this.folder_sync_serial && is_current_folder (folder))
                Utils.sync_log ("folder sync finished “%s”".printf (folder.name));
        } finally {
            if (this.folder_sync_running_serial == serial) {
                this.sync_log_name = prev_log;
                this.folder_sync_active = false;
                if (this.folder_sync_pending_name == folder.full_name && serial == this.folder_sync_serial)
                    this.folder_sync_pending_name = null;
            }
            if (!this.tearing_down && !this.send_in_progress)
                flush_parked_mail_check ();
        }
    }

    private async void wait_if_sending () {
        if (!this.send_in_progress || this.tearing_down)
            return;
        Utils.sync_log ("%s paused between folders — send in progress".printf (this.sync_log_name));
        while (this.send_in_progress && !this.tearing_down) {
            Timeout.add (300, wait_if_sending.callback);
            yield;
        }
        Utils.sync_log ("%s resume after send".printf (this.sync_log_name));
    }

    private async bool align_folder_headers (Account account, Folder folder, bool user_force = false) {
        /* A folder that already has its list gets the short tip. Pages already
         * received stay saved, so a tip cut at 15s continues from that page.
         * An empty folder goes straight to until-done. A silent server still
         * ends the slice (see the stall check in refresh_folder_info).
         * Letter IMAP: a tip-sized cache far behind STATUS (All Mail 16k vs
         * 2500) must until-done walk — otherwise the oldest visible row stays
         * stuck mid-decade. */
        var letter_graph = account.backend_name == "letter-graph";
        GraphBodyWorker? body_worker = null;
        if (letter_graph && this.mail_session is RoutingMailBackend) {
            body_worker = ((RoutingMailBackend) this.mail_session).graph_body_worker (account);
            body_worker?.begin_interactive ();
        }
        try {
            return yield align_folder_headers_inner (
                account, folder, user_force, letter_graph
            );
        } finally {
            body_worker?.end_interactive ();
        }
    }

    /* Primary mailbox retention (Online Archive) removes the oldest mail.
     * When Letter holds more headers than totalItemCount, drop rows older
     * than the oldest message still on the server. Newer rows stay; the
     * delta tip still picks up a head that moved. */
    private async void trim_graph_retention_tail (
        Account account,
        Folder folder,
        GenericArray<Message> cached
    ) {
        if (!(this.mail_session is RoutingMailBackend))
            return;
        GraphFolderEdge? edge = null;
        try {
            edge = yield ((RoutingMailBackend) this.mail_session).graph_folder_edges (
                account,
                folder,
                this.idle_cancellable
            );
        } catch (Error e) {
            if (!(e is IOError.CANCELLED) && !Utils.is_cancelled_error (e))
                Utils.sync_log (
                    "%s tail “%s” failed: %s".printf (this.sync_log_name, folder.name, e.message)
                );
            return;
        }
        if (edge == null)
            return;
        string? local_newest = null;
        int64 local_newest_date = 0;
        var kept = new GenericArray<Message> ();
        uint dropped = 0;
        for (uint i = 0; i < cached.length; i++) {
            var message = cached[i];
            if (message.date > local_newest_date) {
                local_newest_date = message.date;
                local_newest = message.uid;
            }
            if (!message.local_only
                && message.uid != edge.oldest_id
                && message.date > 0
                && message.date < edge.oldest_unix) {
                dropped++;
                continue;
            }
            kept.add (message);
        }
        if (dropped == 0)
            return;
        var head_same = local_newest != null && local_newest == edge.newest_id;
        Utils.sync_log (
            "graph tail “%s” — drop %u older than server tail (local %u → %u, Graph %d, head %s)".printf (
                folder.name,
                dropped,
                cached.length,
                kept.length,
                folder.server_total,
                head_same ? "same" : "moved"
            )
        );
        store_folder_messages (account, folder, kept, null, true, false, true);
    }

    private async bool align_folder_headers_inner (
        Account account,
        Folder folder,
        bool user_force,
        bool letter_graph
    ) {
        if (letter_graph && this.mail_session is RoutingMailBackend) {
            try {
                yield ((RoutingMailBackend) this.mail_session).refresh_graph_folder_counts (
                    account,
                    folder,
                    this.idle_cancellable
                );
            } catch (Error e) {
                if (!(e is IOError.CANCELLED) && !Utils.is_cancelled_error (e))
                    Utils.sync_log (
                        "%s folder GET “%s” failed: %s".printf (
                            this.sync_log_name, folder.name, e.message
                        )
                    );
            }
        }
        var cached = this.message_cache.get (message_cache_key (account, folder));
        var warm = cached != null && cached.length > 0;
        /* Online Archive drops the oldest mail from the primary mailbox.
         * A surplus against totalItemCount is that tail, not a reason to
         * page the folder again. A page cursor still in progress is a
         * first walk: leave it alone. */
        if (letter_graph && warm && folder.server_total > 0
            && (int) cached.length > folder.server_total
            && !user_force
            && !graph_next_link_exists (account, folder)) {
            yield trim_graph_retention_tail (account, folder, cached);
            cached = this.message_cache.get (message_cache_key (account, folder));
            warm = cached != null && cached.length > 0;
        }
        /* Graph: a finished catalog plus a delta checkpoint stays incremental.
         * IMAP still uses LARGE_HEADER_GAP slop. */
        var graph_already_walked = letter_graph
            && warm
            && folder.server_total >= 0
            && graph_folder_caught_up (account, folder, cached);
        var lag_status = is_letter_imap_account (account)
            && folder.server_total > 0
            && !graph_already_walked
            && (cached == null
                || cached.length == 0
                || (letter_graph
                    ? (int) cached.length < folder.server_total
                    : (int) cached.length + LARGE_HEADER_GAP < folder.server_total));
        /* Letter’s index is far ahead of STATUS — another client deleted mail
         * (or Empty Trash). Force until-done so the finished walk can replace
         * the cache; tip-merge alone never drops vanished UIDs.
         * Graph surplus is the Online Archive tail, cut above. */
        var server_shrunk = is_letter_imap_account (account)
            && !letter_graph
            && folder.server_total >= 0
            && warm
            && (int) cached.length > folder.server_total + LARGE_HEADER_GAP;
        /* asctime Date (Findomestic etc.) used to store unix=0 — re-walk once. */
        var undated_repair = is_letter_imap_account (account)
            && warm
            && header_list_needs_date_repair (cached);
        /* Update Folder always until-done (product rule). */
        var force_full = lag_status || server_shrunk || undated_repair || user_force;
        var graph_has_resume = letter_graph && graph_next_link_exists (account, folder);
        var graph_has_delta = letter_graph && graph_delta_link_exists (account, folder);
        /* With a saved @odata.deltaLink, I1/I3 tip is an incremental delta
         * round (upserts + @removed) — prefer that over until-done from
         * totalItemCount lag/shrink noise. Without .graph-delta, keep the
         * legacy soft tip that ignores Online Archive / msgid-dedupe skew. */
        var graph_soft_i1_i3 = letter_graph
            && warm
            && !user_force
            && !graph_has_resume
            && (this.sync_log_name == "startup sync"
                || this.sync_log_name == "scheduled sync");
        var graph_headers_short = letter_graph
            && cached != null
            && folder.server_total > 0
            && (int) cached.length + LARGE_HEADER_GAP < folder.server_total
            && !graph_catalog_capped (account, folder, cached)
            && !graph_dedupe_gap_sealed (account, folder, cached.length);
        if (graph_soft_i1_i3 && (lag_status || server_shrunk) && !undated_repair
            && !graph_headers_short) {
            Utils.sync_log_detail (
                graph_has_delta
                    ? "%s headers “%s” delta tip (checkpoint — lag/shrink via Graph delta, local %u Graph %d)".printf (
                        this.sync_log_name,
                        folder.name,
                        cached.length,
                        folder.server_total
                    )
                    : "%s headers “%s” soft tip (Graph warm — lag/shrink ignored on I1/I3, local %u Graph %d)".printf (
                        this.sync_log_name,
                        folder.name,
                        cached.length,
                        folder.server_total
                    )
            );
            force_full = false;
        }
        if (server_shrunk && force_full) {
            Utils.sync_log_detail (
                "%s headers “%s” server shrunk (STATUS %d ← Letter %u) — until-done".printf (
                    this.sync_log_name,
                    folder.name,
                    folder.server_total,
                    cached.length
                )
            );
        }
        /* letter-imap folder click: tip first so a cold 32k Trash paints the
         * newest heads before the until-done walk. Startup scout still goes
         * straight to until-done when lag_status (Importanti catch-up).
         * letter-graph I4 cold click / I1 cold folder: tip first so the list
         * paints and disk gets headers; then escalate until-done (chunked).
         * Update Folder skips tip and goes straight to until-done chunks.
         * letter-graph I3 (timer/F5) on a warm caught-up folder: tip only
         * (Regole Globali R3.2 / R3.3). */
        var graph_folder_until_done = letter_graph && user_force;
        var imap_open_tip_first = is_letter_imap_account (account)
            && !letter_graph
            && !user_force
            && this.sync_log_name == "folder sync";
        var graph_open_tip_first = letter_graph
            && !user_force
            && !warm
            && (this.sync_log_name == "folder sync"
                || this.sync_log_name == "startup sync");
        /* Warm Graph lag on folder click: tip first, then escalate. */
        var graph_warm_tip_first = letter_graph
            && !user_force
            && warm
            && force_full
            && !graph_has_resume
            && this.sync_log_name == "folder sync";
        /* Empty on server + empty Letter: brief tip (SELECT→EXISTS 0), not a
         * full until-done queued behind Inbox. */
        var imap_empty_fast = is_letter_imap_account (account)
            && !letter_graph
            && !user_force
            && !warm
            && folder.server_total == 0;
        var use_tip = !graph_folder_until_done
            && !graph_has_resume
            && ((warm && !force_full)
                || imap_open_tip_first
                || graph_open_tip_first
                || graph_warm_tip_first
                || imap_empty_fast);
        var timeout = use_tip
            ? MailSession.REFRESH_INFO_BRIEF
            : MailSession.REFRESH_INFO_FORCE_UNTIL_DONE;
        var mode = use_tip ? "tip" : "until-done";
        if (undated_repair)
            Utils.sync_log_detail ("%s headers “%s” undated-repair until-done".printf (
                this.sync_log_name,
                folder.name
            ));
        /* Startup/timer scout: tip merge only — do not escalate a warm
         * letter-imap mailbox into a full walk every interval. Folder click
         * and Update Folder still escalate. */
        var imap_scout_tip = is_letter_imap_account (account)
            && !letter_graph
            && !user_force
            && !force_full
            && (this.sync_log_name == "scheduled sync"
                || this.sync_log_name == "startup sync");
        var letter_imap = is_letter_imap_account (account) && !letter_graph;
        var first_pass = true;
        while (!this.tearing_down) {
            while (!begin_camel_align_slice (folder, user_force)) {
                if (this.tearing_down)
                    return false;
                Timeout.add (500, align_folder_headers_inner.callback);
                yield;
            }
            /* Per-folder “Updating…” only for explicit Update Folder — startup
             * and timer walks keep the generic “Checking folders…” line. */
            if (user_force)
                note_background_status (_("Updating “%s”…").printf (folder.name));
            Utils.sync_log_detail ("%s headers “%s” (%s)".printf (this.sync_log_name, folder.name, mode));
            this.last_align_error = null;
            yield align_folder_with_server (
                account,
                folder,
                this.camel_align_cancellable,
                user_force,
                timeout
            );
            var ok = this.camel_align_cancellable != null
                && !this.camel_align_cancellable.is_cancelled ();
            var incomplete = this.mail_session.last_list_refresh_incomplete;
            var failed = this.mail_session.last_list_refresh_failed
                || (this.last_align_error != null && this.last_align_error.length > 0);
            var fail_msg = this.last_align_error;
            end_camel_align_slice ();
            if (!ok || failed) {
                relieve_after_folder_align (account, folder);
                present_folder_sync_failure (account, folder, fail_msg);
                return false;
            }
            if (!incomplete) {
                relieve_after_folder_align (account, folder);
                return true;
            }
            if (first_pass && warm && imap_scout_tip) {
                Utils.sync_log_detail (
                    "%s headers “%s” tip done (letter-imap scout — no until-done)".printf (
                        this.sync_log_name,
                        folder.name
                    )
                );
                relieve_after_folder_align (account, folder);
                return true;
            }
            /* Warm Graph already caught up (!force_full): tip may still report
             * more pages (folder > 300). Do not escalate — that re-downloaded
             * Sent/Archive from the head every launch after msgid-dedupe migrate. */
            if (first_pass && use_tip && letter_graph && !force_full
                && !graph_address_header_repair ()) {
                Utils.sync_log_detail (
                    "%s headers “%s” tip done (letter-graph warm — no until-done)".printf (
                        this.sync_log_name,
                        folder.name
                    )
                );
                relieve_after_folder_align (account, folder);
                return true;
            }
            if (first_pass && use_tip) {
                Utils.sync_log_detail (
                    "%s headers “%s” tip unfinished — saved pages kept, continuing".printf (
                        this.sync_log_name,
                        folder.name
                    )
                );
                timeout = MailSession.REFRESH_INFO_FORCE_UNTIL_DONE;
                mode = "until-done";
                first_pass = false;
                continue;
            }
            /* letter-imap until-done is sliced (~2k headers); letter-graph
             * until-done is chunked (~3 Graph pages). Keep going either way
             * so Archive is not abandoned after the first slice. */
            if ((letter_imap || letter_graph)
                && timeout == MailSession.REFRESH_INFO_FORCE_UNTIL_DONE) {
                first_pass = false;
                Idle.add (align_folder_headers_inner.callback);
                yield;
                continue;
            }
            /* Cursor stays on this folder. Finished pages are already
             * saved; the rest of this delta is still open, so skipping
             * the folder would leave it unfinished. */
            Utils.sync_log_detail (
                "%s headers “%s” delta still open — retry this folder next launch".printf (
                    this.sync_log_name,
                    folder.name
                )
            );
            relieve_after_folder_align (account, folder);
            return false;
        }
        return false;
    }

    private async void prefetch_folder_bodies (
        Account account,
        Folder folder,
        Cancellable cancellable,
        bool yield_to_click
    ) {
        if (folder_skips_body_prefetch (folder))
            return;
        /* No per-folder “Downloading…” status — it lags the real work and
         * misleads during BodyWorker idle waits. Background bar stays on
         * “Checking folders…” until the walk pops. */
        /* Graph BodyWorker: selected-folder preference window runs as soon as
         * headers are not busy (I1/I3/I4 pass yield_to_click=true — do not
         * require !yield_to_click or Inbox waits 30s after every F5 tip).
         * Other folders wait until ≥30s idle after interactive work. */
        if (account.backend_name == "letter-graph"
            && this.mail_session is RoutingMailBackend) {
            var worker = ((RoutingMailBackend) this.mail_session).graph_body_worker (account);
            var open_pref = this.selected_folder != null
                && this.selected_folder.full_name == folder.full_name;
            if (worker != null && !worker.may_prefetch (open_pref)) {
                Utils.sync_log_detail (
                    "%s bodies “%s” — BodyWorker wait (idle ≥%us)".printf (
                        this.sync_log_name,
                        folder.name,
                        GraphBodyWorker.IDLE_SECONDS
                    )
                );
                while (!this.tearing_down
                    && !cancellable.is_cancelled ()
                    && is_current_account (account)
                    && worker != null
                    && !worker.may_prefetch (open_pref)) {
                    if (yield_to_click)
                        yield wait_for_folder_sync ();
                    Timeout.add_seconds (1, prefetch_folder_bodies.callback);
                    yield;
                }
                if (this.tearing_down || cancellable.is_cancelled ()
                    || !is_current_account (account))
                    return;
            }
        }
        var key = message_cache_key (account, folder);
        var listed = this.message_cache.get (key);
        /* Header align may have dropped unpinned RAM (disk index kept).
         * Body walk still needs the list — rehydrate before giving up. */
        if (listed == null || listed.length == 0) {
            var disk = load_header_list_cache (account, folder);
            if (disk != null && disk.length > 0) {
                this.message_cache.set (key, disk);
                touch_message_cache_key (key);
                listed = disk;
                Utils.sync_log_detail (
                    "%s bodies “%s” — rehydrated %u headers from disk".printf (
                        this.sync_log_name,
                        folder.name,
                        disk.length
                    )
                );
            }
        }
        if (listed == null || listed.length == 0) {
            Utils.sync_log_detail (
                "%s bodies “%s” skipped — no header list yet".printf (
                    this.sync_log_name,
                    folder.name
                )
            );
            return;
        }
        Utils.sync_log_detail ("%s bodies “%s”".printf (this.sync_log_name, folder.name));
        var days = body_cache_days ();
        var max_index = body_prefetch_max_index (account, folder);
        if (max_index == 0 && days > 0 && listed.length > 0) {
            /* Newest header is already outside body-cache-days — still pull a
             * small newest tip (no date filter) so first setup is not empty. */
            max_index = (int) uint.min (listed.length, MailSession.PREFETCH_NETWORK_CHUNK) - 1;
            if (max_index < 0)
                max_index = 0;
            days = 0;
            Utils.sync_log_detail (
                "%s bodies “%s” — preference window empty, tip %d newest".printf (
                    this.sync_log_name,
                    folder.name,
                    max_index + 1
                )
            );
        }
        uint total_fetched = 0;
        while (!cancellable.is_cancelled () && is_current_account (account) && !this.tearing_down) {
            if (!yield_to_click && !is_current_folder (folder))
                return;
            yield wait_if_sending ();
            if (yield_to_click)
                yield wait_for_folder_sync ();
            yield wait_for_body_fetch ();
            if (Utils.process_rss_above_soft_ceiling ()) {
                this.mail_session.relieve_memory_pressure ();
                if (Utils.process_rss_above_soft_ceiling ()) {
                    /* Waiting here holds folder sync, and the mail check stays
                     * parked until it ends — so new mail never arrives. The
                     * cursor stays; the next check tries bodies again. */
                    var rss_mb = Utils.process_rss_bytes () / (1024.0 * 1024.0);
                    Utils.sync_log_detail (
                        "%s bodies “%s” stopped — memory still %.0f MiB".printf (
                            this.sync_log_name,
                            folder.name,
                            rss_mb
                        )
                    );
                    return;
                }
            }
            uint fetched = 0;
            try {
                fetched = yield this.mail_session.prefetch_recent (
                    account,
                    folder,
                    listed,
                    days,
                    cancellable,
                    max_index
                );
            } catch (Error e) {
                if (!(e is IOError.CANCELLED))
                    Utils.sync_log ("%s bodies “%s” failed: %s".printf (this.sync_log_name, folder.name, e.message));
                return;
            }
            total_fetched += fetched;
            if (fetched < MailSession.PREFETCH_NETWORK_CHUNK) {
                Utils.sync_log_detail (
                    "%s bodies “%s” done (fetched %u this wave)".printf (
                        this.sync_log_name,
                        folder.name,
                        total_fetched
                    )
                );
                if (account.backend_name == "letter-graph"
                    && days > 0
                    && this.mail_session is RoutingMailBackend) {
                    ((RoutingMailBackend) this.mail_session).prune_graph_stale_bodies (
                        account,
                        folder,
                        listed,
                        days
                    );
                }
                /* letter-imap: index .eml already on disk that prefetch skipped
                 * (no MIME on the probe path). Quiet — search deepen still
                 * covers the rest on demand. */
                if (is_letter_imap_account (account)
                    && !cancellable.is_cancelled ()
                    && is_current_account (account)) {
                    try {
                        var indexed = yield this.mail_session.index_more_cached_bodies (
                            account,
                            folder,
                            120,
                            cancellable
                        );
                        if (indexed > 0) {
                            Utils.sync_log (
                                "%s body index idle “%s” +%u".printf (
                                    this.sync_log_name,
                                    folder.name,
                                    indexed
                                )
                            );
                        }
                    } catch (Error e) {
                        if (!(e is IOError.CANCELLED)) {
                            Utils.sync_log (
                                "%s body index idle “%s” failed: %s".printf (
                                    this.sync_log_name,
                                    folder.name,
                                    e.message
                                )
                            );
                        }
                    }
                }
                return;
            }
        }
    }

    /* Headers of every real folder, then bodies. resume reads the cursor file.
     * Returns false when the wave stops early and the cursor stays put. */
    private async bool run_sync_walk (
        Account account,
        Cancellable cancellable,
        GenericArray<Folder> ordered,
        bool resume
    ) {
        string phase = "headers";
        uint index = 0;
        if (resume && !load_sync_cursor (account, out phase, out index)) {
            phase = "headers";
            index = 0;
        }
        if (index > ordered.length)
            index = ordered.length;
        Utils.sync_log (
            "%s resume %s at %u/%u".printf (this.sync_log_name, phase, index, ordered.length)
        );

        if (phase == "headers") {
            if (index < ordered.length) {
                Utils.sync_log (
                    "%s — headers (%u/%u)".printf (
                        this.sync_log_name,
                        ordered.length - index,
                        ordered.length
                    )
                );
            }
            for (uint i = index; i < ordered.length; i++) {
                if (this.tearing_down || cancellable.is_cancelled () || !is_current_account (account))
                    return false;
                yield wait_if_sending ();
                yield wait_for_folder_sync ();
                var folder = ordered[i];
                int group = 2;
                var all = folders_from_tree (false);
                for (uint n = 0; n < all.length; n++) {
                    if (all[n].full_name == folder.full_name) {
                        group = sync_folder_group (all, n);
                        break;
                    }
                }
                var step = group == 0 ? 4 : group == 1 ? 5 : group == 3 ? 7 : 6;
                Utils.sync_log_detail (
                    "%s step %d — “%s” (%u/%u)".printf (
                        this.sync_log_name,
                        step,
                        folder.name,
                        i + 1,
                        ordered.length
                    )
                );
                var ok = yield align_folder_headers (account, folder);
                if (!ok) {
                    save_sync_cursor (account, "headers", i);
                    Utils.sync_log (
                        "%s headers stopped at “%s” — cursor kept".printf (
                            this.sync_log_name,
                            folder.name
                        )
                    );
                    return false;
                }
                save_sync_cursor (account, "headers", i + 1);
            }
            phase = "bodies";
            index = 0;
            save_sync_cursor (account, "bodies", 0);
        }

        Utils.sync_log ("%s step 8 — bodies".printf (this.sync_log_name));
        for (uint i = index; i < ordered.length; i++) {
            if (this.tearing_down || cancellable.is_cancelled () || !is_current_account (account))
                return false;
            yield wait_for_folder_sync ();
            yield prefetch_folder_bodies (account, ordered[i], cancellable, true);
            save_sync_cursor (account, "bodies", i + 1);
        }

        clear_sync_cursor ();
        return true;
    }

    /* Same folders as startup sync, with the folder on screen moved to the front. */
    private GenericArray<Folder> scheduled_sync_order () {
        var ordered = sync_folder_order ();
        var open = this.selected_folder;
        if (open == null || open.is_virtual_view)
            return ordered;
        uint found = ordered.length;
        for (uint i = 0; i < ordered.length; i++) {
            if (ordered[i].full_name == open.full_name) {
                found = i;
                break;
            }
        }
        if (found == 0 || found >= ordered.length)
            return ordered;
        var next = new GenericArray<Folder> ();
        next.add (ordered[found]);
        for (uint i = 0; i < ordered.length; i++) {
            if (i != found)
                next.add (ordered[i]);
        }
        Utils.sync_log (
            "scheduled sync — open folder “%s” first".printf (open.name)
        );
        return next;
    }

    private async void startup_refresh (Cancellable cancellable) {
        this.calendar_view?.sync_with_mail ();
        var account = this.selected_account;
        if (this.mail_session == null || account == null || account.kind == AccountKind.LOCAL || !account.has_mail)
            return;
        if (this.startup_sync_active)
            return;

        this.startup_sync_active = true;
        this.mailbox_bootstrapping = false;
        var finished = false;
        push_background_status (_("Checking folders…"));
        try {
            Utils.sync_log ("startup sync step 1 — cache_first (lists already on screen)");
            if (cancellable.is_cancelled () || this.tearing_down)
                return;

            if (!yield refresh_sync_tree (account, cancellable))
                return;
            if (!is_current_account (account) || cancellable.is_cancelled ())
                return;

            watch_new_mail_folders.begin ();
            yield flush_pending_before_sync ();
            if (!is_current_account (account) || cancellable.is_cancelled ())
                return;
            if (this.mail_session.has_blocking_local_flushes ()) {
                Utils.sync_log ("startup sync step 3 still running — headers wait");
                return;
            }

            var ordered = sync_folder_order ();
            if (!yield run_sync_walk (account, cancellable, ordered, true))
                return;
            finished = true;
            Utils.sync_log ("startup sync finished");
        } finally {
            this.startup_sync_active = false;
            this.mailbox_bootstrapping = false;
            pop_background_status ();
            if (!this.tearing_down && !this.send_in_progress
                && (finished || this.mail_check_parked || this.mail_check_wanted))
                flush_parked_mail_check ();
        }
    }

    private void mark_inbox_tree_on_sidebar () {
        uint heavy_indent = 0;
        var under_heavy = false;

        for (int i = 0; this.folder_list.get_row_at_index (i) != null; i++) {
            var row = this.folder_list.get_row_at_index (i) as FolderRow;
            if (row == null)
                continue;

            var folder = row.folder;
            if (under_heavy && folder.indent <= heavy_indent)
                under_heavy = false;

            if (folder_is_heavy_watch_root (folder)) {
                folder.watch_new_mail = false;
                under_heavy = true;
                heavy_indent = folder.indent;
                continue;
            }

            if (under_heavy) {
                folder.watch_new_mail = false;
                continue;
            }

            folder.watch_new_mail = folder_watches_new_mail (folder);
        }
    }

    private static bool folder_is_heavy_watch_root (Folder folder) {
        switch (folder.kind) {
            case FolderKind.ARCHIVE:
            case FolderKind.ALL:
            case FolderKind.JUNK:
            case FolderKind.TRASH:
            case FolderKind.SENT:
            case FolderKind.DRAFTS:
            case FolderKind.OUTBOX:
                return true;
            default:
                return false;
        }
    }

    private static bool folder_watches_new_mail (Folder folder) {
        if (folder.is_virtual_view || folder.is_gmail_namespace)
            return false;
        return true;
    }

    private void restore_folder_selection () {
        FolderRow? inbox = null;
        FolderRow? first = null;

        for (int i = 0; this.folder_list.get_row_at_index (i) != null; i++) {
            var row = this.folder_list.get_row_at_index (i) as FolderRow;
            if (row == null)
                continue;

            if (first == null)
                first = row;
            if (row.folder.kind == FolderKind.INBOX) {
                inbox = row;
                break;
            }
        }

        var row = inbox ?? first;
        if (row == null)
            return;

        this.folder_list.select_row (row);
        on_folder_activated (row);
    }

    private void on_folder_activated (Gtk.ListBoxRow row) {
        var folder_row = row as FolderRow;
        if (folder_row == null)
            return;

        this.selected_folder = folder_row.folder;
        if (is_searching)
            clear_search_state ();

        this.conversation_title.title = folder_row.folder.name;
        this.conversation_title.subtitle = folder_counts_label (folder_row.folder);
        apply_offline_heading ();
        var keep_uid = this.pending_select_uid;
        this.pending_select_uid = null;
        clear_list_focus ();
        if (keep_uid == null) {
            this.open_message_uid = null;
            this.open_content = null;
            this.open_message = null;
            cancel_mark_seen ();
            set_message_actions_enabled (false);
            show_reader_empty ();
        } else {
            this.open_message_uid = keep_uid;
            this.open_content = null;
            this.open_message = find_cached_message (this.selected_account, folder_row.folder, keep_uid);
            cancel_mark_seen ();
        }

        /* Paint optimistic moves synchronously so the destination is never
         * empty while the async disk/Camel path catches up. */
        paint_optimistic_destination (folder_row.folder);
        load_messages.begin (folder_row.folder);
    }

    private void paint_optimistic_destination (Folder folder) {
        var account = this.selected_account;
        if (account == null)
            return;
        var key = message_cache_key (account, folder);
        var pending = this.optimistic_dest_headers.get (key);
        if (pending == null || pending.length == 0)
            return;

        var cache = ensure_optimistic_dest_headers (
            account, folder, this.message_cache.get (key)
        );
        if (cache == null || cache.length == 0)
            return;
        Utils.sync_log (
            "optimistic dest paint “%s” (%u headers, %u pending)".printf (
                folder.name,
                cache.length,
                pending.length
            )
        );
        display_messages (account, folder, cache);
    }

    private async void load_messages (Folder folder) {
        var account = this.selected_account;
        if (this.mail_session == null || account == null)
            return;

        this.display_messages_generation++;
        var cache_key = message_cache_key (account, folder);
        if (folder.is_local_outbox) {
            show_outbox_messages ();
            return;
        }
        if (folder.is_bookmarks_view) {
            show_bookmarked_messages ();
            return;
        }
        if (folder.is_gmail_namespace) {
            this.message_store.remove_all ();
            this.open_conversation = null;
            this.open_message = null;
            this.open_content = null;
            this.open_message_uid = null;
            set_message_actions_enabled (false);
            show_reader_empty ();
            show_conversation_placeholder (
                _("Gmail Labels"),
                _("“[Gmail]” groups labels such as Important and Starred. Open one of those folders to read mail.")
            );
            return;
        }
        var cached = this.message_cache.get (cache_key);
        var tree_total = folder.total;
        var tree_unread = folder.unread;
        /* Cache-first: always show what we already have. Never cover a non-empty
         * list with the full-page “Aligning local cache” spinner — deep sync /
         * watermark gaps continue in the background. */
        if (cached == null || cached.length == 0) {
            var from_disk = load_header_list_cache (account, folder);
            if (from_disk != null && account.backend_name == "letter-graph")
                from_disk = scrub_graph_disk_headers (account, folder, from_disk);
            if (from_disk != null && from_disk.length > 0) {
                note_header_high_water (account, folder, from_disk.length);
                store_folder_messages (account, folder, from_disk, null, false);
                cached = this.message_cache.get (cache_key) ?? from_disk;
                Utils.sync_log_detail ("open folder disk prime “%s” → %u headers".printf (
                    folder.name,
                    cached.length
                ));
            } else if (from_disk != null && from_disk.length == 0) {
                /* Empty on-disk index is not “authoritative empty” when the
                 * tree/Graph already reports mail (Hotmail Inbox: totalItemCount
                 * 1 + empty AQMk header file → “1 message” + Nessun messaggio). */
                var server_says_mail = folder.server_total > 0
                    || folder.total > 0
                    || folder.unread > 0;
                if (server_says_mail) {
                    Utils.sync_log (
                        "open folder skip empty disk prime “%s” (tree %d/%d)".printf (
                            folder.name,
                            folder.unread,
                            int.max (folder.total, folder.server_total)
                        )
                    );
                } else {
                    store_folder_messages (account, folder, from_disk, null, false, true);
                    cached = this.message_cache.get (cache_key) ?? from_disk;
                    Utils.sync_log_detail ("open folder disk prime “%s” → 0 headers".printf (folder.name));
                }
            }
        } else {
            /* RAM stub after live folder-changed / eviction must not win over
             * a much larger on-disk index. */
            var disk_n = disk_header_list_count (account, folder);
            if (disk_n >= MailSession.HEADER_LIST_LARGE
                && cached.length + LARGE_HEADER_GAP < disk_n) {
                var from_disk = load_header_list_cache (account, folder);
                if (from_disk != null && from_disk.length > cached.length) {
                    Utils.sync_log (
                        "open folder repair “%s” RAM %u ← disk %u".printf (
                            folder.name,
                            cached.length,
                            from_disk.length
                        )
                    );
                    store_folder_messages (account, folder, from_disk, null, false);
                    /* Use the merged RAM list — from_disk alone drops local_only. */
                    cached = this.message_cache.get (cache_key) ?? from_disk;
                }
            }
        }
        /* Pending optimistic moves outlive RAM stubs / disk repair. */
        cached = ensure_optimistic_dest_headers (account, folder, cached);
        if (cached != null && cached.length > 0) {
            touch_message_cache_key (cache_key);
            display_messages (account, folder, cached);
            maybe_harvest_sent_recipients (account, folder, cached);
            /* High-water is sync metadata only — never inflate folder.total /
             * the heading above the rows actually in the list (that made large
             * folders look full while scrolling into empty ListView space). */
        } else if (cached != null && folder.total <= 0 && folder.unread <= 0) {
            /* Known empty. A stale tree count must not cover it. */
            touch_message_cache_key (cache_key);
            display_messages (account, folder, cached);
        } else if (folder_waiting_for_cache (folder)
            && !this.optimistic_dest_headers.contains (cache_key)) {
            show_folder_cache_align_loading (folder);
        } else if (!this.optimistic_dest_headers.contains (cache_key)) {
            show_conversation_loading (
                _("Loading Messages"),
                _("Reading the local list for “%s”…").printf (folder.name)
            );
        }

        /* Cache is already on screen. A click after the first open syncs
         * this folder (headers, then its bodies) ahead of the background wave. */
        if (this.folder_clicks_sync)
            request_folder_sync (folder);

        try {
            yield this.mail_session.follow_folder (account, folder);
        } catch (Error e) {
            debug ("Could not watch “%s”: %s", folder.name, e.message);
        }

        if (!is_current_folder (folder))
            return;

        /* Cache-first: fill from disk/Camel local first. Rebuild Letter's header
         * list when it lags Camel's summary. No server refresh on open. */
        var hint_total = int.max (folder.total, tree_total);
        var hint_unread = int.max (folder.unread, tree_unread);
        cached = this.message_cache.get (cache_key);
        var need_hydrate = cached == null;
        if (!need_hydrate && cached.length > 0) {
            /* Don't block folder open on Camel when a header sync holds the
             * lock — the disk or RAM list is already on screen. */
            if (!this.mail_session.header_sync_busy) {
                need_hydrate = yield headers_lag_camel_summary (
                    account,
                    folder,
                    cached.length,
                    this.idle_cancellable ?? new Cancellable ()
                );
            }
        }
        if (need_hydrate) {
            /* letter-imap has no Camel local summary. An empty Letter index
             * with a STATUS total must wait for folder-sync tip — a parallel
             * hydrate FETCH raced the align and wrote 0 headers over Trash. */
            if (is_letter_imap_account (account)
                && (cached == null || cached.length == 0)
                && (hint_total > 0 || hint_unread > 0 || folder.server_total > 0)) {
                folder.total = int.max (folder.total, hint_total);
                folder.unread = int.max (folder.unread, hint_unread);
                refresh_folder_badge (folder);
                if (!this.optimistic_dest_headers.contains (cache_key))
                    show_folder_cache_align_loading (folder);
            } else {
                yield hydrate_folder_headers (
                    account,
                    folder,
                    this.idle_cancellable ?? new Cancellable ()
                );
                if (!is_current_folder (folder))
                    return;
                cached = ensure_optimistic_dest_headers (
                    account, folder, this.message_cache.get (cache_key)
                );
                if (cached != null && cached.length > 0)
                    display_messages (account, folder, cached);
                else if (hint_total > 0 || hint_unread > 0) {
                    folder.total = int.max (folder.total, hint_total);
                    folder.unread = int.max (folder.unread, hint_unread);
                    refresh_folder_badge (folder);
                    if (!this.optimistic_dest_headers.contains (cache_key))
                        show_folder_cache_align_loading (folder);
                }
            }
        }
        cached = ensure_optimistic_dest_headers (
            account, folder, this.message_cache.get (cache_key)
        );
        /* A finished align already stored an empty list and cleared the badge.
         * The pre-click hint must not put the aligning spinner back on top. */
        if (cached != null && cached.length == 0
            && folder.total <= 0 && folder.unread <= 0) {
            if (is_current_folder (folder) && this.search_text.length == 0)
                display_messages (account, folder, cached);
        } else if (cached != null && cached.length > 0) {
            if (is_current_folder (folder) && this.search_text.length == 0)
                display_messages (account, folder, cached);
        } else if ((cached == null || cached.length == 0)
            && (folder.total > 0 || folder.unread > 0 || hint_total > 0 || hint_unread > 0)
            && !folder.is_gmail_namespace
            && !this.optimistic_dest_headers.contains (cache_key)) {
            /* Include Inbox/watch folders — Graph totalItemCount with an empty
             * Letter index must not stay on “Nessun messaggio”. */
            if (folder.total <= 0 && hint_total > 0)
                folder.total = hint_total;
            if (folder.unread <= 0 && hint_unread > 0)
                folder.unread = hint_unread;
            show_folder_cache_align_loading (folder);
        }
        /* Do not bump folder.total to header high-water here — the list must
         * match the heading; deep sync catches the watermark in the background. */
    }

    private static bool network_is_available () {
        return NetworkMonitor.get_default ().network_available;
    }

    private bool folder_summary_looks_incomplete (int expected_total, uint local_count) {
        if (expected_total <= 0 || local_count >= (uint) expected_total)
            return false;
        var missing = expected_total - (int) local_count;
        return missing >= LARGE_HEADER_GAP
            || (expected_total > (int) local_count * 2 && missing > 100);
    }

    /* Enough undated rows that an asctime/INTERNALDATE parser fix should re-walk. */
    private static bool header_list_needs_date_repair (GenericArray<Message>? listed) {
        if (listed == null || listed.length == 0)
            return false;
        uint undated = 0;
        for (uint i = 0; i < listed.length; i++) {
            if (listed[i].date <= 0)
                undated++;
        }
        return undated >= 5
            || (listed.length >= 50 && undated * 20 >= listed.length);
    }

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

    private static void message_counts (GenericArray<Message> messages, out int total, out int unread) {
        total = (int) messages.length;
        unread = 0;
        for (uint i = 0; i < messages.length; i++) {
            if (!messages[i].seen)
                unread++;
        }
    }

    private static string message_cache_key (Account account, Folder folder) {
        return "%s\n%s".printf (account.source_uid ?? account.uid, folder.full_name);
    }

    private void touch_message_cache_key (string key) {
        this.message_cache_touched.set (key, Utils.sync_tick ());
    }

    private static size_t estimate_message_bytes (Message message) {
        size_t n = 384;
        n += estimate_str_bytes (message.uid);
        n += estimate_str_bytes (message.subject);
        n += estimate_str_bytes (message.from);
        n += estimate_str_bytes (message.to);
        n += estimate_str_bytes (message.cc);
        n += estimate_str_bytes (message.preview);
        n += estimate_str_bytes (message.search_blob);
        n += estimate_str_bytes (message.from_blob);
        n += estimate_str_bytes (message.to_blob);
        n += estimate_str_bytes (message.conversation_key);
        if (message.msgid_refs != null && message.msgid_refs.length > 0)
            n += (size_t) message.msgid_refs.length * 8;
        return n;
    }

    /* string.length is int; a multi‑GiB corrupt preview can wrap negative and
     * sign-extend into size_t (~2^64), inverting the cache ceiling (#49). */
    private static size_t estimate_str_bytes (string? value) {
        if (value == null || value.length <= 0)
            return 0;
        return (size_t) value.length;
    }

    private size_t estimate_message_cache_bytes () {
        size_t total = 0;
        var keys = this.message_cache.get_keys ();
        foreach (var key in keys) {
            var messages = this.message_cache.get (key);
            if (messages == null)
                continue;
            total += 128 + key.length;
            for (uint i = 0; i < messages.length; i++)
                total += estimate_message_bytes (messages[i]);
        }
        return total;
    }

    private bool message_cache_key_is_pinned (string key) {
        var account = this.selected_account;
        if (account == null)
            return false;
        if (this.selected_folder != null
            && !this.selected_folder.is_virtual_view
            && message_cache_key (account, this.selected_folder) == key)
            return true;

        var folders = folders_from_tree (false);
        for (uint i = 0; i < folders.length; i++) {
            var folder = folders[i];
            if (message_cache_key (account, folder) != key)
                continue;
            /* Inbox tree + Sent + Archive: header RAM only (not MIME).
             * Reply threads and search extras need Archive siblings in RAM. */
            if (folder_is_incoming_watch (folder)
                || folder.kind == FolderKind.SENT
                || folder.is_archive_mailbox)
                return true;
        }
        return false;
    }

    /* After Update Folder / align: flush Camel MIME arenas and drop header
     * RAM for folders that are not selected / Inbox-tree / Sent / Archive.
     * Disk index and high-water stay; open folder rehydrates from disk. */
    private void relieve_after_folder_align (Account account, Folder folder) {
        if (this.mail_session != null)
            this.mail_session.relieve_memory_pressure ();
        var key = message_cache_key (account, folder);
        if (message_cache_key_is_pinned (key))
            return;
        if (!this.message_cache.contains (key))
            return;
        var messages = this.message_cache.get (key);
        this.message_cache.remove (key);
        this.message_cache_touched.remove (key);
        this.grouped_list_cache.remove (key);
        Utils.sync_log_detail (
            "message-cache drop after align “%s” (%u headers → disk)".printf (
                folder.name,
                messages != null ? messages.length : 0
            )
        );
    }

    private void enforce_message_cache_ceiling () {
        var ceiling = Utils.message_cache_ceiling_bytes ();
        var used = estimate_message_cache_bytes ();
        if (used <= ceiling)
            return;

        var keys = new GenericArray<string> ();
        foreach (var key in this.message_cache.get_keys ())
            keys.add (key);

        for (uint i = 0; i < keys.length; i++) {
            uint best = i;
            int64 best_t = cache_touch_time (keys[i]);
            for (uint j = i + 1; j < keys.length; j++) {
                int64 t = cache_touch_time (keys[j]);
                if (t < best_t) {
                    best = j;
                    best_t = t;
                }
            }
            if (best != i) {
                var tmp = keys[i];
                keys[i] = keys[best];
                keys[best] = tmp;
            }
        }

        uint evicted = 0;
        uint msgs = 0;
        for (uint i = 0; i < keys.length && used > ceiling; i++) {
            var key = keys[i];
            if (message_cache_key_is_pinned (key))
                continue;
            var messages = this.message_cache.get (key);
            if (messages == null)
                continue;
            size_t folder_bytes = 128 + key.length;
            for (uint j = 0; j < messages.length; j++)
                folder_bytes += estimate_message_bytes (messages[j]);
            this.message_cache.remove (key);
            this.message_cache_touched.remove (key);
            this.grouped_list_cache.remove (key);
            used = used > folder_bytes ? used - folder_bytes : 0;
            evicted++;
            msgs += messages.length;
        }

        if (evicted > 0) {
            Utils.sync_log (
                "message-cache eviction: dropped %u folders (%u headers), now ~%s / ceiling %s".printf (
                    evicted,
                    msgs,
                    format_byte_size (used),
                    format_byte_size (ceiling)
                )
            );
            sync_bookmarks_folder ();
        }
    }

    private int64 cache_touch_time (string key) {
        return this.message_cache_touched.get (key) ?? (int64) 0;
    }

    private static string format_byte_size (size_t bytes) {
        if (bytes >= 1024UL * 1024UL)
            return "%.0f MiB".printf (bytes / (1024.0 * 1024.0));
        if (bytes >= 1024UL)
            return "%.0f KiB".printf (bytes / 1024.0);
        return "%llu B".printf ((uint64) bytes);
    }

    private static bool header_list_cache_worth_saving (Folder folder, GenericArray<Message> messages) {
        return folder_is_bulk_storage (folder) || messages.length >= 200;
    }

    private void queue_header_list_cache_save (
        Account account,
        Folder folder,
        GenericArray<Message> messages
    ) {
        if (!header_list_cache_worth_saving (folder, messages))
            return;
        var key = message_cache_key (account, folder);
        var existing = this.header_cache_save_sources.get (key);
        if (existing != 0)
            Source.remove (existing);

        /* Capture snapshots — folder/account may change before the timer fires. */
        var account_uid = account.source_uid ?? account.uid;
        var folder_full = folder.full_name;
        var folder_name = folder.name;
        var snapshot = new GenericArray<Message> ();
        for (uint i = 0; i < messages.length; i++)
            snapshot.add (messages[i]);

        var source = Timeout.add (1500, () => {
            this.header_cache_save_sources.remove (key);
            save_header_list_cache (account_uid, folder_full, folder_name, snapshot);
            return Source.REMOVE;
        });
        this.header_cache_save_sources.set (key, source);
    }

    /* Count headers already on disk without a full parse (line count − banner). */
    private static uint disk_header_list_count (Account account, Folder folder) {
        var path = MailSession.header_list_cache_file (
            account.source_uid ?? account.uid,
            folder.full_name
        );
        if (!FileUtils.test (path, FileTest.IS_REGULAR))
            return 0;
        string contents;
        try {
            FileUtils.get_contents (path, out contents);
        } catch (Error e) {
            return 0;
        }
        if (!contents.has_prefix ("letter-headers-v1"))
            return 0;
        uint n = 0;
        var lines = contents.split ("\n");
        for (uint i = 1; i < lines.length; i++) {
            if (lines[i].length > 0)
                n++;
        }
        return n;
    }

    /* Debounced saves must not die with the window — flush on quit. */
    private void flush_header_list_cache_saves_now () {
        var keys = new GenericArray<string> ();
        foreach (var key in this.header_cache_save_sources.get_keys ())
            keys.add (key);
        for (uint i = 0; i < keys.length; i++) {
            var id = this.header_cache_save_sources.get (keys[i]);
            if (id != 0)
                Source.remove (id);
            this.header_cache_save_sources.remove (keys[i]);
        }
        /* Persist current RAM lists so the last good count survives restart. */
        var account = this.selected_account;
        if (account == null)
            return;
        var folders = folders_from_tree (false);
        for (uint i = 0; i < folders.length; i++) {
            var folder = folders[i];
            var cached = this.message_cache.get (message_cache_key (account, folder));
            if (cached == null || cached.length == 0)
                continue;
            if (!folder_is_bulk_storage (folder) && cached.length < 200)
                continue;
            var disk_n = disk_header_list_count (account, folder);
            if (cached.length == 0) {
                /* Explicit empty (Empty folder / cleared index) must win. */
            } else if (folder_is_large (account, folder)
                && disk_n > 0
                && cached.length + LARGE_HEADER_GAP < disk_n) {
                Utils.sync_log (
                    "quit header flush skip shrink “%s” (%u < disk %u)".printf (
                        folder.name,
                        cached.length,
                        disk_n
                    )
                );
                continue;
            }
            save_header_list_cache (
                account.source_uid ?? account.uid,
                folder.full_name,
                folder.name,
                cached
            );
        }
    }

    private static Message? message_from_header_cache_parts (
        Folder folder,
        string[] parts,
        bool outgoing
    ) {
        if (parts.length < 10 || parts[0].length == 0)
            return null;

        var flags = int.parse (parts[2]);
        var subject = header_cache_unescape (parts[4]);
        var from_raw = header_cache_unescape (parts[5]);
        var to_raw = header_cache_unescape (parts[6]);
        var cc_raw = parts.length > 7 ? header_cache_unescape (parts[7]) : "";
        var preview = Utils.sanitize_message_preview (
            parts.length > 8 ? header_cache_unescape (parts[8]) : null
        );
        var conversation_key = parts.length > 9 ? header_cache_unescape (parts[9]) : "";
        if (conversation_key.length == 0)
            conversation_key = null;
        var refs_raw = parts.length > 10 ? parts[10] : "";

        /* Graph once stored "Name <email>" in the index; strip for list UI
         * (Camel parity) while keeping raw for search + Sent harvest. */
        var from = Utils.display_address (from_raw);
        var to = Utils.display_address_list (to_raw);
        var cc = Utils.display_address_list (cc_raw);

        var from_blob = new StringBuilder ();
        Utils.append_search_part (from_blob, from);
        Utils.append_search_part (from_blob, from_raw);
        var to_blob = new StringBuilder ();
        Utils.append_search_part (to_blob, to);
        Utils.append_search_part (to_blob, to_raw);
        Utils.append_search_part (to_blob, cc);
        Utils.append_search_part (to_blob, cc_raw);
        var search = new StringBuilder ();
        Utils.append_search_part (search, subject);
        Utils.append_search_part (search, from_raw);
        Utils.append_search_part (search, to_raw);
        Utils.append_search_part (search, cc_raw);
        Utils.append_search_part (search, preview);

        var msg_outgoing = (flags & (1 << 4)) != 0 || outgoing;
        string? to_header = null;
        string? cc_header = null;
        if (to_raw.contains ("@"))
            to_header = to_raw;
        if (cc_raw.contains ("@"))
            cc_header = cc_raw;
        return new Message () {
            uid = parts[0],
            date = int64.parse (parts[1]),
            seen = (flags & (1 << 0)) != 0,
            flagged = (flags & (1 << 1)) != 0,
            important = (flags & (1 << 2)) != 0 || folder.kind == FolderKind.IMPORTANT,
            has_attachment = (flags & (1 << 3)) != 0,
            outgoing = msg_outgoing,
            local_only = (flags & (1 << 5)) != 0,
            msgid_hash = uint64.parse (parts[3]),
            subject = subject,
            from = from,
            to = to,
            cc = cc,
            to_header = to_header,
            cc_header = cc_header,
            preview = preview,
            conversation_key = conversation_key,
            msgid_refs = parse_msgid_refs (refs_raw),
            folder_name = folder.name,
            folder_full_name = folder.full_name,
            list_address = msg_outgoing && to.length > 0 ? to : from,
            from_blob = from_blob.str,
            to_blob = to_blob.str,
            search_blob = search.str,
        };
    }

    /* Corrupt previews (invalid UTF-8 ×6 amplification) made one Sent index
     * 400+ MiB; loading it OOMs before any log line (#49). Healthy indexes
     * for tens of thousands of headers stay well under this. */
    private const int64 HEADER_LIST_CACHE_MAX_BYTES = 48 * 1024 * 1024;
    private const int HEADER_LIST_LINE_MAX_BYTES = 8 * 1024;

    private static GenericArray<Message>? load_header_list_cache (Account account, Folder folder) {
        var account_uid = account.source_uid ?? account.uid;
        var path = MailSession.header_list_cache_file (account_uid, folder.full_name);
        if (!FileUtils.test (path, FileTest.IS_REGULAR))
            return null;

        try {
            var info = File.new_for_path (path).query_info (
                FileAttribute.STANDARD_SIZE,
                FileQueryInfoFlags.NONE
            );
            if (info.get_size () > HEADER_LIST_CACHE_MAX_BYTES) {
                Utils.sync_log (
                    "header list cache quarantine “%s” (%lld bytes > %lld); rebuild from Camel".printf (
                        folder.full_name,
                        info.get_size (),
                        HEADER_LIST_CACHE_MAX_BYTES
                    )
                );
                quarantine_header_list_cache (path);
                return null;
            }
        } catch (Error e) {
            debug ("Could not stat header list cache: %s", e.message);
        }

        string contents;
        try {
            FileUtils.get_contents (path, out contents);
        } catch (Error e) {
            debug ("Could not read header list cache: %s", e.message);
            return null;
        }

        var lines = contents.split ("\n");
        if (lines.length < 2 || lines[0] != "letter-headers-v1")
            return null;

        var outgoing = folder.kind == FolderKind.SENT
            || folder.kind == FolderKind.DRAFTS
            || folder.kind == FolderKind.OUTBOX;
        var messages = new GenericArray<Message> ();
        append_header_cache_lines (messages, folder, lines, outgoing, 1, lines.length);
        /* Valid file with no rows is a known empty folder. null means the
         * index is missing — the next open must not treat those the same. */
        return messages;
    }

    /* Parse off the main thread. The compositor ping is answered while
     * Archive's index is read, so KDE does not gray the window. */
    private async GenericArray<Message>? load_header_list_cache_paced (
        Account account,
        Folder folder,
        Cancellable cancellable
    ) {
        var path = MailSession.header_list_cache_file (
            account.source_uid ?? account.uid,
            folder.full_name
        );
        if (!FileUtils.test (path, FileTest.IS_REGULAR))
            return null;

        GenericArray<Message>? parsed = null;
        SourceFunc resume = load_header_list_cache_paced.callback;
        new Thread<void*> ("letter-header-index", () => {
            if (!cancellable.is_cancelled ())
                parsed = load_header_list_cache (account, folder);
            Idle.add (() => {
                resume ();
                return Source.REMOVE;
            });
            return null;
        });
        yield;
        if (cancellable.is_cancelled ())
            return null;
        return parsed;
    }

    private static void append_header_cache_lines (
        GenericArray<Message> messages,
        Folder folder,
        string[] lines,
        bool outgoing,
        int start,
        int end
    ) {
        for (int i = start; i < end; i++) {
            var line = lines[i];
            if (line.length == 0)
                continue;
            if (line.length > HEADER_LIST_LINE_MAX_BYTES) {
                line = trim_header_cache_line (line);
                if (line.length == 0)
                    continue;
            }
            var parts = line.split ("\t", 11);
            if (parts.length > 8 && parts[8].length > Utils.MESSAGE_PREVIEW_INPUT_MAX_BYTES)
                parts[8] = parts[8].substring (0, Utils.MESSAGE_PREVIEW_INPUT_MAX_BYTES);
            var message = message_from_header_cache_parts (folder, parts, outgoing);
            if (message != null)
                messages.add (message);
        }
    }

    private static string graph_next_link_path (Account account, Folder folder) {
        return MailSession.header_list_cache_file (
            account.source_uid ?? account.uid,
            folder.full_name
        ) + ".graph-next";
    }

    private static string graph_delta_link_path (Account account, Folder folder) {
        return MailSession.header_list_cache_file (
            account.source_uid ?? account.uid,
            folder.full_name
        ) + ".graph-delta";
    }

    private static string graph_catalog_ceiling_path (Account account, Folder folder) {
        return MailSession.header_list_cache_file (
            account.source_uid ?? account.uid,
            folder.full_name
        ) + ".graph-ceiling";
    }

    /* Plain /messages paging already stopped, still under totalItemCount. */
    private static bool graph_catalog_capped (
        Account account,
        Folder folder,
        GenericArray<Message>? cached
    ) {
        if (cached == null)
            return false;
        var path = graph_catalog_ceiling_path (account, folder);
        if (!FileUtils.test (path, FileTest.IS_REGULAR))
            return false;
        string contents;
        try {
            FileUtils.get_contents (path, out contents);
        } catch (Error e) {
            return false;
        }
        var ceiling = int.parse (contents.strip ());
        return ceiling > 0
            && (int) cached.length + LARGE_HEADER_GAP >= ceiling;
    }

    /* Finished catalog whose stored list stays under totalItemCount because
     * several Graph ids share one Message-ID. Mirrors
     * GraphMailBackend.graph_dedupe_gap_sealed (that one also writes the
     * floor the first time). An open nextLink is a walk still in progress. */
    private static bool graph_dedupe_gap_sealed (
        Account account,
        Folder folder,
        uint have
    ) {
        if (have == 0 || folder.server_total < 0)
            return false;
        if (!graph_delta_link_exists (account, folder))
            return false;
        if (graph_next_link_exists (account, folder))
            return false;
        var floor = load_graph_floor (account, folder);
        if (floor >= 0)
            return (int) have + LARGE_HEADER_GAP >= floor;
        return (int) have * 2 >= folder.server_total;
    }

    /* After a finished Graph round, remember the deduped length. A raw list
     * that already matched totalItemCount may shrink here; that shorter
     * floor is the catalog, not a hole. Later deltas only raise the floor. */
    private static void note_graph_catalog_floor (
        Account account,
        Folder folder,
        uint raw,
        uint stored
    ) {
        if (stored == 0 || folder.server_total < 0)
            return;
        var raw_closed = (int) raw + LARGE_HEADER_GAP >= folder.server_total;
        var floor = load_graph_floor (account, folder);
        var synced = load_graph_synced_total (account, folder);
        var follow = floor >= 0
            && synced > 0
            && (int) stored + LARGE_HEADER_GAP >= floor;
        if (!raw_closed && !follow)
            return;
        if (floor < 0)
            Utils.sync_log (
                "graph headers “%s” dedupe gap sealed (local %u, Graph %d)".printf (
                    folder.name,
                    stored,
                    folder.server_total
                )
            );
        save_graph_synced_total (account, folder, folder.server_total);
        if (raw_closed || floor < 0 || (int) stored > floor)
            save_graph_floor (account, folder, (int) stored);
    }

    private static string graph_floor_path (Account account, Folder folder) {
        return MailSession.header_list_cache_file (
            account.source_uid ?? account.uid,
            folder.full_name
        ) + ".graph-floor";
    }

    private static int load_graph_floor (Account account, Folder folder) {
        var path = graph_floor_path (account, folder);
        if (!FileUtils.test (path, FileTest.IS_REGULAR))
            return -1;
        string contents;
        try {
            FileUtils.get_contents (path, out contents);
        } catch (Error e) {
            return -1;
        }
        return int.parse (contents.strip ());
    }

    private static void save_graph_floor (Account account, Folder folder, int count) {
        if (count < 0)
            return;
        var path = graph_floor_path (account, folder);
        var dir = Path.get_dirname (path);
        try {
            DirUtils.create_with_parents (dir, 0700);
            FileUtils.set_contents (path, "%d\n".printf (count));
        } catch (Error e) {
            warning ("Graph header floor save “%s”: %s", folder.name, e.message);
        }
    }

    private static string graph_synced_total_path (Account account, Folder folder) {
        return MailSession.header_list_cache_file (
            account.source_uid ?? account.uid,
            folder.full_name
        ) + ".graph-synced";
    }

    private static bool graph_next_link_exists (Account account, Folder folder) {
        return FileUtils.test (graph_next_link_path (account, folder), FileTest.IS_REGULAR);
    }

    private static bool graph_delta_link_exists (Account account, Folder folder) {
        return FileUtils.test (graph_delta_link_path (account, folder), FileTest.IS_REGULAR);
    }

    private static int load_graph_synced_total (Account account, Folder folder) {
        var path = graph_synced_total_path (account, folder);
        if (!FileUtils.test (path, FileTest.IS_REGULAR))
            return -1;
        string contents;
        try {
            FileUtils.get_contents (path, out contents);
        } catch (Error e) {
            return -1;
        }
        return int.parse (contents.strip ());
    }

    private static void save_graph_synced_total (Account account, Folder folder, int total) {
        if (total < 0)
            return;
        var path = graph_synced_total_path (account, folder);
        var dir = Path.get_dirname (path);
        try {
            DirUtils.create_with_parents (dir, 0700);
            FileUtils.set_contents (path, "%d\n".printf (total));
        } catch (Error e) {
            warning ("Graph synced-total save “%s”: %s", folder.name, e.message);
        }
    }

    /* True when a finished Graph walk already matched this totalItemCount
     * (msgid dedupe may leave local count slightly under Graph), or when a
     * .graph-delta checkpoint means incremental tips see remote deletes.
     * Also migrates pre-marker installs that have a large warm cache and no
     * nextLink. */
    private static bool graph_folder_caught_up (
        Account account,
        Folder folder,
        GenericArray<Message>? cached
    ) {
        if (cached == null || cached.length == 0 || folder.server_total < 0)
            return false;
        /* An open nextLink is a walk still in progress — including the delta
         * token round that follows a full header catalog. */
        if (graph_next_link_exists (account, folder))
            return false;
        if (graph_dedupe_gap_sealed (account, folder, cached.length))
            return true;
        var close = (int) cached.length + LARGE_HEADER_GAP >= folder.server_total;
        if (graph_delta_link_exists (account, folder)
            && (close || graph_catalog_capped (account, folder, cached)))
            return true;
        var synced = load_graph_synced_total (account, folder);
        if (synced >= folder.server_total && close)
            return true;
        if (synced >= 0)
            return false;
        var gap = folder.server_total - (int) cached.length;
        if (gap < 0)
            gap = -gap;
        if (gap > LARGE_HEADER_GAP * 2)
            return false;
        /* Drop a mid-rewalk nextLink left by an exact-lag until-done from the
         * head — local is already ≈ Graph total after msgid dedupe. */
        var next_path = graph_next_link_path (account, folder);
        if (FileUtils.test (next_path, FileTest.IS_REGULAR)) {
            FileUtils.unlink (next_path);
            Utils.sync_log (
                "graph nextLink drop “%s” — local %u ≈ Graph %d".printf (
                    folder.name,
                    cached.length,
                    folder.server_total
                )
            );
        }
        save_graph_synced_total (account, folder, folder.server_total);
        Utils.sync_log (
            "graph synced migrate “%s” — local %u ≈ Graph %d (msgid dedupe)".printf (
                folder.name,
                cached.length,
                folder.server_total
            )
        );
        return true;
    }

    private static void quarantine_header_list_cache (string path) {
        try {
            move_aside_cache_file (path, path + ".corrupt");
            var highwater = path + ".highwater";
            if (FileUtils.test (highwater, FileTest.IS_REGULAR))
                move_aside_cache_file (highwater, highwater + ".corrupt");
            var next = path + ".graph-next";
            if (FileUtils.test (next, FileTest.IS_REGULAR))
                move_aside_cache_file (next, next + ".corrupt");
            var delta = path + ".graph-delta";
            if (FileUtils.test (delta, FileTest.IS_REGULAR))
                move_aside_cache_file (delta, delta + ".corrupt");
            var synced = path + ".graph-synced";
            if (FileUtils.test (synced, FileTest.IS_REGULAR))
                move_aside_cache_file (synced, synced + ".corrupt");
            var floor = path + ".graph-floor";
            if (FileUtils.test (floor, FileTest.IS_REGULAR))
                move_aside_cache_file (floor, floor + ".corrupt");
        } catch (Error e) {
            warning ("Could not quarantine header list cache %s: %s", path, e.message);
            try {
                File.new_for_path (path).delete ();
            } catch (Error e2) {
                warning ("Could not delete oversized header list cache %s: %s", path, e2.message);
            }
        }
    }

    private static void move_aside_cache_file (string path, string dest) throws Error {
        var src = File.new_for_path (path);
        var dst = File.new_for_path (dest);
        if (dst.query_exists ())
            dst.delete ();
        src.move (dst, FileCopyFlags.OVERWRITE);
    }

    /* Keep uid/date/flags/… fields; drop an oversized preview so split stays cheap. */
    private static string trim_header_cache_line (string line) {
        var parts = line.split ("\t", 11);
        if (parts.length < 9)
            return line.substring (0, int.min (line.length, HEADER_LIST_LINE_MAX_BYTES));
        if (parts[8].length > Utils.MESSAGE_PREVIEW_MAX_BYTES)
            parts[8] = parts[8].substring (0, Utils.MESSAGE_PREVIEW_MAX_BYTES);
        var builder = new StringBuilder ();
        for (int i = 0; i < parts.length; i++) {
            if (i > 0)
                builder.append_c ('\t');
            builder.append (parts[i]);
        }
        return builder.str;
    }

    private static void save_header_list_cache (
        string account_uid,
        string folder_full_name,
        string folder_name,
        GenericArray<Message> messages,
        bool accept_shrink = false
    ) {
        var path = MailSession.header_list_cache_file (account_uid, folder_full_name);
        uint write_n = 0;
        for (uint i = 0; i < messages.length; i++) {
            if (messages[i].uid != null && messages[i].uid.length > 0)
                write_n++;
        }
        if (FileUtils.test (path, FileTest.IS_REGULAR)) {
            uint disk_n = 0;
            string existing;
            try {
                FileUtils.get_contents (path, out existing);
                if (existing.has_prefix ("letter-headers-v1")) {
                    var lines = existing.split ("\n");
                    for (uint i = 1; i < lines.length; i++) {
                        if (lines[i].length > 0)
                            disk_n++;
                    }
                }
            } catch (Error e) {
            }
            /* Never replace a larger index with a non-empty partial.
             * write_n == 0 is allowed (Empty folder / explicit clear).
             * accept_shrink is a finished Gmail Important refresh. */
            if (HeaderListPolicy.disk_cache_refuses_shrink (disk_n, write_n, accept_shrink)) {
                Utils.sync_log_detail (
                    "disk header cache refuse shrink “%s” (%u ← disk %u)".printf (
                        folder_name,
                        write_n,
                        disk_n
                    )
                );
                return;
            }
        }
        var dir = Path.get_dirname (path);
        try {
            File.new_for_path (dir).make_directory_with_parents ();
        } catch (Error e) {
            if (!(e is IOError.EXISTS)) {
                debug ("Could not create header list cache dir: %s", e.message);
                return;
            }
        }

        var builder = new StringBuilder ("letter-headers-v1\n");
        for (uint i = 0; i < messages.length; i++) {
            var message = messages[i];
            if (message.uid == null || message.uid.length == 0)
                continue;

            int flags = 0;
            if (message.seen)
                flags |= 1 << 0;
            if (message.flagged)
                flags |= 1 << 1;
            if (message.important)
                flags |= 1 << 2;
            if (message.has_attachment)
                flags |= 1 << 3;
            if (message.outgoing)
                flags |= 1 << 4;
            /* Optimistic moves / local drafts must survive RAM eviction. */
            if (message.local_only)
                flags |= 1 << 5;

            builder.append (message.uid);
            builder.append_c ('\t');
            builder.append (message.date.to_string ());
            builder.append_c ('\t');
            builder.append (flags.to_string ());
            builder.append_c ('\t');
            builder.append (message.msgid_hash.to_string ());
            builder.append_c ('\t');
            builder.append (header_cache_escape (message.subject));
            builder.append_c ('\t');
            builder.append (header_cache_escape (message.from));
            builder.append_c ('\t');
            /* List rows show the display name. The raw To/Cc (with the
             * mailbox) stays in this column so Sent harvest can suggest it. */
            builder.append (header_cache_escape (
                header_cache_address (message.to_header, message.to)
            ));
            builder.append_c ('\t');
            builder.append (header_cache_escape (
                header_cache_address (message.cc_header, message.cc)
            ));
            builder.append_c ('\t');
            builder.append (header_cache_escape (message.preview));
            builder.append_c ('\t');
            builder.append (header_cache_escape (message.conversation_key));
            builder.append_c ('\t');
            builder.append (format_msgid_refs (message.msgid_refs));
            builder.append_c ('\n');
        }

        try {
            FileUtils.set_contents (path, builder.str);
            Utils.sync_log_detail ("disk header cache wrote “%s” (%u headers)".printf (
                folder_name,
                messages.length
            ));
        } catch (Error e) {
            debug ("Could not write header list cache: %s", e.message);
        }
    }

    /* Prefer the hidden raw header. Display names alone have no mailbox. */
    private static string header_cache_address (string? stored, string? display) {
        if (stored != null && stored.strip ().length > 0)
            return stored;
        return display ?? "";
    }

    internal static string header_cache_escape (string? raw) {
        if (raw == null || raw.length == 0)
            return "";
        var text = Utils.replace_literal (raw, "\\", "\\\\");
        return Utils.replace_literal (Utils.replace_literal (text, "\t", "\\t"), "\n", "\\n");
    }

    internal static string header_cache_unescape (string raw) {
        var builder = new StringBuilder ();
        var escaped = false;
        unichar c;
        int index = 0;
        while (raw.get_next_char (ref index, out c)) {
            if (!escaped && c == '\\') {
                escaped = true;
                continue;
            }
            if (escaped) {
                if (c == 't')
                    builder.append_c ('\t');
                else if (c == 'n')
                    builder.append_c ('\n');
                else
                    builder.append_unichar (c);
                escaped = false;
                continue;
            }
            builder.append_unichar (c);
        }
        return builder.str;
    }

    private static uint64[] parse_msgid_refs (string raw) {
        if (raw.length == 0)
            return new uint64[0];
        var parts = raw.split (",");
        var refs = new uint64[parts.length];
        for (int i = 0; i < parts.length; i++)
            refs[i] = uint64.parse (parts[i]);
        return refs;
    }

    private static string format_msgid_refs (uint64[]? refs) {
        if (refs == null || refs.length == 0)
            return "";
        var builder = new StringBuilder ();
        for (int i = 0; i < refs.length; i++) {
            if (i > 0)
                builder.append_c (',');
            builder.append (refs[i].to_string ());
        }
        return builder.str;
    }

    private static string hide_key (Account account, Folder folder, string uid) {
        return "%s\n%s\n%s".printf (account.source_uid ?? account.uid, folder.full_name, uid);
    }

    private static string notification_token (Account account, Folder folder, Message message) {
        return "%s\x1f%s\x1f%s".printf (account.source_uid ?? account.uid, folder.full_name, message.uid);
    }

    private static bool parse_notification_token (
        string token,
        out string account_uid,
        out string folder_name,
        out string uid
    ) {
        account_uid = "";
        folder_name = "";
        uid = "";
        var parts = token.split ("\x1f", 3);
        if (parts.length < 3)
            return false;
        account_uid = parts[0];
        folder_name = parts[1];
        uid = parts[2];
        return account_uid.length > 0 && folder_name.length > 0 && uid.length > 0;
    }

    private Folder? folder_by_full_name (string full_name) {
        var folders = folders_from_tree ();
        for (uint i = 0; i < folders.length; i++) {
            if (folders[i].full_name == full_name)
                return folders[i];
        }
        return null;
    }

    private Message? find_cached_message (Account? account, Folder folder, string uid) {
        if (account == null)
            return null;
        var cache = this.message_cache.get (message_cache_key (account, folder));
        if (cache == null)
            return null;
        for (uint i = 0; i < cache.length; i++) {
            if (cache[i].uid == uid)
                return cache[i];
        }
        return null;
    }

    private Conversation? conversation_for_message (Message message) {
        for (uint i = 0; i < this.message_store.n_items; i++) {
            var conversation = this.message_store.get_item (i) as Conversation;
            if (conversation != null && conversation.contains (message.uid, message.folder_full_name))
                return conversation;
        }
        return null;
    }

    private void open_notified_message (Folder folder, string uid) {
        FolderRow? row = null;
        for (int i = 0; this.folder_list.get_row_at_index (i) != null; i++) {
            var candidate = this.folder_list.get_row_at_index (i) as FolderRow;
            if (candidate == null || candidate.folder.full_name != folder.full_name)
                continue;
            row = candidate;
            break;
        }
        if (row == null)
            return;

        this.pending_select_uid = uid;
        this.folder_list.select_row (row);
        on_folder_activated (row);
    }

    private static HashTable<string, uint8> snapshot_uids (GenericArray<Message>? messages) {
        var known = new HashTable<string, uint8> (str_hash, str_equal);
        if (messages == null)
            return known;
        for (uint i = 0; i < messages.length; i++)
            known.set (messages[i].uid, 1);
        return known;
    }

    private bool user_is_looking_at (Folder folder) {
        if (!is_current_folder (folder))
            return false;
        if (!this.get_mapped ())
            return false;
        if (this.is_suspended ())
            return false;
        return this.is_active;
    }

    private async void watch_new_mail_folders () {
        var account = this.selected_account;
        if (this.mail_session == null || account == null || account.kind == AccountKind.LOCAL || !account.has_mail)
            return;

        var letter_imap = is_letter_imap_account (account);
        var folders = folders_from_tree ();
        uint n = 0;
        for (uint i = 0; i < folders.length; i++) {
            var folder = folders[i];
            /* letter-imap IDLE cap is Inbox + open folder; open_folder follows
             * the selected mailbox. Do not IDLE every watch_new_mail role. */
            if (letter_imap) {
                if (folder.kind != FolderKind.INBOX)
                    continue;
            } else if (!folder.watch_new_mail && folder.kind != FolderKind.INBOX) {
                continue;
            }
            try {
                yield this.mail_session.follow_folder (account, folder);
                n++;
            } catch (Error e) {
                debug ("Could not watch “%s”: %s", folder.name, e.message);
            }
        }
        Utils.sync_log ("watching %u new-mail folder(s)".printf (n));
    }

    private void notify_new_arrivals (
        Account account,
        Folder folder,
        GenericArray<Message> messages,
        HashTable<string, uint8> known
    ) {
        if (!this.settings.get_boolean ("notifications"))
            return;
        if (this.mailbox_bootstrapping)
            return;
        /* Pending archive/delete still on Graph — Camel still lists those UIDs. */
        if (this.mail_session != null && this.mail_session.has_pending_local_flushes ())
            return;
        if (folder.kind == FolderKind.SENT || folder.kind == FolderKind.DRAFTS
            || folder.kind == FolderKind.OUTBOX || folder.kind == FolderKind.JUNK
            || folder.kind == FolderKind.TRASH || folder.kind == FolderKind.STARRED
            || folder.kind == FolderKind.IMPORTANT)
            return;
        if (!folder.watch_new_mail && folder.kind != FolderKind.INBOX)
            return;

        var fresh = new GenericArray<Message> ();
        for (uint i = 0; i < messages.length; i++) {
            var message = messages[i];
            if (known.contains (message.uid) || message.seen || message.outgoing || message.is_placeholder)
                continue;
            if (this.hidden_uids.contains (hide_key (account, folder, message.uid)))
                continue;
            var seen_key = hide_key (account, folder, message.uid);
            if (this.notified_uids.contains (seen_key))
                continue;
            fresh.add (message);
        }
        if (fresh.length == 0)
            return;

        if (user_is_looking_at (folder)) {
            Utils.sync_log ("skip notify “%s”: looking at folder (%u new)".printf (
                folder.name,
                fresh.length
            ));
            return;
        }

        var app = get_application () as Application;
        if (app == null)
            return;

        uint shown = 0;
        uint extra = 0;
        const uint LIMIT = 5;
        var aggregate = this.settings.get_boolean ("notification-sound-aggregate");
        for (uint i = 0; i < fresh.length; i++) {
            var message = fresh[i];
            this.notified_uids.set (hide_key (account, folder, message.uid), 1);
            if (shown >= LIMIT) {
                extra++;
                continue;
            }
            var sound = aggregate ? take_aggregated_notification_sound () : true;
            send_mail_notification (app, account, folder, message, sound);
            shown++;
        }
        Utils.sync_log ("notify “%s”: %u shown, %u extra".printf (folder.name, shown, extra));
        if (extra == 0)
            return;

        var title = ngettext ("%u more new message", "%u more new messages", extra).printf (extra);
        app.notifier.show_more (title, account.display_name, "more\x1f%s\x1f%s".printf (
            account.source_uid ?? account.uid,
            folder.full_name
        ));
    }

    /* One sound for a whole arrival burst (mail-check / Camel watch). Further
     * alerts in this window stay silent; the next mail-check resets the slot. */
    private const int64 NOTIFICATION_SOUND_AGGREGATE_WINDOW = 45 * TimeSpan.SECOND;

    private bool take_aggregated_notification_sound () {
        var now = Utils.sync_tick ();
        if (this.last_notification_sound_at > 0
            && (now - this.last_notification_sound_at) < NOTIFICATION_SOUND_AGGREGATE_WINDOW)
            return false;
        this.last_notification_sound_at = now;
        return true;
    }

    private void reset_notification_sound_cycle () {
        this.last_notification_sound_at = 0;
    }

    private void send_mail_notification (Application app, Account account, Folder folder, Message message, bool sound) {
        var token = notification_token (account, folder, message);
        var title = message.subject != null && message.subject.length > 0
            ? message.subject
            : _("(No subject)");
        app.notifier.show_new_mail (title, message.from, token, sound);
    }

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
        }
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

        var merged = MailSession.union_msgid_refs (shown.msgid_refs, parent.msgid_refs);
        if (parent.msgid_hash != 0)
            merged = MailSession.union_msgid_refs (merged, new uint64[] { parent.msgid_hash });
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
        var chain = MailSession.union_msgid_refs (content.ancestor_refs, message.msgid_refs);
        if (message.msgid_hash != 0)
            chain = MailSession.union_msgid_refs (chain, new uint64[] { message.msgid_hash });
        chain = MailSession.union_msgid_refs (
            chain,
            MailSession.msgid_refs_from_raw_headers (content.in_reply_to, content.references)
        );
        chain = MailSession.union_msgid_refs (
            chain,
            new uint64[] { MailSession.hash_message_id_raw (content.message_id) }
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
            this.toast_overlay.add_toast (new Adw.Toast (_("Evolution Data Server is unavailable.")) {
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
            this.toast_overlay.add_toast (new Adw.Toast (_("Evolution Data Server is unavailable.")) {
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
            this.toast_overlay.add_toast (new Adw.Toast (_("Evolution Data Server is unavailable.")) {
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

    private void on_move () {
        if (is_thread_bulk () || selected_count () > 1)
            move_selected_messages.begin ();
        else
            move_open_message.begin ();
    }

    private void on_archive () {
        if (is_thread_bulk () || selected_count () > 1)
            archive_selected_messages.begin ();
        else
            archive_open_message.begin ();
    }

    private void on_delete () {
        if (is_thread_bulk () || selected_count () > 1)
            delete_selected_messages.begin ();
        else
            delete_open_message.begin ();
    }

    private void on_mark_unread () {
        if (selected_count () > 1)
            set_selected_seen.begin (false);
        else
            mark_open_unread.begin ();
    }

    private void on_mark_read () {
        if (selected_count () > 1)
            set_selected_seen.begin (true);
        else
            mark_open_read.begin ();
    }

    private void on_bookmark () {
        toggle_message_bookmark (this.open_message);
    }

    private void on_mark_important () {
        toggle_message_important (this.open_message);
    }

    private void toggle_message_important (Message? message) {
        if (message == null || message.is_placeholder || !is_gmail_account ())
            return;
        var one = new GenericArray<Message> ();
        one.add (message);
        set_messages_important.begin (one, !message.important);
    }

    private void toggle_message_bookmark (Message? message) {
        if (message == null || message.is_placeholder)
            return;
        var one = new GenericArray<Message> ();
        one.add (message);
        set_messages_flagged.begin (one, !message.flagged);
    }

    private async void set_messages_flagged (GenericArray<Message> messages, bool flagged) {
        var account = this.selected_account;
        if (this.mail_session == null || account == null)
            return;

        var changed = new GenericArray<Message> ();
        for (uint i = 0; i < messages.length; i++) {
            var message = messages[i];
            if (message.is_placeholder || message.flagged == flagged)
                continue;
            var folder = folder_for_message (message);
            if (folder == null || folder.is_virtual_view)
                continue;
            message.flagged = flagged;
            changed.add (message);
        }

        if (this.open_conversation != null)
            this.open_conversation.refresh ();
        var conversations = selected_conversations ();
        for (uint i = 0; i < conversations.length; i++)
            conversations[i].refresh ();

        if (!flagged && viewing_bookmarks () && this.open_conversation != null
            && this.open_message != null && !this.open_message.flagged) {
            var next = this.open_conversation.pick_flagged (this.open_message)
                ?? this.open_conversation.pick_flagged ();
            if (next != null && (next.uid != this.open_message.uid
                || (next.folder_full_name ?? "") != (this.open_message.folder_full_name ?? ""))) {
                this.open_message = next;
                this.open_message_uid = next.uid;
                fill_thread_list (this.open_conversation, next);
                load_message_body.begin (next);
            }
        }

        refresh_thread_rows ();
        update_message_actions ();
        var stay_in_bookmarks = viewing_bookmarks ();
        sync_bookmarks_folder ();
        if (stay_in_bookmarks && viewing_bookmarks () && selected_count () == 0) {
            this.open_content = null;
            this.open_message = null;
            this.open_message_uid = null;
            show_reader_empty ();
            set_message_actions_enabled (false);
        }

        if (changed.length == 0)
            return;

        var groups = group_messages_by_folder (changed);
        for (uint i = 0; i < groups.length; i++) {
            var folder = groups[i].folder;
            var uids = groups[i].uids;
            /* Local Camel flags + Letter RAM now; server push on sync-interval. */
            this.mail_session.set_uids_flagged.begin (
                account,
                folder,
                uids,
                flagged,
                (obj, res) => {
                    try {
                        this.mail_session.set_uids_flagged.end (res);
                    } catch (Error e) {
                        this.toast_overlay.add_toast (new Adw.Toast (e.message) {
                            timeout = 4,
                        });
                    }
                }
            );
            var cache = this.message_cache.get (message_cache_key (account, folder));
            if (cache != null)
                queue_header_list_cache_save (account, folder, cache);
        }

        if (is_gmail_account ()) {
            if (!flagged && this.selected_folder != null && this.selected_folder.kind == FolderKind.STARRED) {
                for (uint i = 0; i < changed.length; i++)
                    remove_message_from_list (changed[i].uid, changed[i].folder_full_name);
            }
        }
    }

    private async void set_messages_important (GenericArray<Message> messages, bool important) {
        var account = this.selected_account;
        if (this.mail_session == null || account == null || !is_gmail_account ())
            return;

        var destination = find_folder_kind (FolderKind.IMPORTANT);
        if (destination == null) {
            this.toast_overlay.add_toast (new Adw.Toast (_("No Important folder was found for this account.")) {
                timeout = 4,
            });
            return;
        }

        /* Prefer disk/RAM for Important — never block the UI on a server copy. */
        if (this.message_cache.get (message_cache_key (account, destination)) == null)
            yield hydrate_folder_headers (account, destination, this.idle_cancellable ?? new Cancellable ());

        var changed = new GenericArray<Message> ();
        for (uint i = 0; i < messages.length; i++) {
            var message = messages[i];
            if (message.is_placeholder || message.important == important)
                continue;
            var folder = folder_for_message (message);
            if (folder == null || folder.is_virtual_view)
                continue;
            message.important = important;
            changed.add (message);
        }

        if (this.open_conversation != null)
            this.open_conversation.refresh ();
        var conversations = selected_conversations ();
        for (uint i = 0; i < conversations.length; i++)
            conversations[i].refresh ();
        refresh_thread_rows ();
        update_message_actions ();

        var dest_key = message_cache_key (account, destination);
        var dest_cache = this.message_cache.get (dest_key);
        if (dest_cache == null) {
            dest_cache = new GenericArray<Message> ();
            this.message_cache.set (dest_key, dest_cache);
        }

        for (uint i = 0; i < changed.length; i++) {
            var message = changed[i];
            var folder = folder_for_message (message);
            if (folder == null)
                continue;

            if (important) {
                if (folder.kind == FolderKind.IMPORTANT)
                    continue;
                if (find_important_uid (message) == null)
                    dest_cache.add (message);
                var uids = new GenericArray<string> ();
                uids.add (message.uid);
                var copies = new GenericArray<Message> ();
                copies.add (message);
                this.mail_session.enqueue_copy_messages (account, folder, destination, uids, copies);
            } else {
                var uid = folder.kind == FolderKind.IMPORTANT
                    ? message.uid
                    : find_important_uid (message);
                if (uid == null)
                    continue;
                for (uint j = 0; j < dest_cache.length; j++) {
                    if (dest_cache[j].uid != uid
                        && !(message.msgid_hash != 0 && dest_cache[j].msgid_hash == message.msgid_hash))
                        continue;
                    dest_cache.remove_index (j);
                    break;
                }
                var uids = new GenericArray<string> ();
                uids.add (uid);
                this.mail_session.delete_uids.begin (account, destination, uids, null, (obj, res) => {
                    try {
                        this.mail_session.delete_uids.end (res);
                    } catch (Error e) {
                        debug ("Could not clear Important: %s", e.message);
                    }
                });
                if (this.selected_folder != null && this.selected_folder.kind == FolderKind.IMPORTANT)
                    remove_message_from_list (message.uid, message.folder_full_name);
            }

            var src_cache = this.message_cache.get (message_cache_key (account, folder));
            if (src_cache != null)
                queue_header_list_cache_save (account, folder, src_cache);
        }

        int total;
        int unread;
        message_counts (dest_cache, out total, out unread);
        apply_folder_counts_from_list (
            account, destination, total, unread, dest_cache.length
        );
        refresh_folder_badge (destination);
        queue_header_list_cache_save (account, destination, dest_cache);
        sync_important_markers ();
    }

    private string? find_important_uid (Message message) {
        var account = this.selected_account;
        var folder = find_folder_kind (FolderKind.IMPORTANT);
        if (account == null || folder == null)
            return null;
        var cached = this.message_cache.get (message_cache_key (account, folder));
        if (cached == null)
            return null;
        for (uint i = 0; i < cached.length; i++) {
            var item = cached[i];
            if (message.msgid_hash != 0 && item.msgid_hash == message.msgid_hash)
                return item.uid;
            if (item.uid == message.uid)
                return item.uid;
        }
        return null;
    }

    private void sync_important_markers () {
        var account = this.selected_account;
        if (account == null || !is_gmail_account ())
            return;

        var important = find_folder_kind (FolderKind.IMPORTANT);
        if (important == null)
            return;

        var hashes = new HashTable<string, uint8> (str_hash, str_equal);
        var cached = this.message_cache.get (message_cache_key (account, important));
        if (cached != null) {
            for (uint i = 0; i < cached.length; i++) {
                cached[i].important = true;
                if (cached[i].msgid_hash != 0)
                    hashes.set (cached[i].msgid_hash.to_string (), 1);
            }
        }

        var folders = folders_from_tree (false);
        for (uint i = 0; i < folders.length; i++) {
            var folder = folders[i];
            if (folder.kind == FolderKind.IMPORTANT)
                continue;
            var items = this.message_cache.get (message_cache_key (account, folder));
            if (items == null)
                continue;
            for (uint j = 0; j < items.length; j++) {
                var message = items[j];
                message.important = message.msgid_hash != 0
                    && hashes.contains (message.msgid_hash.to_string ());
            }
        }

        if (this.open_conversation != null)
            this.open_conversation.refresh ();
        refresh_thread_rows ();
        for (uint i = 0; i < this.message_store.get_n_items (); i++) {
            var conversation = this.message_store.get_item (i) as Conversation;
            conversation?.refresh ();
        }
    }

    private void refresh_thread_rows () {
        for (int i = 0; this.thread_list.get_row_at_index (i) != null; i++) {
            var row = this.thread_list.get_row_at_index (i) as ThreadRow;
            row?.update ();
        }
    }

    private void on_mark_spam () {
        mark_open_spam.begin (true);
    }

    private void on_print () {
        print_open_message.begin ();
    }

    private void on_zoom_in () {
        this.message_reader.zoom_in ();
    }

    private void on_zoom_out () {
        this.message_reader.zoom_out ();
    }

    private void on_zoom_reset () {
        this.message_reader.zoom_reset ();
    }

    private async void mark_open_unread () {
        yield set_open_seen (false);
    }

    private async void mark_open_read () {
        yield set_open_seen (true);
    }

    private async void set_open_seen (bool seen) {
        var account = this.selected_account;
        var message = this.open_message;
        var folder = folder_for_message (message);
        if (this.mail_session == null || account == null || folder == null || message == null)
            return;
        if (message.outgoing)
            return;
        if (message.seen == seen)
            return;

        cancel_mark_seen ();
        message.seen = seen;
        if (seen) {
            if (folder.unread > 0)
                folder.unread--;
        } else {
            folder.unread++;
        }
        this.open_conversation?.refresh ();
        refresh_folder_badge (folder);
        /* The seen button is the widget that activated this action. Updating
         * its enabled state here walks GTK's watcher list mid-click and
         * crashes. Refresh the buttons once the activation has returned. */
        schedule_message_action_refresh ();

        try {
            yield this.mail_session.set_message_seen (account, folder, message.uid, seen);
            refresh_folder_badge (folder);
        } catch (Error e) {
            message.seen = !seen;
            if (seen)
                folder.unread++;
            else if (folder.unread > 0)
                folder.unread--;
            this.open_conversation?.refresh ();
            refresh_folder_badge (folder);
            update_message_actions ();
            this.toast_overlay.add_toast (new Adw.Toast (e.message) {
                timeout = 4,
            });
        }
    }

    private async void mark_open_spam (bool spam) {
        var message = this.open_message;
        if (message == null || message.outgoing)
            return;

        var folder = folder_for_message (message);
        if (spam) {
            if (folder != null && folder.kind == FolderKind.JUNK)
                return;
            var junk = find_folder_kind (FolderKind.JUNK);
            if (junk == null) {
                this.toast_overlay.add_toast (new Adw.Toast (_("No Junk folder was found for this account.")) {
                    timeout = 4,
                });
                return;
            }
            transfer_open_message (junk);
        } else {
            if (folder == null || folder.kind != FolderKind.JUNK)
                return;
            var inbox = find_folder_kind (FolderKind.INBOX);
            if (inbox == null) {
                this.toast_overlay.add_toast (new Adw.Toast (_("No Inbox folder was found for this account.")) {
                    timeout = 4,
                });
                return;
            }
            transfer_open_message (inbox);
        }
    }

    private async void print_open_message () {
        if (this.open_message == null)
            return;
        if (this.open_content == null)
            yield load_message_body (this.open_message);
        if (this.open_content == null)
            return;
        this.message_reader.print (this);
    }

    private async void save_message_as_eml (Message message) {
        if (message.is_placeholder || is_outbox_message (message))
            return;
        var account = this.selected_account;
        var folder = folder_for_message (message);
        if (this.mail_session == null || account == null || folder == null || folder.is_virtual_view) {
            show_toast (_("Could not save this message."));
            return;
        }

        File? dest = null;
        try {
            dest = yield Utils.prompt_save_eml (this, message.subject);
        } catch (Error e) {
            if (!(e is IOError.CANCELLED))
                show_toast (e.message);
            return;
        }
        if (dest == null)
            return;

        try {
            yield this.mail_session.export_message_eml (account, folder, message.uid, dest);
            show_toast (_("Message saved."));
        } catch (Error e) {
            show_toast (e.message);
        }
    }

    private async void open_message_window (Message message) {
        var app = get_application () as Application;
        var account = this.selected_account;
        var folder = folder_for_message (message);
        if (app == null || this.mail_session == null || account == null || folder == null)
            return;

        MessageContent? content = this.open_content;
        if (content == null || content.uid != message.uid)
            content = this.mail_session.peek_body (account, folder, message.uid);
        if (content == null) {
            try {
                content = yield this.mail_session.load_message (account, folder, message.uid);
            } catch (Error e) {
                this.toast_overlay.add_toast (new Adw.Toast (e.message) {
                    timeout = 4,
                });
                return;
            }
        }

        var win = new MessageWindow (
            app,
            this.mail_session,
            app.accounts,
            account,
            folder,
            folders_from_tree (),
            message,
            content
        );
        win.folder_changed.connect (() => {
            var source = folder_for_message (message);
            if (this.selected_account != null && source != null)
                hide_message (this.selected_account, source, message.uid, !message.seen);
        });
        win.flags_changed.connect (() => {
            this.open_conversation?.refresh ();
            refresh_thread_rows ();
            update_message_actions ();
            sync_bookmarks_folder ();
        });
        win.present ();
    }

    private async void move_open_message () {
        var message = this.open_message;
        var folder = folder_for_message (message);
        if (message == null || folder == null)
            return;

        var destination = yield pick_folder (this, folders_from_tree (), folder, 1, this.selected_account);
        if (destination == null)
            return;

        transfer_open_message (destination);
    }

    private async void archive_open_message () {
        var message = this.open_message;
        var folder = folder_for_message (message);
        if (message == null || message.outgoing)
            return;
        if (folder != null && folder.is_archive_mailbox)
            return;

        var archive = find_archive_folder ();
        if (archive == null) {
            this.toast_overlay.add_toast (new Adw.Toast (_("No Archive folder was found for this account.")) {
                timeout = 4,
            });
            return;
        }

        transfer_open_message (archive, true);
    }

    private async void delete_open_message () {
        var account = this.selected_account;
        var message = this.open_message;
        var folder = folder_for_message (message);
        if (message == null)
            return;

        var outbox_id = outbox_id_from_message (message);
        if (outbox_id != null) {
            var app = get_application () as Application;
            app?.outbox?.delete_outbox_item (outbox_id);
            show_toast (_("Removed from Outbox"));
            sync_outbox_folder ();
            return;
        }

        if (this.mail_session == null || account == null || folder == null)
            return;

        var trash = find_folder_kind (FolderKind.TRASH);
        if (trash != null && folder.full_name != trash.full_name) {
            transfer_open_message (trash);
            return;
        }

        /* Already in Trash/Junk (or no Trash) — permanent delete. */
        if (!yield confirm_permanent_delete (1))
            return;

        var uid = message.uid;
        var unseen = !message.seen;
        hide_message (account, folder, uid, unseen);

        try {
            yield this.mail_session.delete_message (account, folder, uid, null);
            refresh_folder_badge (folder);
        } catch (Error e) {
            this.hidden_uids.remove (hide_key (account, folder, uid));
            this.toast_overlay.add_toast (new Adw.Toast (e.message) {
                timeout = 4,
            });
            refresh_open_folder.begin (true, false);
        }
    }

    private void transfer_open_message (Folder destination, bool archive_only = false) {
        var message = this.open_message;
        if (message == null)
            return;

        var messages = new GenericArray<Message> ();
        messages.add (message);
        transfer_messages (messages, destination, archive_only, this.open_conversation != null);
    }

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
        if (!row.is_selected ())
            this.thread_list.select_row (row);
        on_thread_row_selected (row);
        if (is_thread_bulk ())
            popup_bulk_message_menu (row, x, y);
        else
            popup_message_menu (row, x, y, conversation, message);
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
        if (this.camel_align_busy || this.startup_sync_active || this.scheduled_sync_active || this.folder_sync_active) {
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

    private async void update_folder_from_server (Folder folder) {
        if (folder.is_virtual_view || this.mail_session == null)
            return;
        var account = this.selected_account;
        if (account == null || account.kind == AccountKind.LOCAL || !account.has_mail)
            return;
        if (!network_is_available ())
            return;
        if (this.camel_align_busy || this.startup_sync_active || this.scheduled_sync_active || this.folder_sync_active)
            return;

        var prev_log = this.sync_log_name;
        this.sync_log_name = "update folder";
        push_background_status (_("Updating “%s”…").printf (folder.name));
        try {
            Utils.sync_log ("update folder “%s”".printf (folder.name));
            var ok = yield align_folder_headers (account, folder, true);
            if (!ok) {
                show_toast (_("Folder align stopped. Try Update Folder again when the network is stable."));
                return;
            }
            if (is_current_folder (folder)) {
                if (this.idle_cancellable == null)
                    this.idle_cancellable = new Cancellable ();
                yield prefetch_folder_bodies (account, folder, this.idle_cancellable, false);
            }
            Utils.sync_log ("update folder finished “%s”".printf (folder.name));
        } finally {
            this.sync_log_name = prev_log;
            pop_background_status ();
            if (!this.tearing_down)
                flush_parked_mail_check ();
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
            if (MailSession.error_text_means_missing (e.message)) {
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
        popover.popup ();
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

    private async void prompt_new_subfolder (Folder parent) {
        var account = this.selected_account;
        if (this.mail_session == null || account == null)
            return;

        var dialog = new Adw.AlertDialog (
            _("New Subfolder"),
            _("The folder will be created under “%s”.").printf (parent.name)
        );
        dialog.add_response ("cancel", _("Cancel"));
        dialog.add_response ("create", _("Create"));
        dialog.set_response_appearance ("create", Adw.ResponseAppearance.SUGGESTED);
        dialog.default_response = "create";
        dialog.close_response = "cancel";
        dialog.set_response_enabled ("create", false);

        var name_row = new Adw.EntryRow () {
            title = _("Name"),
        };
        name_row.notify["text"].connect (() => {
            dialog.set_response_enabled ("create", name_row.text.strip ().length > 0);
        });
        dialog.extra_child = name_row;

        var response = yield dialog.choose (this, null);
        if (response != "create")
            return;

        try {
            yield this.mail_session.create_mailbox_folder (account, parent, name_row.text);
            yield refresh_folder_tree_now ();
        } catch (Error e) {
            this.toast_overlay.add_toast (new Adw.Toast (e.message) {
                timeout = 5,
            });
        }
    }

    private async void prompt_rename_folder (Folder folder) {
        var account = this.selected_account;
        if (this.mail_session == null || account == null)
            return;

        var dialog = new Adw.AlertDialog (
            _("Rename Folder"),
            _("Choose a new name for “%s”.").printf (folder.name)
        );
        dialog.add_response ("cancel", _("Cancel"));
        dialog.add_response ("rename", _("Rename"));
        dialog.set_response_appearance ("rename", Adw.ResponseAppearance.SUGGESTED);
        dialog.default_response = "rename";
        dialog.close_response = "cancel";

        var name_row = new Adw.EntryRow () {
            title = _("Name"),
            text = folder.leaf_name,
        };
        name_row.notify["text"].connect (() => {
            var cleaned = name_row.text.strip ();
            dialog.set_response_enabled (
                "rename",
                cleaned.length > 0
                && !cleaned.contains ("/")
                && !cleaned.contains ("\\")
            );
        });
        dialog.extra_child = name_row;

        var response = yield dialog.choose (this, null);
        if (response != "rename")
            return;

        var cleaned = name_row.text.strip ();
        if (cleaned.length == 0 || cleaned.contains ("/") || cleaned.contains ("\\"))
            return;
        if (cleaned == folder.leaf_name)
            return;

        var parent = folder.parent_full_name;
        var dest = parent.length > 0 ? "%s/%s".printf (parent, cleaned) : cleaned;
        if (folder_path_taken (dest, folder)) {
            this.toast_overlay.add_toast (new Adw.Toast (
                _("A folder named “%s” already exists.").printf (cleaned)
            ) {
                timeout = 4,
            });
            return;
        }

        try {
            yield this.mail_session.rename_mailbox_folder (account, folder, dest);
            remap_folder_prefix (folder.full_name, dest);
            yield refresh_folder_tree_now ();
        } catch (Error e) {
            this.toast_overlay.add_toast (new Adw.Toast (e.message) {
                timeout = 5,
            });
        }
    }

    private bool folder_path_taken (string full_name, Folder except) {
        var folders = folders_from_tree (false);
        for (uint i = 0; i < folders.length; i++) {
            if (folders[i] == except)
                continue;
            if (folders[i].full_name == full_name)
                return true;
        }
        return false;
    }

    private void remap_folder_prefix (string old_full, string new_full) {
        if (old_full == new_full)
            return;

        var account = this.selected_account;
        var uid = account != null ? (account.source_uid ?? account.uid) : "";

        remap_path_table (this.message_cache, uid, old_full, new_full, (messages) => {
            for (uint i = 0; i < messages.length; i++) {
                var message = messages[i];
                var name = message.folder_full_name;
                if (name == null || (name != old_full && !name.has_prefix (old_full + "/")))
                    continue;
                message.folder_full_name = new_full + name.substring (old_full.length);
                var slash = message.folder_full_name.last_index_of_char ('/');
                message.folder_name = slash < 0
                    ? message.folder_full_name
                    : message.folder_full_name.substring (slash + 1);
            }
        });
        remap_flag_table (this.hidden_uids, uid, old_full, new_full);
        remap_flag_table (this.collapsed_folders, uid, old_full, new_full);
        persist_collapsed_folders ();

        if (this.selected_folder != null) {
            var name = this.selected_folder.full_name;
            if (name == old_full || name.has_prefix (old_full + "/")) {
                this.selected_folder.full_name = new_full + name.substring (old_full.length);
                if (name == old_full)
                    this.selected_folder.name = new_full.substring (new_full.last_index_of_char ('/') + 1);
            }
        }

        if (this.open_message != null) {
            var name = this.open_message.folder_full_name;
            if (name != null && (name == old_full || name.has_prefix (old_full + "/"))) {
                this.open_message.folder_full_name = new_full + name.substring (old_full.length);
                var slash = this.open_message.folder_full_name.last_index_of_char ('/');
                this.open_message.folder_name = slash < 0
                    ? this.open_message.folder_full_name
                    : this.open_message.folder_full_name.substring (slash + 1);
            }
        }
    }

    private void remap_path_table (
        HashTable<string, GenericArray<Message>> table,
        string uid,
        string old_full,
        string new_full,
        owned FolderCacheRewrite rewrite
    ) {
        var from = new GenericArray<string> ();
        var payloads = new GenericArray<GenericArray<Message>> ();
        table.foreach ((key, messages) => {
            var rewritten = rewrite_account_path_key (key, uid, old_full, new_full);
            if (rewritten == null || rewritten == key)
                return;
            from.add (key);
            payloads.add (messages);
            rewrite (messages);
        });
        for (uint i = 0; i < from.length; i++) {
            table.remove (from[i]);
            var rewritten = rewrite_account_path_key (from[i], uid, old_full, new_full);
            if (rewritten != null)
                table.set (rewritten, payloads[i]);
        }
    }

    private delegate void FolderCacheRewrite (GenericArray<Message> messages);

    private void remap_flag_table (
        HashTable<string, uint8> table,
        string uid,
        string old_full,
        string new_full
    ) {
        var from = new GenericArray<string> ();
        table.foreach ((key, value) => {
            var rewritten = rewrite_account_path_key (key, uid, old_full, new_full);
            if (rewritten != null && rewritten != key)
                from.add (key);
        });
        for (uint i = 0; i < from.length; i++) {
            var rewritten = rewrite_account_path_key (from[i], uid, old_full, new_full);
            table.remove (from[i]);
            if (rewritten != null)
                table.set (rewritten, 1);
        }
    }

    private static string? rewrite_account_path_key (
        string key,
        string uid,
        string old_full,
        string new_full
    ) {
        var prefix = uid + "\n";
        if (!key.has_prefix (prefix))
            return null;

        var rest = key.substring (prefix.length);
        var nl = rest.index_of_char ('\n');
        var folder_part = nl < 0 ? rest : rest.substring (0, nl);
        var tail = nl < 0 ? "" : rest.substring (nl);
        if (folder_part != old_full && !folder_part.has_prefix (old_full + "/"))
            return null;
        return prefix + new_full + folder_part.substring (old_full.length) + tail;
    }

    private async void confirm_trash_folder (Folder folder) {
        var account = this.selected_account;
        var trash = find_folder_kind (FolderKind.TRASH);
        if (this.mail_session == null || account == null)
            return;

        var nested = folder_has_visible_children (folder);
        var dialog = new Adw.AlertDialog (
            _("Move “%s” to Trash?").printf (folder.name),
            nested
                ? _("The folder and its subfolders will be moved to Trash. You can restore them from there.")
                : _("The folder will be moved to Trash. You can restore it from there.")
        );
        dialog.add_response ("cancel", _("Cancel"));
        dialog.add_response ("trash", _("Move to Trash"));
        dialog.set_response_appearance ("trash", Adw.ResponseAppearance.DESTRUCTIVE);
        dialog.default_response = "trash";
        dialog.close_response = "cancel";
        var trash_response = yield dialog.choose (this, null);
        if (trash_response != "trash")
            return;

        try {
            if (trash == null) {
                yield this.mail_session.delete_mailbox_folder (account, folder);
            } else {
                var dest = MailSession.unique_child_path (
                    trash.full_name,
                    folder.leaf_name,
                    folders_from_tree ()
                );
                yield this.mail_session.rename_mailbox_folder (account, folder, dest);
            }
            yield after_folder_removed (folder);
        } catch (Error e) {
            this.toast_overlay.add_toast (new Adw.Toast (e.message) {
                timeout = 5,
            });
        }
    }

    private async void restore_trashed_folder (Folder folder) {
        var account = this.selected_account;
        var trash = find_folder_kind (FolderKind.TRASH);
        if (this.mail_session == null || account == null || trash == null)
            return;

        var inbox = find_folder_kind (FolderKind.INBOX);
        var parent = inbox != null ? inbox.full_name : "";
        var dest = MailSession.unique_child_path (parent, folder.leaf_name, folders_from_tree ());
        try {
            yield this.mail_session.rename_mailbox_folder (account, folder, dest);
            yield refresh_folder_tree_now ();
        } catch (Error e) {
            this.toast_overlay.add_toast (new Adw.Toast (e.message) {
                timeout = 5,
            });
        }
    }

    private async void confirm_purge_folder (Folder folder) {
        var account = this.selected_account;
        if (this.mail_session == null || account == null)
            return;

        var dialog = new Adw.AlertDialog (
            _("Delete “%s” permanently?").printf (folder.name),
            _("This cannot be undone.")
        );
        dialog.add_response ("cancel", _("Cancel"));
        dialog.add_response ("delete", _("Delete Permanently"));
        dialog.set_response_appearance ("delete", Adw.ResponseAppearance.DESTRUCTIVE);
        dialog.default_response = "cancel";
        dialog.close_response = "cancel";
        var purge_response = yield dialog.choose (this, null);
        if (purge_response != "delete")
            return;

        try {
            yield this.mail_session.delete_mailbox_folder (account, folder);
            yield after_folder_removed (folder);
        } catch (Error e) {
            this.toast_overlay.add_toast (new Adw.Toast (e.message) {
                timeout = 5,
            });
        }
    }

    private async void after_folder_removed (Folder folder) {
        var selected = this.selected_folder;
        var lost = selected != null
            && (selected.full_name == folder.full_name || selected.is_inside (folder));
        yield refresh_folder_tree_now ();
        if (!lost)
            return;

        var inbox = find_folder_kind (FolderKind.INBOX);
        if (inbox != null) {
            for (int i = 0; this.folder_list.get_row_at_index (i) != null; i++) {
                var row = this.folder_list.get_row_at_index (i) as FolderRow;
                if (row == null || row.folder.full_name != inbox.full_name)
                    continue;
                this.folder_list.select_row (row);
                on_folder_activated (row);
                break;
            }
        }
    }

    private async void mark_folder_seen (Folder folder, bool seen) {
        var account = this.selected_account;
        if (this.mail_session == null || account == null)
            return;

        apply_folder_seen_locally (folder, seen);
        try {
            yield this.mail_session.set_folder_seen (account, folder, seen);
            refresh_folder_badge (folder);
        } catch (Error e) {
            this.toast_overlay.add_toast (new Adw.Toast (e.message) {
                timeout = 5,
            });
            yield refresh_open_folder (true, false);
        }
    }

    private void apply_folder_seen_locally (Folder folder, bool seen) {
        var account = this.selected_account;
        if (account == null)
            return;

        var cache = this.message_cache.get (message_cache_key (account, folder));
        if (cache != null) {
            for (uint i = 0; i < cache.length; i++)
                cache[i].seen = seen;
        }

        if (this.open_message != null) {
            var open_folder = folder_for_message (this.open_message);
            if (open_folder != null && open_folder.full_name == folder.full_name)
                this.open_message.seen = seen;
        }

        if (is_current_folder (folder)) {
            for (uint i = 0; i < this.message_store.n_items; i++) {
                var conversation = this.message_store.get_item (i) as Conversation;
                if (conversation == null)
                    continue;
                for (uint j = 0; j < conversation.messages.length; j++) {
                    if ((conversation.messages[j].folder_full_name ?? "") == folder.full_name)
                        conversation.messages[j].seen = seen;
                }
                conversation.refresh ();
            }
        }

        if (seen)
            folder.unread = 0;
        else if (folder.total > folder.unread)
            folder.unread = folder.total;
        refresh_folder_badge (folder);
        update_message_actions ();
    }

    private async void refresh_folder_tree_now () {
        var account = this.selected_account;
        if (this.mail_session == null || account == null)
            return;

        try {
            var folders = yield this.mail_session.list_folders (account, null, true);
            if (!is_current_account (account) || folders.length == 0)
                return;
            apply_folder_tree (folders);
            remember_folder_tree (account, folders);
        } catch (Error e) {
            this.toast_overlay.add_toast (new Adw.Toast (e.message) {
                timeout = 5,
            });
        }
    }

    private bool folder_has_visible_children (Folder folder) {
        var folders = folders_from_tree ();
        for (uint i = 0; i < folders.length; i++) {
            if (folders[i].is_inside (folder))
                return true;
        }
        return false;
    }

    private void on_refresh () {
        refresh_now_all ();
    }

    public void refresh_now () {
        refresh_now_all ();
    }

    private void refresh_now_all () {
        Utils.sync_log ("manual refresh");
        /* Same work as the sync timer, just now — no selected-folder Graph. */
        schedule_mail_check.begin (true);
    }

    private async void schedule_mail_check (bool force_tree) {
        this.calendar_view?.sync_with_mail ();
        var account = this.selected_account;
        if (this.mail_session == null || account == null || account.kind == AccountKind.LOCAL || !account.has_mail)
            return;

        reset_notification_sound_cycle ();
        if (this.startup_sync_active || this.scheduled_sync_active || this.folder_sync_active
            || this.folder_sync_pending_name != null || this.camel_align_busy) {
            /* letter-imap: a long header walk can stop on the last saved page
             * so the timer flushes and resumes. letter-graph until-done must
             * not be mid-cancelled (Regole: timer parks; F5 does not cancel
             * Graph) — cancelling Archive remapped the resume cursor onto the
             * scout-tip order and skipped the rest of the walk. */
            var open_folder = this.selected_folder;
            var aligning_open = open_folder != null
                && this.camel_align_full_name == open_folder.full_name;
            var letter_graph = account.backend_name == "letter-graph";
            if (this.camel_align_until_done && !this.camel_align_user_force
                && !this.send_in_progress && !aligning_open
                && this.camel_align_cancellable != null
                && !this.camel_align_cancellable.is_cancelled ()
                && !letter_graph) {
                Utils.sync_log (
                    "scheduled sync interrupts header sync “%s” — page checkpoint kept".printf (
                        this.camel_align_name ?? "?"
                    )
                );
                this.camel_align_cancellable.cancel ();
            } else if (letter_graph && this.camel_align_until_done
                && this.camel_align_busy) {
                Utils.sync_log (
                    "scheduled sync parked — graph until-done “%s” (no mid-cancel)".printf (
                        this.camel_align_name ?? "?"
                    )
                );
            }
            if (force_tree)
                this.mail_check_wanted = true;
            this.mail_check_parked_force_tree |= force_tree;
            if (!this.mail_check_parked) {
                this.mail_check_parked = true;
                var why = this.startup_sync_active
                    ? "startup sync"
                    : this.scheduled_sync_active
                        ? "scheduled sync"
                        : this.folder_sync_active || this.folder_sync_pending_name != null
                            ? "folder sync"
                            : "headers “%s”".printf (this.camel_align_name ?? "?");
                Utils.sync_log ("scheduled sync parked — %s".printf (why));
            }
            return;
        }

        this.scheduled_sync_active = true;
        this.sync_log_name = "scheduled sync";
        push_background_status (_("Checking folders…"));
        try {
            Utils.sync_log (force_tree ? "scheduled sync (F5)" : "scheduled sync (timer)");
            if (!yield refresh_sync_tree (account, this.idle_cancellable))
                return;
            if (this.tearing_down || !is_current_account (account))
                return;

            commit_pending_transfer_undo ();
            this.mail_session.unpark_heavy_transfers ();
            yield flush_pending_before_sync ();
            if (this.tearing_down || !is_current_account (account))
                return;
            if (this.mail_session.has_blocking_local_flushes ()) {
                Utils.sync_log ("scheduled sync step 2 still running — folders wait");
                Timeout.add_seconds (8, () => {
                    if (!this.tearing_down)
                        schedule_mail_check.begin (false);
                    return Source.REMOVE;
                });
                return;
            }

            string phase;
            uint index;
            if (load_sync_cursor (account, out phase, out index)) {
                Utils.sync_log (
                    "scheduled sync step 3 — resume startup (%s at %u), no full pass".printf (
                        phase,
                        index
                    )
                );
                if (!yield run_sync_walk (
                        account,
                        this.idle_cancellable,
                        sync_folder_order (true),
                        true
                    ))
                    return;
                Utils.sync_log ("scheduled sync finished");
                return;
            }

            Utils.sync_log ("scheduled sync step 4 — all folders");
            if (!yield run_sync_walk (account, this.idle_cancellable, scheduled_sync_order (), false))
                return;
            Utils.sync_log ("scheduled sync finished");
        } finally {
            this.scheduled_sync_active = false;
            this.sync_log_name = "startup sync";
            pop_background_status ();
            if (!this.tearing_down && !this.send_in_progress)
                flush_parked_mail_check ();
        }
    }

    private GenericArray<Folder> folders_from_tree (bool include_virtual = true) {
        var folders = new GenericArray<Folder> ();
        for (int i = 0; this.folder_list.get_row_at_index (i) != null; i++) {
            var row = this.folder_list.get_row_at_index (i) as FolderRow;
            if (row == null)
                continue;
            if (!include_virtual && row.folder.is_virtual_view)
                continue;
            folders.add (row.folder);
        }
        return folders;
    }

    private void refresh_folder_badge (Folder folder) {
        for (int i = 0; this.folder_list.get_row_at_index (i) != null; i++) {
            var row = this.folder_list.get_row_at_index (i) as FolderRow;
            if (row == null)
                continue;
            if (row.folder != folder && row.folder.full_name != folder.full_name)
                continue;

            if (row.folder != folder) {
                row.folder.unread = folder.unread;
                row.folder.total = folder.total;
            }
            row.update_unread ();
            break;
        }

        if (is_current_folder (folder) && this.search_text.length == 0) {
            this.conversation_title.subtitle = folder_counts_label (folder);
            apply_offline_heading ();
        }
    }

    private void apply_folder_tree (GenericArray<Folder> folders) {
        for (uint i = 0; i < folders.length; i++)
            MailSession.apply_folder_display_name (folders[i]);

        var current = folders_from_tree (false);
        var same = current.length == folders.length;
        if (same) {
            for (uint i = 0; i < folders.length; i++) {
                if (current[i].full_name != folders[i].full_name) {
                    same = false;
                    break;
                }
            }
        }

        if (same) {
            var account = this.selected_account;
            for (uint i = 0; i < folders.length; i++) {
                merge_folder_tree_counts (account, current[i], folders[i]);
                current[i].name = folders[i].name;
                current[i].indent = folders[i].indent;
                current[i].flags = folders[i].flags;
                current[i].watch_new_mail = folders[i].watch_new_mail;
                var row = this.folder_list.get_row_at_index ((int) i) as FolderRow;
                row?.refresh_name ();
                refresh_folder_badge (current[i]);
            }
            sync_bookmarks_folder ();
            sync_outbox_folder ();
            refresh_folder_expanders ();
            apply_folder_collapse ();
            return;
        }

        var selected_name = this.selected_folder != null ? this.selected_folder.full_name : null;
        var account = this.selected_account;
        this.folder_list.remove_all ();
        for (uint i = 0; i < folders.length; i++) {
            var folder = folders[i];
            merge_folder_tree_counts (account, folder, folder);
            append_folder_row (folder);
        }

        sync_bookmarks_folder ();
        sync_outbox_folder ();
        refresh_folder_expanders ();
        expand_ancestors_of (selected_name);
        apply_folder_collapse ();

        if (selected_name == null)
            return;

        for (int i = 0; this.folder_list.get_row_at_index (i) != null; i++) {
            var row = this.folder_list.get_row_at_index (i) as FolderRow;
            if (row == null || row.folder.full_name != selected_name)
                continue;

            this.selected_folder = row.folder;
            if (is_searching)
                break;

            this.folder_list.select_row (row);
            this.conversation_title.title = row.folder.name;
            this.conversation_title.subtitle = folder_counts_label (row.folder);
            apply_offline_heading ();
            break;
        }
        watch_new_mail_folders.begin ();
    }

    private async void refresh_open_folder (bool quiet, bool from_server = true) {
        var account = this.selected_account;
        var folder = this.selected_folder;
        if (this.mail_session == null || account == null || folder == null)
            return;
        if (this.search_text.length > 0)
            return;
        if (folder.is_local_outbox) {
            show_outbox_messages ();
            return;
        }
        if (folder.is_bookmarks_view) {
            show_bookmarked_messages ();
            return;
        }

        if (from_server) {
            /* Selected-folder Graph is Update Folder / tip / startup only. */
            return;
        }

        if (quiet && this.conversation_sync_spinner.visible)
            return;

        try {
            var cached = this.message_cache.get (message_cache_key (account, folder));
            var messages = yield this.mail_session.list_messages (
                account,
                folder,
                false,
                null,
                true,
                cached
            );
            if (!is_current_folder (folder))
                return;

            display_messages (account, folder, messages);
            refresh_folder_badge (folder);
        } catch (Error e) {
            if (!quiet && !(e is IOError.CANCELLED)) {
                this.toast_overlay.add_toast (new Adw.Toast (e.message) {
                    timeout = 4,
                });
            }
        }
    }

    private bool on_close_request () {
        var app = get_application () as Application;
        if (app != null && !app.shutting_down) {
            app.request_quit.begin ();
            return true;
        }

        persist_window_state ();
        teardown_on_close ();
        return false;
    }

    private void persist_window_state () {
        this.settings.set_int ("window-width", get_width ().clamp (WINDOW_MIN_WIDTH, 4000));
        this.settings.set_int ("window-height", get_height ().clamp (WINDOW_MIN_HEIGHT, 4000));
        this.settings.set_boolean ("window-maximized", maximized);
        if (ACCOUNT_LIST_PANE_ENABLED)
            this.settings.set_boolean ("show-folder-sidebar", this.sidebar_button.active);
        this.settings.set_int ("folder-pane-width", FOLDER_PANE_MAX);
        this.settings.set_int ("message-pane-width", this.message_pane_preferred.clamp (MESSAGE_PANE_MIN, MESSAGE_PANE_MAX));
    }

    private void teardown_on_close () {
        if (this.tearing_down)
            return;
        this.tearing_down = true;

        commit_pending_transfer_undo ();
        flush_header_list_cache_saves_now ();
        /* After prepare_quit: clear if empty, otherwise rewrite the true leftover. */
        this.mail_session?.persist_mutation_registry_now ();
        this.mail_session?.flush_prefetch_progress ();

        cancel_folder_pane_hide ();
        if (this.folder_pane_width_idle != 0) {
            Source.remove (this.folder_pane_width_idle);
            this.folder_pane_width_idle = 0;
        }
        if (this.sync_source != 0) {
            Source.remove (this.sync_source);
            this.sync_source = 0;
        }
        if (this.search_source != 0) {
            Source.remove (this.search_source);
            this.search_source = 0;
        }
        this.search_generation++;
        this.display_messages_generation++;
        cancel_mark_seen ();
        if (this.conversation_index_source != 0) {
            Source.remove (this.conversation_index_source);
            this.conversation_index_source = 0;
        }
        if (this.open_reader_source != 0) {
            Source.remove (this.open_reader_source);
            this.open_reader_source = 0;
        }
        if (this.message_action_refresh_source != 0) {
            Source.remove (this.message_action_refresh_source);
            this.message_action_refresh_source = 0;
        }
        this.idle_cancellable?.cancel ();
        this.folder_sync_pending_name = null;
        this.folder_sync_serial++;
        this.mail_check_parked = false;
        this.mail_check_parked_force_tree = false;
        this.mail_check_wanted = false;
        /* Quit is the only remaining mid-refresh cancel path. Prefer finishing
         * the FORCE budget when possible; tearing down must still release Camel. */
        if (this.camel_align_busy) {
            Utils.sync_log_detail (
                "quit: cancelling in-flight camel align “%s” (may leave Camel summary partial)".printf (
                    this.camel_align_name ?? "?"
                )
            );
        }
        this.camel_align_cancellable?.cancel ();
        end_camel_align_slice ();

        this.restoring_selection = true;
        this.message_list.factory = null;
        this.message_list.model = null;
        this.message_store.remove_all ();

        if (this.mail_session != null) {
            this.mail_session.folder_changed.disconnect (on_camel_folder_changed);
            this.mail_session.send_starting.disconnect (on_send_starting);
            this.mail_session.send_finished.disconnect (on_send_finished);
            this.mail_session.message_sent.disconnect (on_message_sent);
            this.mail_session.draft_saved.disconnect (on_draft_saved);
            this.mail_session.draft_removed.disconnect (on_draft_removed);
            this.mail_session.transfer_failed.disconnect (on_transfer_failed);
        }
    }
}

/* Pinned account root for the Move dialog — expand/collapse the folder tree. */
private class Mail.FolderPickAccountHeader : Gtk.Box {
    public signal void toggled ();

    private Gtk.Image expander;
    private bool _expanded = true;

    public bool expanded {
        get { return this._expanded; }
        set {
            if (this._expanded == value)
                return;
            this._expanded = value;
            sync_expander ();
            toggled ();
        }
    }

    public FolderPickAccountHeader (Account account) {
        Object (orientation: Gtk.Orientation.HORIZONTAL, spacing: 8);
        add_css_class ("folder-pick-account");
        hexpand = true;
        valign = Gtk.Align.CENTER;

        this.expander = new Gtk.Image.from_icon_name (Utils.icon ("pan-down-symbolic")) {
            pixel_size = 16,
            valign = Gtk.Align.CENTER,
        };
        this.expander.add_css_class ("folder-expander");
        this.expander.add_css_class ("dim-label");
        append (this.expander);

        var icon = new Gtk.Image.from_icon_name (Utils.icon ("avatar-default-symbolic"));
        icon.add_css_class ("folder-icon");
        append (icon);

        var label = new Gtk.Label (account.email ?? account.display_name) {
            hexpand = true,
            xalign = 0,
            ellipsize = Pango.EllipsizeMode.END,
            use_markup = false,
        };
        label.add_css_class ("folder-name");
        append (label);

        var click = new Gtk.GestureClick ();
        click.pressed.connect (() => {
            this.expanded = !this.expanded;
        });
        add_controller (click);
        sync_expander ();
    }

    private void sync_expander () {
        this.expander.icon_name = this._expanded ? Utils.icon ("pan-down-symbolic") : Utils.icon ("pan-end-symbolic");
        this.expander.tooltip_text = this._expanded ? _("Collapse") : _("Expand");
        this.tooltip_text = this.expander.tooltip_text;
    }
}

/* Same expander + indent model as the sidebar FolderRow. */
private class Mail.FolderPickRow : Gtk.ListBoxRow {
    public Folder mail_folder { get; construct; }
    public signal void expander_toggled ();

    private Gtk.Image expander;
    private Gtk.Box row_box;
    private Gtk.Label path_label;
    private bool searching;

    public FolderPickRow (Folder folder) {
        Object (mail_folder: folder);
    }

    construct {
        /* Click selects; Enter / double-click activates Move when writable. */
        this.activatable = this.mail_folder.can_accept_messages;
        this.selectable = this.mail_folder.can_accept_messages;
        add_css_class ("folder-pick-row");
        if (!this.mail_folder.can_accept_messages)
            add_css_class ("folder-pick-disabled");

        this.row_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8) {
            hexpand = true,
            valign = Gtk.Align.CENTER,
        };

        this.expander = new Gtk.Image.from_icon_name (Utils.icon ("pan-end-symbolic")) {
            pixel_size = 16,
            valign = Gtk.Align.CENTER,
        };
        this.expander.add_css_class ("folder-expander");
        this.expander.add_css_class ("dim-label");
        var expander_click = new Gtk.GestureClick ();
        expander_click.set_propagation_phase (Gtk.PropagationPhase.CAPTURE);
        expander_click.pressed.connect (on_expander_pressed);
        this.expander.add_controller (expander_click);
        this.row_box.append (this.expander);

        var icon = new Gtk.Image.from_icon_name (this.mail_folder.icon_name);
        icon.add_css_class ("folder-icon");
        this.row_box.append (icon);

        var text = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
            hexpand = true,
            valign = Gtk.Align.CENTER,
        };
        var label = new Gtk.Label (this.mail_folder.name) {
            hexpand = true,
            xalign = 0,
            ellipsize = Pango.EllipsizeMode.END,
            use_markup = false,
        };
        label.add_css_class ("folder-name");
        text.append (label);

        this.path_label = new Gtk.Label (parent_path_label (this.mail_folder)) {
            hexpand = true,
            xalign = 0,
            ellipsize = Pango.EllipsizeMode.MIDDLE,
            use_markup = false,
            visible = false,
        };
        this.path_label.add_css_class ("folder-pick-path");
        this.path_label.add_css_class ("dim-label");
        text.append (this.path_label);
        this.row_box.append (text);

        this.child = this.row_box;
        apply_tree_indent ();
        this.tooltip_text = this.mail_folder.can_accept_messages
            ? this.mail_folder.full_name
            : _("This folder cannot receive messages.");
        update_expander (this.mail_folder.has_children, true);
    }

    public void set_searching (bool searching) {
        if (this.searching == searching)
            return;
        this.searching = searching;
        var path = parent_path_label (this.mail_folder);
        this.path_label.label = path ?? "";
        this.path_label.visible = searching && path != null && path.length > 0;
        /* Flat list while filtering — the path subtitle carries hierarchy. */
        this.expander.visible = !searching;
        apply_tree_indent ();
    }

    private void apply_tree_indent () {
        this.row_box.margin_start = (!this.searching && this.mail_folder.indent > 0)
            ? (int) this.mail_folder.indent * 16
            : 0;
    }

    private static string? parent_path_label (Folder folder) {
        var full = folder.full_name ?? "";
        var name = folder.name ?? "";
        if (full.length == 0 || full == name)
            return null;
        var slash = full.last_index_of_char ('/');
        if (slash > 0)
            return full.substring (0, slash).replace ("/", " › ");
        return full;
    }

    private void on_expander_pressed (Gtk.GestureClick click, int n_press, double x, double y) {
        if (!this.mail_folder.has_children)
            return;
        expander_toggled ();
        click.set_state (Gtk.EventSequenceState.CLAIMED);
    }

    public void update_expander (bool has_children, bool expanded) {
        this.mail_folder.has_children = has_children;
        this.expander.opacity = has_children ? 1 : 0;
        this.expander.can_target = has_children;
        this.expander.icon_name = expanded ? Utils.icon ("pan-down-symbolic") : Utils.icon ("pan-end-symbolic");
        this.expander.tooltip_text = has_children
            ? (expanded ? _("Collapse") : _("Expand"))
            : null;
    }
}

private class Mail.FolderMessageGroup {
    public Folder folder;
    public GenericArray<Message> messages;
    public GenericArray<string> uids;
}

private class Mail.TransferUndoItem {
    public Message message;
    public Folder from;
    public string uid;
    public string? folder_full_name;
    public string folder_name;
    public bool outgoing;
    public bool local_only;
}

private class Mail.PendingTransferUndo {
    public Account account;
    public Folder destination;
    public GenericArray<FolderMessageGroup> groups;
    public GenericArray<TransferUndoItem> items;
    public Adw.Toast? toast;
    public bool resolved;
}

public class Mail.MessageDragPaintable : Object, Gdk.Paintable {
    private Gdk.Texture texture;
    private int logical_width;
    private int logical_height;

    public MessageDragPaintable (Gdk.Texture texture, int logical_width, int logical_height) {
        this.texture = texture;
        this.logical_width = logical_width;
        this.logical_height = logical_height;
    }

    public void snapshot (Gdk.Snapshot snapshot, double width, double height) {
        var gtk = snapshot as Gtk.Snapshot;
        if (gtk == null)
            return;
        var bounds = Graphene.Rect ();
        bounds.init (0, 0, (float) width, (float) height);
        gtk.append_texture (this.texture, bounds);
    }

    public int get_intrinsic_width () {
        return this.logical_width;
    }

    public int get_intrinsic_height () {
        return this.logical_height;
    }
}

/* Wraps the list + reader Gtk.Paned (final in GTK4). The list width is
 * decided in size_allocate from the real width of this allocation, so window
 * resizes never lag a frame behind or depend on a guessed window width.
 * Plain Gtk.Widget on purpose: widgets with a layout manager (Adw.Bin) never
 * get their size_allocate vfunc called. */
public class Mail.ListReaderSplit : Gtk.Widget {
    private Gtk.Widget? _child;

    public Gtk.Widget? child {
        get { return this._child; }
        set {
            if (this._child == value)
                return;
            if (this._child != null)
                this._child.unparent ();
            this._child = value;
            if (this._child != null)
                this._child.set_parent (this);
        }
    }

    /* True while GTK lays the split out: position changes are not user drags. */
    public bool allocating;

    /* Start-child size for this allocation, or -1 to keep the position. */
    public signal int list_width_for (int size);

    public override void dispose () {
        this.child = null;
        base.dispose ();
    }

    public override Gtk.SizeRequestMode get_request_mode () {
        return this._child != null
            ? this._child.get_request_mode ()
            : Gtk.SizeRequestMode.CONSTANT_SIZE;
    }

    public override void compute_expand_internal (out bool hexpand_p, out bool vexpand_p) {
        hexpand_p = this._child != null && this._child.visible
            && this._child.compute_expand (Gtk.Orientation.HORIZONTAL);
        vexpand_p = this._child != null && this._child.visible
            && this._child.compute_expand (Gtk.Orientation.VERTICAL);
    }

    public override void measure (Gtk.Orientation orientation, int for_size,
                                  out int minimum, out int natural,
                                  out int minimum_baseline, out int natural_baseline) {
        minimum = 0;
        natural = 0;
        minimum_baseline = -1;
        natural_baseline = -1;
        if (this._child != null && this._child.visible)
            this._child.measure (orientation, for_size, out minimum, out natural,
                                 out minimum_baseline, out natural_baseline);
    }

    public override void size_allocate (int width, int height, int baseline) {
        if (this._child == null || !this._child.visible)
            return;
        var paned = this._child as Gtk.Paned;
        this.allocating = true;
        if (paned != null) {
            var size = paned.orientation == Gtk.Orientation.HORIZONTAL ? width : height;
            var target = list_width_for (size);
            if (target >= 0 && target != paned.position)
                paned.position = target;
        }
        this._child.allocate (width, height, baseline, null);
        this.allocating = false;
    }
}
