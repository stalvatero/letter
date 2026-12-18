[GtkTemplate (ui = "/io/github/stalvatero/Letter/window.ui")]
public partial class Mail.Window : Adw.ApplicationWindow {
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
    /* Opening a message asked a long Camel/IMAP header walk to stop at the
     * last saved page; the walk resumes once the reader has settled. */
    private bool sync_yielded_for_open;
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
        this.message_reader.invitation_review.connect ((invitation, who) => {
            if (this.selected_account != null)
                review_invitation_time (this.selected_account, invitation, who);
        });
        this.message_reader.invitation_shown.connect ((invitation) => {
            var known = InvitationStatus.ACCEPTED;
            if (this.selected_account != null
                && known_invitation_answer (this.selected_account, invitation, out known))
                this.message_reader.show_invitation_answer (known);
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

    /* A calendar reminder was clicked. */
    public void show_calendar () {
        show_shell_mode ("calendar");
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

    /* Window buttons are the header bars' own (Adw.HeaderBar title buttons):
     * GTK places, spaces and orders them from gtk-decoration-layout, the
     * same on every view. The views fit the window minimum through
     * breakpoints, so the bar that carries them is never clipped. */
    private void install_window_controls () {
        place_main_menu (this.shell_stack.visible_child_name ?? "mail");
        reserve_window_controls ();
    }

    /* Only the leftmost bar of the visible view shows start buttons and only
     * the rightmost shows end buttons; Contacts and Calendar pick theirs. */
    private void reserve_window_controls () {
        Adw.HeaderBar[] mail_headers = {
            this.account_header,
            this.folder_header,
            this.list_header,
            this.reader_header,
            this.conversation_header,
        };
        foreach (var header in mail_headers) {
            header.margin_start = 0;
            header.margin_end = 0;
            header.show_start_title_buttons = false;
            header.show_end_title_buttons = false;
        }
        var left = leftmost_chrome_header ();
        if (left != null)
            left.show_start_title_buttons = true;
        var right = rightmost_chrome_header ();
        if (right != null)
            right.show_end_title_buttons = true;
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
        var header = this.reading_pane_split ? this.reader_header : this.conversation_header;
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
        /* Letter accounts used only for calendars or contacts stay out of
         * the mail list. */
        for (uint i = 0; i < accounts.length; i++) {
            if (accounts[i].has_mail || !accounts[i].is_letter_identity)
                this.account_list.append (new AccountRow (accounts[i]));
        }

        fill_account_rail ();
        this.contacts_view?.set_accounts (accounts);
        this.calendar_view?.set_accounts (accounts);
        var letter_accounts = store_has_letter_services (store);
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

    /* Microsoft mailboxes answer invitations through Outlook's calendar
     * copy (the calendar's journal), not through Evolution. */
    public bool answer_invitation_in_calendar (Account account, Invitation invitation, InvitationStatus status) {
        if (this.calendar_view == null || !this.calendar_view.answers_invitations (account))
            return false;
        string response;
        switch (status) {
        case InvitationStatus.ACCEPTED:
            response = "accepted";
            break;
        case InvitationStatus.TENTATIVE:
            response = "tentativelyAccepted";
            break;
        default:
            response = "declined";
            break;
        }
        this.calendar_view.answer_invitation (account, invitation.graph_event_id, invitation.uid, response, invitation.ics);
        return true;
    }

    /* "Review the time" on an answer proposing another time. */
    public void review_invitation_time (Account account, Invitation invitation, string who) {
        if (this.calendar_view == null)
            return;
        show_calendar ();
        if (!this.calendar_view.review_proposal (account, invitation, who))
            show_toast (_("This meeting is not in the calendar Letter has loaded."));
    }

    /* What Outlook's calendar already says about a mailed invitation. */
    public bool known_invitation_answer (Account account, Invitation invitation, out InvitationStatus status) {
        status = InvitationStatus.ACCEPTED;
        if (this.calendar_view == null || invitation.kind != InvitationKind.REQUEST
            || !this.calendar_view.answers_invitations (account))
            return false;
        switch (this.calendar_view.invitation_answer (account, invitation.graph_event_id, invitation.uid)) {
        case "accepted":
            return true;
        case "tentativelyAccepted":
            status = InvitationStatus.TENTATIVE;
            return true;
        case "declined":
            status = InvitationStatus.DECLINED;
            return true;
        default:
            return false;
        }
    }

    /** A toast that stays until dismissed; the caller updates its title. */
    /* Accounts just switched to Letter's engine: their first header walk
     * can take minutes on a big mailbox, with nothing on screen meanwhile. */
    private Adw.Toast? first_mail_toast;
    private GenericSet<string>? first_mail_waiting;

    public void wait_for_first_mail (GenericArray<string> account_ids) {
        if (account_ids.length == 0)
            return;
        this.first_mail_waiting = new GenericSet<string> (str_hash, str_equal);
        for (uint i = 0; i < account_ids.length; i++)
            this.first_mail_waiting.add (account_ids[i]);
        this.first_mail_toast?.dismiss ();
        this.first_mail_toast = show_lasting_toast (
            _("Aligning the local cache with the server. Mail appears in a few minutes…"));
        var toast = this.first_mail_toast;
        Timeout.add_seconds (15 * 60, () => {
            if (this.first_mail_toast == toast)
                first_mail_done ();
            return Source.REMOVE;
        });
    }

    private void first_mail_seen (Account account) {
        if (this.first_mail_waiting == null)
            return;
        if (account.uid != null)
            this.first_mail_waiting.remove (account.uid);
        if (account.source_uid != null)
            this.first_mail_waiting.remove (account.source_uid);
        if (this.first_mail_waiting.length == 0)
            first_mail_done ();
    }

    private void first_mail_done () {
        this.first_mail_waiting = null;
        this.first_mail_toast?.dismiss ();
        this.first_mail_toast = null;
    }

    public Adw.Toast show_lasting_toast (string message) {
        var toast = new Adw.Toast (Markup.escape_text (message)) { timeout = 0 };
        this.toast_overlay.add_toast (toast);
        return toast;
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
    public RoutingMailBackend? routing_backend {
        get { return this.mail_session as RoutingMailBackend; }
    }

    /** Changes still queued for Camel go out before accounts leave it. */
    public async bool flush_before_engine_switch () {
        if (this.mail_session == null || !this.mail_session.has_pending_local_flushes ())
            return true;
        yield this.mail_session.flush_pending_local_changes_with_timeout (30);
        return !this.mail_session.has_pending_local_flushes ();
    }

    /* A service turned off for an account: Letter's copy of its calendars
     * or contacts goes (mail: Application wipes the library). */
    public void forget_account_service (string account_id, AccountService service) {
        if (service == AccountService.CALENDAR)
            this.calendar_view?.forget_account (account_id);
        else if (service == AccountService.CONTACTS)
            this.contacts_view?.forget_account (account_id);
    }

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
        set_rail_mode_icon (this.calendar_mode_button, "x-office-calendar-symbolic");
        set_rail_mode_icon (this.contacts_mode_button, "x-office-address-book-symbolic");
    }

    /* Keep the blueprint's sized Gtk.Image: icon_name on the button would
     * replace it with a 16 px one, smaller than the 28 px account icons. */
    private static void set_rail_mode_icon (Gtk.Button button, string name) {
        var image = button.child as Gtk.Image;
        if (image != null)
            image.icon_name = Utils.icon (name);
        else
            button.icon_name = Utils.icon (name);
    }

    private void ensure_mail_backend (AccountStore store) {
        if (this.mail_session != null || !store_has_letter_engine (store))
            return;
        this.mail_session = MailBackend.open_for_store ();
        message ("Window: Letter mail engine (IMAP / Microsoft Graph)");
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

    /* A calendar reminder: View opens the event, Snooze asks when again. */
    public void handle_event_notification (string kind, string token) {
        present ();
        show_shell_mode ("calendar");
        this.calendar_view?.reminder_action (kind, token);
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

    /* Calendars and contacts views: some Letter account syncs anything. */
    private static bool store_has_letter_services (AccountStore store) {
        for (uint i = 0; i < store.items.get_n_items (); i++) {
            var account = store.items.get_item (i) as Account;
            if (account == null || !Account.is_letter_engine_backend (account.backend_name))
                continue;
            if (account.has_mail || account.has_calendar || account.has_contacts)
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
