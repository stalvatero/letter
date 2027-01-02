/**
 * Calendar workspace. Local calendars live on disk. Remote calendars belong
 * to Letter accounts (Microsoft Graph; Google through Online Accounts, read
 * only for now) and are cached on disk.
 */
public class Mail.CalendarView : Adw.Bin {
    private const int HOUR_PX = 64;
    private const int GUTTER_PX = 56;
    private const string[] PALETTE = {
        "#3584e4", "#33d17a", "#e66100", "#9141ac", "#e01b24", "#1c71d8", "#c64600", "#613583"
    };

    private enum Span {
        MONTH,
        WEEK,
        AGENDA
    }

    internal class CalRef : Object {
        public string key = "";
        public string name = "";
        public string section = "";
        public bool local;
        public bool editable = true;
        public bool is_default;
        public bool own = true;
        public string account_id = "";
        public string color = "#3584e4";
        public bool visible = true;
    }

    internal class CalChoice : Object {
        public string key = "";
        public string name = "";
        public string calendar_name = "";
        public string section = "";
        public string color = "#3584e4";
    }

    private class RemoteCalendar : Object {
        public string key = "";
        public string account_id = "";
        public string calendar_id = "";
        public string name = "";
        public string section = "";
        public string color = "#0078d4";
        public bool can_edit = true;
        public bool is_default;
        public bool own = true;
    }

    private class RemoteMailbox : Object {
        public string id = "";
        public string name = "";
        public IdentityAccount identity;
        /* "graph" or "google": also the calendar key prefix. */
        public string provider = "graph";
    }

    private class AgendaMark : Object {
        public Gtk.Widget row;
        public DateTime day;
    }

    private class TimedPlacement : Object {
        public EventItem event;
        public int lane;
        public int lanes;
        public int y;
        public int height;
    }

    internal class EventItem : Object {
        public string id = "";
        public string calendar_key = "";
        public string title = "";
        public DateTime start;
        public DateTime end;
        public bool all_day;
        public string location = "";
        public string notes = "";
        public bool read_only;
        /* EventKind id, "" for none. */
        public string kind = "";
        /* Minutes before the start, -1 none. */
        public int reminder = -1;
        /* Graph showAs value; local events use the same words. */
        public string show_as = "busy";
        /* How the series repeats; null for a single event. */
        public Recurrence? recurrence;
        /* Occurrence of a series: the series id (Graph master, or the
         * local event that repeats) and where the series starts. */
        public string series_id = "";
        public int64 series_start;
        public int64 series_end;
        /* Local occurrence: the event that repeats. */
        public EventItem? master;
        /* Meeting (Microsoft): invitees as a compact JSON list, organiser,
         * whether the mailbox owner organises it, and their own answer. */
        public string attendees = "";
        public string organizer = "";
        public bool is_organizer = true;
        public string my_response = "";
        /* iCalendar UID (the series' for an occurrence): links mailed invitations. */
        public string ical_uid = "";
        /* Local events: rich notes (data: pictures) and files on disk.
         * Microsoft events load theirs when the editor opens. */
        public string notes_html = "";
        public GenericArray<EventFileItem> files = new GenericArray<EventFileItem> ();

        public bool in_series { get { return this.series_id.length > 0; } }

        /* One occurrence of a local repeating event. */
        public EventItem occurrence_at (DateTime when) {
            var length = this.end.difference (this.start);
            return new EventItem () {
                id = this.id,
                calendar_key = this.calendar_key,
                title = this.title,
                start = when,
                end = when.add (length),
                all_day = this.all_day,
                location = this.location,
                notes = this.notes,
                notes_html = this.notes_html,
                files = this.files,
                read_only = this.read_only,
                kind = this.kind,
                reminder = this.reminder,
                show_as = this.show_as,
                recurrence = this.recurrence,
                series_id = this.id,
                series_start = this.start.to_unix (),
                series_end = this.end.to_unix (),
                master = this,
            };
        }
    }

    private class LocalCalendar : Object {
        public string id = "";
        public string name = "";
        public string color = "#3584e4";
        public GenericArray<EventItem> events = new GenericArray<EventItem> ();
    }

    /* Panel width range (Adw sizes it as fraction × width inside it). */
    private const int SIDEBAR_MIN_PX = 280;
    private const int SIDEBAR_MAX_PX = 320;
    /* Below this width (right of the rail) the panel floats over the
     * calendar instead of sitting beside it. Measured: panel 280 px
     * (SIDEBAR_MIN_PX; the mini calendar needs 261) + main bar 599 px min
     * (window controls reserve included) = 879. */
    private const double SIDEBAR_COLLAPSE_SP = 900;
    /* Below this, "New event" keeps only its icon (bar 639 → 563 px). The
     * window minimum leaves 752 px here; this guards large text scales. */
    private const double COMPACT_BAR_SP = 680;

    private Adw.HeaderBar header;
    private Adw.HeaderBar side_header;
    private Gtk.SizeGroup header_sizes;
    private Gtk.Button create_button;
    private Gtk.ToggleButton month_button;
    private Gtk.ToggleButton week_button;
    private Gtk.ToggleButton agenda_button;
    private Gtk.ToggleButton search_toggle;
    private Gtk.SearchBar search_bar;
    private Gtk.Label title_label;
    private Gtk.Box range_nav;
    private Gtk.Button sidebar_toggle;
    private Adw.ToolbarView side_pane;
    /* Calendars panel. libadwaita collapses it to an overlay below
     * SIDEBAR_COLLAPSE_SP, so the bar never runs past the window edge. */
    private Adw.OverlaySplitView split_view;
    private Gtk.Box new_label_box;
    private Gtk.ScrolledWindow? agenda_scroll;
    private Gtk.Widget? agenda_content;
    private GenericArray<AgendaMark>? agenda_marks;
    private Gtk.Calendar mini;
    private Gtk.ListBox calendars_list;
    private Gtk.Box timeline;
    private ContactsSearchField search;
    private Span span = Span.WEEK;
    internal DateTime shown_day;
    /* Microsoft months already read: "account|YYYY-MM" → when (unix).
     * Letter keeps every month it has read; one shown again is drawn from
     * memory at once and refreshed quietly when it is old. */
    private HashTable<string, int64?> covered_months = new HashTable<string, int64?> (str_hash, str_equal);
    /* The range still to read (the union of what was asked meanwhile). */
    private DateTime? want_from;
    private DateTime? want_to;
    private bool system_busy;
    private bool opened;
    private bool alive = true;
    private string preferred_key = "";
    GenericArray<LocalCalendar> local_calendars = new GenericArray<LocalCalendar> ();
    private GenericArray<CalRef> calendars = new GenericArray<CalRef> ();
    private GenericArray<EventItem> system_events = new GenericArray<EventItem> ();
    private GenericArray<EventItem> remote_events = new GenericArray<EventItem> ();
    /* Visible events per local day ("YYYY-MM-DD"), built once per repaint. */
    private HashTable<string, GenericArray<EventItem>>? day_index;
    private GenericArray<RemoteCalendar> remote_calendars = new GenericArray<RemoteCalendar> ();
    private GenericArray<Account> accounts = new GenericArray<Account> ();
    private bool told_graph_denied;
    private HashTable<string, bool> hidden = new HashTable<string, bool> (str_hash, str_equal);
    /* Sidebar sections the user folded ("local", or the account's name). */
    private HashTable<string, bool> folded = new HashTable<string, bool> (str_hash, str_equal);
    private HashTable<string, string> color_overrides = new HashTable<string, string> (str_hash, str_equal);
    private Gtk.CssProvider color_css = new Gtk.CssProvider ();
    private PimJournal? pending;
    private uint reminder_timer;
    private HashTable<string, int64?>? fired_reminders;
    /* Snoozed reminders: event key → when to show again (unix). */
    private HashTable<string, int64?>? snoozed_reminders;
    private uint flush_timer;
    private bool flushing;
    private bool color_css_ready;
    private string color_css_text = "";
    /* Week view scroll, kept across repaints of the same week so a refresh
     * never jumps the grid back to midnight. */
    private string scroll_week = "";
    private double scroll_value = -1;
    private Gtk.Widget? now_line;
    private Gtk.Label? now_badge;
    private uint now_timer;

    construct {
        hexpand = true;
        vexpand = true;
        this.shown_day = start_of_day (new DateTime.now_local ());
        /* Left pane: the section title only. The right bar carries New,
         * the view buttons and the window buttons, on the same height. */
        this.side_header = new Adw.HeaderBar () {
            show_start_title_buttons = false,
            show_end_title_buttons = false,
            title_widget = new Adw.WindowTitle (_("Calendar"), ""),
        };
        this.side_header.add_css_class ("letter-toolbar");
        this.week_button = span_button ("week-view-symbolic", _("Week"), Span.WEEK, null);
        this.month_button = span_button ("month-view-symbolic", _("Month"), Span.MONTH, this.week_button);
        this.agenda_button = span_button ("day-view-symbolic", _("Agenda"), Span.AGENDA, this.week_button);
        var spans = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6) {
            halign = Gtk.Align.CENTER,
            valign = Gtk.Align.CENTER,
        };
        spans.append (this.month_button);
        spans.append (this.week_button);
        spans.append (this.agenda_button);
        this.header = new Adw.HeaderBar () {
            show_start_title_buttons = false,
            show_end_title_buttons = false,
            title_widget = spans,
        };
        this.header.add_css_class ("letter-toolbar");
        this.header_sizes = new Gtk.SizeGroup (Gtk.SizeGroupMode.VERTICAL);
        this.header_sizes.add_widget (this.side_header);
        this.header_sizes.add_widget (this.header);

        var today = new Gtk.Button.with_label (_("Today")) {
            valign = Gtk.Align.CENTER,
        };
        today.add_css_class ("calendar-nav");
        today.clicked.connect (() => {
            this.shown_day = start_of_day (new DateTime.now_local ());
            sync_mini ();
            rebuild_timeline ();
            cover_shown_day ();
        });
        var previous = icon_button ("go-previous-symbolic", _("Previous"));
        previous.add_css_class ("circular");
        previous.add_css_class ("calendar-nav");
        previous.clicked.connect (() => shift (-1));
        var next = icon_button ("go-next-symbolic", _("Next"));
        next.add_css_class ("circular");
        next.add_css_class ("calendar-nav");
        next.clicked.connect (() => shift (1));
        this.range_nav = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6) {
            valign = Gtk.Align.CENTER,
        };
        this.range_nav.append (previous);
        this.range_nav.append (today);
        this.range_nav.append (next);
        this.title_label = new Gtk.Label ("") {
            ellipsize = Pango.EllipsizeMode.END,
            hexpand = true,
            xalign = 0,
            valign = Gtk.Align.CENTER,
        };
        this.title_label.add_css_class ("calendar-range-title");

        this.search = new ContactsSearchField () {
            placeholder = _("Search events"),
        };
        this.search.changed.connect (rebuild_timeline);
        this.search.stopped.connect (() => {
            this.search_toggle.active = false;
        });
        this.search_bar = new Gtk.SearchBar () {
            child = this.search,
            key_capture_widget = this,
        };
        this.search_bar.connect_entry (this.search.editable);
        /* Typing anywhere opens the bar: the toggle follows. */
        this.search_bar.notify["search-mode-enabled"].connect (() => {
            if (this.search_toggle.active != this.search_bar.search_mode_enabled)
                this.search_toggle.active = this.search_bar.search_mode_enabled;
        });
        this.search_toggle = new Gtk.ToggleButton () {
            icon_name = Utils.icon ("system-search-symbolic"),
            tooltip_text = _("Search events"),
            valign = Gtk.Align.CENTER,
        };
        this.search_toggle.add_css_class ("flat");
        this.search_toggle.toggled.connect (() => {
            this.search_bar.search_mode_enabled = this.search_toggle.active;
            this.search_toggle.tooltip_text = this.search_toggle.active
                ? _("Close Search")
                : _("Search events");
            if (this.search_toggle.active)
                this.search.grab_focus ();
            else if (this.search.text.length > 0)
                this.search.clear ();
        });

        var new_icon = new Gtk.Image.from_icon_name (Utils.icon ("calendar-plus-symbolic"));
        var new_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4) {
            valign = Gtk.Align.CENTER,
        };
        new_box.append (new_icon);
        this.new_label_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
        this.new_label_box.append (new Gtk.Label (C_("calendar toolbar", "New event")));
        new_box.append (this.new_label_box);
        this.create_button = new Gtk.Button () {
            child = new_box,
            tooltip_text = C_("calendar toolbar", "New event"),
            valign = Gtk.Align.CENTER,
        };
        this.create_button.add_css_class ("suggested-action");
        this.create_button.add_css_class ("pill");
        this.create_button.add_css_class ("compose-button");
        this.create_button.clicked.connect (() => open_editor (null));

        this.sidebar_toggle = icon_button ("sidebar-show-symbolic", _("Hide the panel"));
        this.sidebar_toggle.clicked.connect (() => {
            this.split_view.show_sidebar = !this.split_view.show_sidebar;
        });
        this.header.show_end_title_buttons = true;
        this.header.pack_end (this.search_toggle);

        this.mini = new Gtk.Calendar () {
            hexpand = true,
        };
        this.mini.add_css_class ("calendar-mini");
#if HAVE_GTK_CALENDAR_SET_DATE
        this.mini.set_date (this.shown_day);
#else
        this.mini.select_day (this.shown_day);
#endif
        this.mini.day_selected.connect (() => {
            if (this.syncing_mini)
                return;
            var picked = this.mini.get_date ();
            if (picked == null)
                return;
            this.shown_day = start_of_day (picked);
            rebuild_timeline ();
            cover_shown_day ();
            /* Floating panel: picking a day is the end of the errand. */
            if (this.split_view.collapsed)
                this.split_view.show_sidebar = false;
        });

        this.calendars_list = new Gtk.ListBox () {
            selection_mode = Gtk.SelectionMode.NONE,
            vexpand = true,
        };
        this.calendars_list.add_css_class ("navigation-sidebar");

        var mini_frame = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
        mini_frame.add_css_class ("calendar-mini-frame");
        mini_frame.overflow = Gtk.Overflow.HIDDEN;
        mini_frame.append (this.mini);
        var side_body = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
        side_body.append (mini_frame);
        side_body.append (new Gtk.ScrolledWindow () {
            child = this.calendars_list,
            hscrollbar_policy = Gtk.PolicyType.NEVER,
            vexpand = true,
        });
        this.side_pane = new Adw.ToolbarView () {
            content = side_body,
        };
        this.side_pane.add_top_bar (this.side_header);

        this.timeline = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
            hexpand = true,
            vexpand = true,
        };
        var wheel = new Gtk.EventControllerScroll (
            Gtk.EventControllerScrollFlags.VERTICAL | Gtk.EventControllerScrollFlags.DISCRETE
        );
        wheel.scroll.connect ((dx, dy) => {
            if (dy == 0 || this.span != Span.MONTH)
                return false;
            shift (dy > 0 ? 1 : -1);
            return true;
        });
        this.timeline.add_controller (wheel);

        var range = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 12) {
            margin_top = 10,
            margin_bottom = 8,
            margin_start = 16,
            margin_end = 12,
        };
        range.add_css_class ("calendar-range");
        range.append (this.title_label);
        range.append (this.range_nav);
        var main_body = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
            hexpand = true,
            vexpand = true,
        };
        main_body.add_css_class ("calendar-canvas");
        main_body.append (this.search_bar);
        main_body.append (range);
        main_body.append (this.timeline);
        var main = new Adw.ToolbarView () {
            content = main_body,
            hexpand = true,
            vexpand = true,
        };
        main.add_top_bar (this.header);
        this.split_view = new Adw.OverlaySplitView () {
            sidebar = this.side_pane,
            content = main,
            min_sidebar_width = SIDEBAR_MIN_PX,
            max_sidebar_width = SIDEBAR_MAX_PX,
            sidebar_width_fraction = 0.25,
            hexpand = true,
            vexpand = true,
        };
        this.split_view.notify["collapsed"].connect (() => place_sidebar_toggle ());
        this.split_view.notify["show-sidebar"].connect (() => place_sidebar_toggle ());

        /* Breakpoints are measured on this bin (the area right of the account
         * rail), so the panel docks or floats from the real space it gets —
         * at startup too, before any resize. */
        var bin = new Adw.BreakpointBin () {
            child = this.split_view,
            width_request = 360,
            height_request = 300,
        };
        var collapse = new Adw.Breakpoint (new Adw.BreakpointCondition.length (
            Adw.BreakpointConditionLengthType.MAX_WIDTH,
            SIDEBAR_COLLAPSE_SP,
            Adw.LengthUnit.SP
        ));
        collapse.add_setter (this.split_view, "collapsed", true);
        bin.add_breakpoint (collapse);
        var compact = new Adw.Breakpoint (new Adw.BreakpointCondition.length (
            Adw.BreakpointConditionLengthType.MAX_WIDTH,
            COMPACT_BAR_SP,
            Adw.LengthUnit.SP
        ));
        compact.add_setter (this.new_label_box, "visible", false);
        bin.add_breakpoint (compact);
        place_sidebar_toggle ();
        child = bin;
    }

    ~CalendarView () {
        this.alive = false;
    }

    public void attach_main_menu (Gtk.Widget menu) {
        if (this.search_toggle.parent != null)
            this.search_toggle.unparent ();
        if (menu.parent != null)
            menu.unparent ();
        this.header.pack_end (menu);
        this.header.pack_end (this.search_toggle);
    }

    /* Docked: the panel is on screen beside the calendar. Floating or hidden
     * panels leave the main bar as the leftmost chrome. */
    private bool sidebar_docked () {
        return this.split_view.show_sidebar && !this.split_view.collapsed;
    }

    /* Start-side window buttons (left decoration layouts) belong to the
     * leftmost bar: the panel's while docked, the calendar's otherwise. */
    private void apply_start_controls () {
        var docked = sidebar_docked ();
        this.side_header.show_start_title_buttons = docked;
        this.header.show_start_title_buttons = !docked;
    }

    private void place_sidebar_toggle () {
        if (this.sidebar_toggle.parent != null)
            this.sidebar_toggle.unparent ();
        if (this.create_button.parent != null)
            this.create_button.unparent ();
        if (sidebar_docked ()) {
            this.side_header.pack_start (this.sidebar_toggle);
            this.header.pack_start (this.create_button);
            this.sidebar_toggle.tooltip_text = _("Hide the panel");
        } else {
            this.header.pack_start (this.sidebar_toggle);
            this.header.pack_start (this.create_button);
            this.sidebar_toggle.tooltip_text = this.split_view.show_sidebar
                ? _("Hide the panel")
                : _("Show the panel");
        }
        apply_start_controls ();
    }

    /* Same triggers as the mail timer (startup, interval, F5), on its own
     * worker so a long folder walk does not delay the calendar, and the
     * calendar does not delay the mail. */
    public void sync_with_mail () {
        prepare_store ();
        sync_now.begin ();
    }

    /* Timer, F5, startup: send what waits, then read the server. */
    private async void sync_now () {
        journal ().wake ();
        yield flush_pending ();
        if (this.alive)
            refresh_system.begin ();
    }

    public void set_accounts (GenericArray<Account> next) {
        this.accounts = new GenericArray<Account> ();
        for (uint i = 0; i < next.length; i++) {
            var account = next[i];
            if (!account.enabled || !account.has_calendar)
                continue;
            if (account.backend_name == "letter-graph" || google_calendar_account (account))
                this.accounts.add (account);
        }
        if (this.opened)
            refresh_system.begin ();
    }

    public void ensure_open () {
        prepare_store ();
        rebuild_sidebar ();
        sync_mini ();
        rebuild_timeline ();
        refresh_system.begin ();
    }

    /**
     * Calendars turned off for this account in Letter: its events and
     * calendars leave Letter's copy, with the changes still waiting for its
     * server. Call after set_accounts no longer lists it.
     */
    public void forget_account (string account_id) {
        if (!this.opened)
            load_remote_cache ();
        var calendars = new GenericArray<RemoteCalendar> ();
        for (uint i = 0; i < this.remote_calendars.length; i++) {
            if (this.remote_calendars[i].account_id != account_id)
                calendars.add (this.remote_calendars[i]);
        }
        var events = new GenericArray<EventItem> ();
        for (uint i = 0; i < this.remote_events.length; i++) {
            string acc, calendar_id;
            if (split_remote_key (this.remote_events[i].calendar_key, out acc, out calendar_id) && acc == account_id)
                continue;
            events.add (this.remote_events[i]);
        }
        this.remote_calendars = calendars;
        this.remote_events = events;
        /* Read every month again if the calendars come back. */
        this.covered_months.remove_all ();
        save_remote_cache ();
        journal ().drop_account (account_id);
        if (this.opened) {
            rebuild_sidebar ();
            rebuild_timeline ();
        }
    }

    private void prepare_store () {
        if (this.opened)
            return;
        this.opened = true;
        load_local ();
        if (this.local_calendars.length == 0)
            add_local_calendar (_("Personal calendar"), "#3584e4", false);
        load_remote_cache ();
        start_reminders ();
    }

    private Gtk.ToggleButton span_button (
        string icon,
        string label,
        Span mode,
        Gtk.ToggleButton? group
    ) {
        var row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6) {
            valign = Gtk.Align.CENTER,
        };
        row.append (new Gtk.Image.from_icon_name (Utils.icon (icon)));
        row.append (new Gtk.Label (label));
        var button = new Gtk.ToggleButton () {
            child = row,
            tooltip_text = label,
            valign = Gtk.Align.CENTER,
        };
        button.add_css_class ("flat");
        button.add_css_class ("calendar-span");
        if (group != null)
            button.group = group;
        if (this.span == mode)
            button.active = true;
        button.toggled.connect (() => {
            if (!button.active || this.span == mode)
                return;
            this.span = mode;
            rebuild_timeline ();
        });
        return button;
    }

    /* Months read around the shown day: the one on screen and one on
     * each side, so the next page is usually ready before it is asked. */
    private const int STALE_SECONDS = 15 * 60;

    private static DateTime month_start (DateTime day) {
        return new DateTime.local (day.get_year (), day.get_month (), 1, 0, 0, 0);
    }

    private void visible_window (out DateTime from, out DateTime to) {
        var month = month_start (this.shown_day);
        from = month.add_months (-1);
        to = month.add_months (2);
        /* The agenda reaches as far as it has been scrolled. */
        if (this.span == Span.AGENDA) {
            var last = month_start (this.shown_day.add_days (this.agenda_days)).add_months (1);
            if (last.compare (to) > 0)
                to = last;
        }
    }

    /* After moving: read only what is missing (and the shown month again
     * when it is old). What is in memory stays on screen meanwhile. */
    private void cover_shown_day () {
        DateTime from, to;
        visible_window (out from, out to);
        var now = new DateTime.now_utc ().to_unix ();
        DateTime? missing_from = null;
        DateTime? missing_to = null;
        var stale = false;
        var shown = month_start (this.shown_day);
        foreach (var account in this.accounts) {
            var id = account.source_uid ?? account.uid;
            for (var month = from; month.compare (to) < 0; month = month.add_months (1)) {
                var at = this.covered_months.get (id + "|" + month.format ("%Y-%m"));
                if (at == null) {
                    if (missing_from == null)
                        missing_from = month;
                    missing_to = month.add_months (1);
                } else if (month.compare (shown) == 0 && now - at > STALE_SECONDS) {
                    stale = true;
                }
            }
        }
        if (missing_from != null)
            request_range (missing_from, missing_to);
        else if (stale)
            request_range (from, to);
    }

    private void request_range (DateTime from, DateTime to) {
        if (this.want_from == null || from.compare (this.want_from) < 0)
            this.want_from = from;
        if (this.want_to == null || to.compare (this.want_to) > 0)
            this.want_to = to;
        if (!this.system_busy)
            read_ranges.begin ();
    }

    private async void read_ranges () {
        this.system_busy = true;
        while (this.alive && this.want_from != null) {
            var from = this.want_from;
            var to = this.want_to;
            this.want_from = null;
            this.want_to = null;
            yield read_range (from, to);
        }
        this.system_busy = false;
    }

    private void shift (int direction) {
        /* The agenda pages by month, from its first day. */
        if (this.span == Span.AGENDA)
            this.shown_day = month_start (this.shown_day).add_months (direction);
        else if (this.span == Span.MONTH)
            this.shown_day = this.shown_day.add_months (direction);
        else
            this.shown_day = this.shown_day.add_days (7 * direction);
        this.shown_day = start_of_day (this.shown_day);
        sync_mini ();
        rebuild_timeline ();
        cover_shown_day ();
    }

    private bool syncing_mini;

    private void sync_mini () {
        this.syncing_mini = true;
#if HAVE_GTK_CALENDAR_SET_DATE
        this.mini.set_date (this.shown_day);
#else
        this.mini.select_day (this.shown_day);
#endif
        this.syncing_mini = false;
    }

    private void rebuild_sidebar () {
        flush_color_css ();
        while (this.calendars_list.get_row_at_index (0) != null)
            this.calendars_list.remove (this.calendars_list.get_row_at_index (0));
        this.calendars = new GenericArray<CalRef> ();

        var local_refs = new GenericArray<CalRef> ();
        for (uint i = 0; i < this.local_calendars.length; i++) {
            var local = this.local_calendars[i];
            local_refs.add (new CalRef () {
                key = "local:" + local.id,
                name = local.name,
                section = _("Local calendars"),
                local = true,
                color = local.color,
                visible = !this.hidden.contains ("local:" + local.id),
            });
        }
        append_section ("local", _("Local calendars"), local_refs, true, null);

        var groups = new HashTable<string, GenericArray<CalRef>> (str_hash, str_equal);
        var order = new GenericArray<string> ();
        for (uint i = 0; i < this.remote_calendars.length; i++) {
            var remote = this.remote_calendars[i];
            var color = this.color_overrides.contains (remote.key)
                ? this.color_overrides.get (remote.key)
                : remote.color;
            var item = new CalRef () {
                key = remote.key,
                name = remote.name,
                section = remote.section,
                local = false,
                editable = remote.can_edit,
                is_default = remote.is_default,
                own = remote.own,
                account_id = remote.account_id,
                color = color,
                visible = !this.hidden.contains (remote.key),
            };
            if (!groups.contains (remote.section)) {
                groups.set (remote.section, new GenericArray<CalRef> ());
                order.add (remote.section);
            }
            groups.get (remote.section).add (item);
        }
        for (uint i = 0; i < order.length; i++) {
            var items = groups.get (order[i]);
            string? account_id = null;
            for (uint j = 0; j < items.length; j++) {
                if (items[j].own && items[j].editable && items[j].account_id.length > 0)
                    account_id = items[j].account_id;
            }
            append_section ("account:" + order[i], order[i], items, false, account_id);
        }

        var preferred_ok = false;
        for (uint i = 0; i < this.calendars.length; i++) {
            if (this.calendars[i].key == this.preferred_key && this.calendars[i].editable)
                preferred_ok = true;
        }
        if (!preferred_ok) {
            this.preferred_key = "";
            for (uint i = 0; i < this.calendars.length; i++) {
                if (!this.calendars[i].editable)
                    continue;
                this.preferred_key = this.calendars[i].key;
                break;
            }
        }
        flush_color_css ();
    }

    private void append_section (
        string fold_key,
        string title,
        GenericArray<CalRef> items,
        bool can_add,
        string? remote_account
    ) {
        var label = new Gtk.Label (title) {
            xalign = 0,
            ellipsize = Pango.EllipsizeMode.END,
            hexpand = true,
        };
        label.add_css_class ("heading");
        /* The title folds the section away; Letter remembers it. */
        var expander = new Gtk.Image () {
            pixel_size = 16,
            valign = Gtk.Align.CENTER,
        };
        expander.add_css_class ("dim-label");
        expander.add_css_class ("calendar-section-expander");
        var title_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6) { hexpand = true };
        title_box.add_css_class ("calendar-section-title");
        title_box.append (expander);
        title_box.append (label);
        var row_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6) {
            margin_top = 12,
            margin_bottom = 4,
            margin_start = 8,
            margin_end = 8,
        };
        row_box.append (title_box);
        if (can_add) {
            var add = icon_button ("list-add-symbolic", _("New calendar"));
            add.clicked.connect (() => add_local_calendar_dialog.begin ());
            row_box.append (add);
        } else if (remote_account != null) {
            var account_id = remote_account;
            var add = icon_button ("list-add-symbolic", _("New calendar"));
            add.clicked.connect (() => add_remote_calendar_dialog.begin (account_id));
            row_box.append (add);
        }
        this.calendars_list.append (new Gtk.ListBoxRow () {
            child = row_box,
            selectable = false,
            activatable = false,
        });
        var rows = new GenericArray<Gtk.Widget> ();
        for (uint i = 0; i < items.length; i++) {
            this.calendars.add (items[i]);
            var row = calendar_row (items[i]);
            rows.add (row);
            this.calendars_list.append (row);
        }
        sync_fold (fold_key, expander, title_box, rows);
        var click = new Gtk.GestureClick ();
        click.pressed.connect (() => {
            if (this.folded.contains (fold_key))
                this.folded.remove (fold_key);
            else
                this.folded.set (fold_key, true);
            sync_fold (fold_key, expander, title_box, rows);
            save_local ();
        });
        title_box.add_controller (click);
    }

    private void sync_fold (string key, Gtk.Image expander, Gtk.Widget title, GenericArray<Gtk.Widget> rows) {
        var open = !this.folded.contains (key);
        expander.icon_name = Utils.icon (open ? "pan-down-symbolic" : "pan-end-symbolic");
        title.tooltip_text = open ? _("Collapse") : _("Expand");
        foreach (var row in rows)
            row.visible = open;
    }

    private Gtk.ListBoxRow calendar_row (CalRef calendar) {
        var check = new Gtk.CheckButton () {
            active = calendar.visible,
            valign = Gtk.Align.CENTER,
        };
        check.toggled.connect (() => {
            calendar.visible = check.active;
            if (calendar.visible)
                this.hidden.remove (calendar.key);
            else
                this.hidden.set (calendar.key, true);
            save_local ();
            rebuild_timeline ();
        });
        var swatch = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) {
            width_request = 12,
            height_request = 12,
            valign = Gtk.Align.CENTER,
        };
        swatch.add_css_class ("calendar-swatch");
        paint_color (swatch, calendar.color);
        var name = new Gtk.Label (calendar.name) {
            xalign = 0,
            ellipsize = Pango.EllipsizeMode.END,
            hexpand = true,
        };
        var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8) {
            margin_top = 4,
            margin_bottom = 4,
            margin_start = 8,
            margin_end = 6,
        };
        box.append (check);
        box.append (swatch);
        box.append (name);
        if (calendar.editable) {
            var star = icon_button ("starred-symbolic", _("Set as default"));
            if (calendar.key == this.preferred_key)
                star.add_css_class ("calendar-star-on");
            star.clicked.connect (() => {
                this.preferred_key = calendar.key;
                save_local ();
                rebuild_sidebar ();
            });
            box.append (star);
        }
        var row = new Gtk.ListBoxRow () {
            child = box,
            selectable = false,
            activatable = false,
        };
        var menu = new Gtk.GestureClick ();
        menu.button = 3;
        menu.pressed.connect ((n, x, y) => popup_calendar_menu (calendar, row, x, y));
        row.add_controller (menu);
        return row;
    }

    private void popup_calendar_menu (CalRef calendar, Gtk.Widget parent, double x, double y) {
        var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
            margin_top = 6,
            margin_bottom = 6,
            margin_start = 6,
            margin_end = 6,
        };
        Gtk.Popover pop = null;
        if (calendar.own && calendar.editable && !calendar.is_default
            && calendar.key.has_prefix ("graph|")) {
            var remove = new Gtk.Button.with_label (_("Delete calendar")) { hexpand = true };
            remove.add_css_class ("flat");
            remove.add_css_class ("destructive-action");
            remove.clicked.connect (() => {
                pop.popdown ();
                confirm_delete_calendar (calendar);
            });
            box.append (remove);
        }
        if (calendar.editable) {
            var prefer = new Gtk.Button.with_label (_("Set as default")) { hexpand = true };
            prefer.add_css_class ("flat");
            prefer.clicked.connect (() => {
                pop.popdown ();
                this.preferred_key = calendar.key;
                save_local ();
                rebuild_sidebar ();
            });
            box.append (prefer);
        }
        var hide = new Gtk.Button.with_label (calendar.visible ? _("Hide") : _("Show")) { hexpand = true };
        hide.add_css_class ("flat");
        hide.clicked.connect (() => {
            pop.popdown ();
            calendar.visible = !calendar.visible;
            if (calendar.visible)
                this.hidden.remove (calendar.key);
            else
                this.hidden.set (calendar.key, true);
            save_local ();
            rebuild_sidebar ();
            rebuild_timeline ();
        });
        box.append (hide);
        var colors = new Gtk.FlowBox () {
            selection_mode = Gtk.SelectionMode.NONE,
            min_children_per_line = 4,
            max_children_per_line = 4,
            column_spacing = 6,
            row_spacing = 6,
            margin_top = 6,
        };
        foreach (var hex in PALETTE) {
            var chip = new Gtk.Button () {
                width_request = 22,
                height_request = 22,
            };
            chip.add_css_class ("calendar-swatch");
            chip.add_css_class ("flat");
            paint_color (chip, hex);
            var chosen = hex;
            chip.clicked.connect (() => {
                pop.popdown ();
                apply_color (calendar, chosen);
            });
            colors.append (chip);
        }
        box.append (colors);
        pop = new Gtk.Popover () {
            child = box,
            has_arrow = false,
        };
        pop.set_parent (parent);
        Gdk.Rectangle rect = { (int) x, (int) y, 1, 1 };
        pop.set_pointing_to (rect);
        pop.closed.connect (() => {
            if (pop.parent != null)
                pop.unparent ();
        });
        pop.popup ();
    }

    private void apply_color (CalRef calendar, string color) {
        calendar.color = color;
        if (calendar.local) {
            var local = find_local (calendar.key.substring (6));
            if (local != null)
                local.color = color;
        } else
            this.color_overrides.set (calendar.key, color);
        save_local ();
        rebuild_sidebar ();
        rebuild_timeline ();
    }

    private void rebuild_timeline () {
        this.day_index = null;
        this.now_line = null;
        this.now_badge = null;
        flush_color_css ();
        while (this.timeline.get_first_child () != null)
            this.timeline.remove (this.timeline.get_first_child ());
        var query = this.search.text.strip ().down ();
        this.agenda_scroll = null;
        this.agenda_content = null;
        this.agenda_marks = null;
        if (query.length > 0 || this.span == Span.AGENDA)
            paint_agenda (query);
        else if (this.span == Span.MONTH)
            paint_month ();
        else
            paint_week ();
        sync_range_chrome ();
    }

    private void sync_range_chrome () {
        var searching = this.search.text.strip ().length > 0;
        this.range_nav.visible = !searching;
        if (searching || this.span == Span.AGENDA)
            return;
        if (this.span == Span.MONTH)
            this.title_label.label = leading_cap (this.shown_day.format ("%B %Y"));
        else
            this.title_label.label = range_month_title (week_start (this.shown_day), 7);
    }

    /* Month view: one row per week, sized to the window. All-day events
     * run as one bar across the days they cover; timed ones fill the free
     * lanes of their day. What does not fit opens from "N more". */
    /* First guesses; the real sizes are read once the month is laid out
     * (fonts and scaling differ). */
    private const int MONTH_NUMBER_PX = 38;
    private const int MONTH_PILL_PX = 41;
    private const int MONTH_MORE_PX = 20;

    private class MonthDay {
        public DateTime day;
        public Gtk.Label number;
    }

    private int month_slots = 2;
    /* A laid-out card and day number of the current month, to measure. */
    private Gtk.Widget? month_sample_pill;
    private Gtk.Widget? month_sample_number;
    private GenericArray<MonthDay>? month_days;
    private int month_shown;
    private uint month_select_timer;

    private void paint_month () {
        var first = new DateTime.local (this.shown_day.get_year (), this.shown_day.get_month (), 1, 0, 0, 0);
        var monday = week_start (first);
        this.month_shown = this.shown_day.get_month ();
        this.month_days = new GenericArray<MonthDay> ();
        this.month_sample_pill = null;
        this.month_sample_number = null;
        var page = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
            hexpand = true,
            vexpand = true,
        };
        page.add_css_class ("calendar-month");
        var head = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) { homogeneous = true };
        head.add_css_class ("calendar-month-head");
        for (int i = 0; i < 7; i++) {
            var day = monday.add_days (i);
            var name = new Gtk.Label (day.format ("%a").up ().replace (".", "")) {
                margin_top = 10,
                margin_bottom = 10,
            };
            name.add_css_class ("calendar-weekday");
            if (day.get_day_of_week () >= 6)
                name.add_css_class ("calendar-weekday-weekend");
            head.append (name);
        }
        page.append (head);
        var weeks = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
            homogeneous = true,
            vexpand = true,
        };
        for (int w = 0; w < 6; w++)
            weeks.append (month_week (monday.add_days (7 * w)));
        /* The weeks never push the window taller: what is too much is
         * clipped until the lanes are counted again. */
        var clip = new Gtk.ScrolledWindow () {
            child = weeks,
            vexpand = true,
            hscrollbar_policy = Gtk.PolicyType.NEVER,
            vscrollbar_policy = Gtk.PolicyType.EXTERNAL,
        };
        /* An empty drawing area over the weeks tells their height: the
         * month fits as many lanes as it can. */
        var probe = new Gtk.DrawingArea () { can_target = false };
        var holder = new Gtk.Overlay () {
            child = clip,
            vexpand = true,
        };
        holder.add_overlay (probe);
        page.append (holder);
        probe.resize.connect ((width, height) => {
            var week_h = height / 6;
            if (week_h <= 0)
                return;
            var number_px = MONTH_NUMBER_PX;
            var pill_px = MONTH_PILL_PX;
            if (this.month_sample_number != null && this.month_sample_number.get_height () > 0)
                number_px = this.month_sample_number.get_height () + 10;
            if (this.month_sample_pill != null && this.month_sample_pill.get_height () > 0)
                pill_px = this.month_sample_pill.get_height () + 3;
            var slots = (week_h - number_px - MONTH_MORE_PX) / pill_px;
            slots = int.min (int.max (slots, 1), 6);
            if (slots == this.month_slots)
                return;
            this.month_slots = slots;
            Idle.add (() => {
                if (this.span == Span.MONTH && this.alive)
                    rebuild_timeline ();
                return Source.REMOVE;
            });
        });
        this.timeline.append (page);
    }

    private Gtk.Widget month_week (DateTime monday) {
        var slots = this.month_slots;
        var grid = new Gtk.Grid () {
            column_homogeneous = true,
            hexpand = true,
            vexpand = true,
        };
        grid.add_css_class ("calendar-month-week");
        var now = new DateTime.now_local ();
        var days = new GenericArray<EventItem>[7];
        for (int col = 0; col < 7; col++) {
            var day = monday.add_days (col);
            days[col] = events_on (day);
            var today = same_day (day, now);
            var bg = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
                hexpand = true,
                vexpand = true,
            };
            bg.add_css_class ("calendar-month-day");
            if (col > 0)
                bg.add_css_class ("calendar-month-rule");
            if (day.get_month () != this.month_shown)
                bg.add_css_class ("calendar-month-out");
            if (today)
                bg.add_css_class ("calendar-month-today");
            grid.attach (bg, col, 0, 1, slots + 3);
            var number = new Gtk.Label (day.get_day_of_month ().to_string ()) {
                halign = Gtk.Align.CENTER,
                valign = Gtk.Align.START,
                margin_top = 5,
                margin_bottom = 5,
                can_target = false,
            };
            number.add_css_class ("calendar-month-num");
            if (this.month_sample_number == null)
                this.month_sample_number = number;
            if (day.get_month () != this.month_shown)
                number.add_css_class ("calendar-month-num-out");
            if (today)
                number.add_css_class ("calendar-month-num-today");
            grid.attach (number, col, 0, 1, 1);
            var cell = new MonthDay () { day = day, number = number };
            this.month_days.add (cell);
            mark_month_selection (cell);
            /* Click picks the day, a double click creates an event on it. */
            var click = new Gtk.GestureClick ();
            var chosen = day;
            click.pressed.connect ((n, x, y) => {
                if (n == 2) {
                    if (this.month_select_timer != 0) {
                        Source.remove (this.month_select_timer);
                        this.month_select_timer = 0;
                    }
                    this.shown_day = start_of_day (chosen);
                    open_editor (null);
                    return;
                }
                select_month_day (chosen);
            });
            bg.add_controller (click);
        }

        /* All-day events: one bar from their first to their last day here. */
        var spans = new GenericArray<EventItem> ();
        var first_col = new HashTable<EventItem, int> (direct_hash, direct_equal);
        var last_col = new HashTable<EventItem, int> (direct_hash, direct_equal);
        for (int col = 0; col < 7; col++) {
            foreach (var event in days[col]) {
                if (!event.all_day)
                    continue;
                if (!first_col.contains (event)) {
                    first_col.set (event, col);
                    spans.add (event);
                }
                last_col.set (event, col);
            }
        }
        spans.sort_with_data ((a, b) => {
            var by_first = first_col.get (a) - first_col.get (b);
            if (by_first != 0)
                return by_first;
            return (last_col.get (b) - first_col.get (b)) - (last_col.get (a) - first_col.get (a));
        });
        var taken = new bool[slots * 7];
        var hidden = new GenericArray<EventItem>[7];
        for (int col = 0; col < 7; col++)
            hidden[col] = new GenericArray<EventItem> ();
        foreach (var event in spans) {
            var from = first_col.get (event);
            var to = last_col.get (event);
            var lane = -1;
            for (int l = 0; l < slots && lane < 0; l++) {
                var free = true;
                for (int c = from; c <= to; c++)
                    free = free && !taken[l * 7 + c];
                if (free)
                    lane = l;
            }
            if (lane < 0) {
                for (int c = from; c <= to; c++)
                    hidden[c].add (event);
                continue;
            }
            for (int c = from; c <= to; c++)
                taken[lane * 7 + c] = true;
            var before = start_of_day (event.start).compare (monday.add_days (from)) < 0;
            var after = start_of_day (event.end.add_seconds (-1)).compare (monday.add_days (to)) > 0;
            var bar = month_pill (event, before, after);
            this.month_sample_pill = this.month_sample_pill ?? bar;
            grid.attach (bar, from, lane + 1, to - from + 1, 1);
        }
        /* Timed events take the free lanes of their day. */
        for (int col = 0; col < 7; col++) {
            foreach (var event in days[col]) {
                if (event.all_day)
                    continue;
                var lane = -1;
                for (int l = 0; l < slots && lane < 0; l++) {
                    if (!taken[l * 7 + col])
                        lane = l;
                }
                if (lane < 0) {
                    hidden[col].add (event);
                    continue;
                }
                taken[lane * 7 + col] = true;
                var pill = month_pill (event, false, false);
                this.month_sample_pill = this.month_sample_pill ?? pill;
                grid.attach (pill, col, lane + 1, 1, 1);
            }
            if (hidden[col].length > 0)
                grid.attach (month_more (hidden[col]), col, slots + 1, 1, 1);
        }
        /* Takes the spare height, so the lanes keep theirs. */
        var filler = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
            vexpand = true,
            can_target = false,
        };
        grid.attach (filler, 0, slots + 2, 7, 1);
        return grid;
    }

    /* Two lines: the time (or "All day") in bold, then the title. A bar
     * that carries on from the week before has no start mark. */
    private Gtk.Widget month_pill (EventItem event, bool continues_before, bool continues_after) {
        var bar = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
            width_request = 3,
            visible = !continues_before,
        };
        bar.add_css_class ("calendar-allday-bar");
        paint_color (bar, color_for (event.calendar_key));
        var when = new Gtk.Label (event.all_day ? _("All day") : "%s – %s".printf (
            event.start.format ("%H:%M"), event.end.format ("%H:%M"))) {
            xalign = 0,
            ellipsize = Pango.EllipsizeMode.END,
            single_line_mode = true,
        };
        when.add_css_class ("calendar-pill-when");
        var title = new Gtk.Label (event.title) {
            xalign = 0,
            ellipsize = Pango.EllipsizeMode.END,
            single_line_mode = true,
            hexpand = true,
        };
        title.add_css_class ("calendar-pill-title");
        var text = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) { hexpand = true };
        text.append (when);
        text.append (with_kind_icon (event, title, 12));
        var row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6) { hexpand = true };
        row.append (bar);
        row.append (text);
        var pill = new Gtk.Button () {
            child = row,
            hexpand = true,
            valign = Gtk.Align.START,
            margin_bottom = 3,
            margin_start = continues_before ? 0 : 4,
            margin_end = continues_after ? 0 : 4,
            tooltip_text = event.location.length > 0 ? "%s\n%s".printf (event.title, event.location) : event.title,
        };
        pill.add_css_class ("flat");
        pill.add_css_class ("calendar-month-pill");
        if (continues_before)
            pill.add_css_class ("calendar-pill-cont-before");
        if (continues_after)
            pill.add_css_class ("calendar-pill-cont-after");
        paint_color (pill, color_for (event.calendar_key), true);
        mark_unsynced (pill, event);
        mark_show_as (pill, event);
        pill.clicked.connect (() => open_editor (event));
        return pill;
    }

    private Gtk.Widget month_more (GenericArray<EventItem> rest) {
        var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
            margin_top = 6,
            margin_bottom = 3,
            margin_start = 2,
            margin_end = 2,
            width_request = 230,
        };
        var list = new Gtk.Popover () { child = box };
        foreach (var event in rest) {
            var pill = (Gtk.Button) month_pill (event, false, false);
            pill.clicked.connect (() => list.popdown ());
            box.append (pill);
        }
        /* A link in the accent colour: little room, no arrow. */
        var more = new Gtk.MenuButton () {
            child = new Gtk.Label (ngettext ("%u more", "%u more", rest.length).printf (rest.length)),
            popover = list,
            halign = Gtk.Align.START,
            valign = Gtk.Align.START,
            margin_start = 6,
        };
        more.add_css_class ("calendar-month-more");
        more.cursor = new Gdk.Cursor.from_name ("pointer", null);
        return more;
    }

    /* Picking a day only moves the marks, so a second click is still a
     * double click on the same day. Another month's day turns the page
     * once it is clear no double click follows. */
    private void select_month_day (DateTime day) {
        this.shown_day = start_of_day (day);
        sync_mini ();
        if (this.month_days != null) {
            foreach (var cell in this.month_days)
                mark_month_selection (cell);
        }
        if (this.month_select_timer != 0) {
            Source.remove (this.month_select_timer);
            this.month_select_timer = 0;
        }
        if (day.get_month () == this.month_shown)
            return;
        var wait = (uint) Gtk.Settings.get_default ().gtk_double_click_time;
        this.month_select_timer = Timeout.add (wait + 20, () => {
            this.month_select_timer = 0;
            if (this.alive)
                rebuild_timeline ();
            return Source.REMOVE;
        });
    }

    private void mark_month_selection (MonthDay cell) {
        if (same_day (cell.day, this.shown_day) && !same_day (cell.day, new DateTime.now_local ()))
            cell.number.add_css_class ("calendar-month-num-on");
        else
            cell.number.remove_css_class ("calendar-month-num-on");
    }

    private void paint_week () {
        var origin = week_start (this.shown_day);
        var now = new DateTime.now_local ();
        var today_in_week = false;
        for (int i = 0; i < 7; i++) {
            if (same_day (origin.add_days (i), now))
                today_in_week = true;
        }
        var page = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
            hexpand = true,
            vexpand = true,
        };
        page.add_css_class ("calendar-week");
        var headers = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) {
            vexpand = false,
        };
        headers.add_css_class ("calendar-week-head");
        headers.append (gutter_spacer ());
        var header_days = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) {
            hexpand = true,
            homogeneous = true,
        };
        var columns = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) { hexpand = true };
        columns.append (hour_gutter ());
        var day_cols = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) {
            hexpand = true,
            homogeneous = true,
        };
        for (int i = 0; i < 7; i++) {
            var day = origin.add_days (i);
            var is_today = same_day (day, now);
            header_days.append (column_with_rule (week_heading (day, is_today)));
            day_cols.append (column_with_rule (week_column (day, is_today)));
        }
        headers.append (header_days);
        columns.append (day_cols);
        page.append (headers);
        var board = new Gtk.Overlay () { hexpand = true };
        board.child = columns;
        int now_y = 0;
        if (today_in_week) {
            now_y = (now.get_hour () * 60 + now.get_minute ()) * HOUR_PX / 60;
            var line = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6) {
                valign = Gtk.Align.START,
                margin_top = int.max (now_y - 9, 0),
                height_request = 18,
            };
            var badge = new Gtk.Label (now.format ("%H:%M")) {
                width_request = GUTTER_PX - 8,
                halign = Gtk.Align.END,
            };
            badge.add_css_class ("calendar-now-badge");
            var rule = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) {
                hexpand = true,
                valign = Gtk.Align.CENTER,
                height_request = 2,
            };
            rule.add_css_class ("calendar-now-line");
            line.append (badge);
            line.append (rule);
            board.add_overlay (line);
            this.now_line = line;
            this.now_badge = badge;
            ensure_now_timer ();
        }
        var scroll = new Gtk.ScrolledWindow () {
            child = board,
            hexpand = true,
            vexpand = true,
            hscrollbar_policy = Gtk.PolicyType.NEVER,
            overlay_scrolling = true,
        };
        page.append (scroll);
        this.timeline.append (page);

        /* Same week as last paint: keep where the user was. Otherwise open
         * a little above the current hour (8:00 for other weeks). The
         * adjustment is primed before the first layout (the day's height is
         * known), so the viewport starts there: no frame at midnight, no
         * jump. Changing it during layout would be lost by the viewport. */
        var week_key = origin.format ("%Y-%m-%d");
        double wanted;
        if (week_key == this.scroll_week && this.scroll_value >= 0)
            wanted = this.scroll_value;
        else
            wanted = today_in_week ? double.max (now_y - 3 * HOUR_PX, 0) : 8 * HOUR_PX;
        this.scroll_week = week_key;
        this.scroll_value = wanted;
        var adj = scroll.vadjustment;
        adj.configure (wanted, 0, 24 * HOUR_PX, HOUR_PX / 4, HOUR_PX * 4, 0);
        adj.value_changed.connect (() => {
            if (this.scroll_week == week_key && adj.page_size > 0)
                this.scroll_value = adj.value;
        });
    }

    /* Moves the "now" line every minute without repainting the week. */
    private void ensure_now_timer () {
        if (this.now_timer != 0)
            return;
        var now = new DateTime.now_local ();
        var first = (uint) (60 - now.get_second ());
        this.now_timer = Timeout.add_seconds (first, () => {
            this.now_timer = 0;
            if (!this.alive)
                return Source.REMOVE;
            tick_now_line ();
            this.now_timer = Timeout.add_seconds (60, () => {
                if (!this.alive) {
                    this.now_timer = 0;
                    return Source.REMOVE;
                }
                tick_now_line ();
                return Source.CONTINUE;
            });
            return Source.REMOVE;
        });
    }

    private void tick_now_line () {
        if (this.agenda_timed != null && this.agenda_scroll != null && this.agenda_scroll.get_root () != null) {
            if (new DateTime.now_local ().get_hour () == 0 && new DateTime.now_local ().get_minute () == 0) {
                rebuild_timeline ();
                return;
            }
            var now_unix = new DateTime.now_local ().to_unix ();
            foreach (var card in this.agenda_timed)
                mark_agenda_past (card, now_unix);
        }
        if (this.now_line == null || this.now_line.get_root () == null)
            return;
        var now = new DateTime.now_local ();
        if (now.get_hour () == 0 && now.get_minute () == 0) {
            /* New day: "today" moves column. */
            rebuild_timeline ();
            return;
        }
        var now_y = (now.get_hour () * 60 + now.get_minute ()) * HOUR_PX / 60;
        this.now_line.margin_top = int.max (now_y - 9, 0);
        this.now_badge.label = now.format ("%H:%M");
    }

    private Gtk.Widget gutter_spacer () {
        return new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) { width_request = GUTTER_PX };
    }

    /* Hour labels sit centred on their grid line. Drawn rather than laid
     * out: a label pulled up over the line needs a negative margin, which
     * GTK rejects (and warns about on every relayout). */
    private Gtk.Widget hour_gutter () {
        var gutter = new Gtk.DrawingArea () {
            content_width = GUTTER_PX,
            content_height = 24 * HOUR_PX,
            can_target = false,
        };
        gutter.add_css_class ("caption");
        gutter.set_draw_func ((area, cr, width, height) => {
            var fg = area.get_color ();
            var layout = area.create_pango_layout (null);
            for (int hour = 0; hour < 24; hour++) {
                layout.set_text ("%02d:00".printf (hour), -1);
                int text_w, text_h;
                layout.get_pixel_size (out text_w, out text_h);
                var y = hour == 0 ? 2 : hour * HOUR_PX - text_h / 2;
                cr.set_source_rgba (fg.red, fg.green, fg.blue, fg.alpha * 0.55);
                cr.move_to (width - 8 - text_w, y);
                Pango.cairo_show_layout (cr, layout);
            }
        });
        return gutter;
    }

    /* Day heading: weekday over a large number (today in a red disc),
     * then that day's all-day events as cards. The heading stays put
     * while the hours scroll, so the cards are always in view; days with
     * none take no extra room beyond the tallest heading. */
    private Gtk.Widget week_heading (DateTime day, bool today) {
        var name = new Gtk.Label (day.format ("%a").up ().replace (".", "")) {
            halign = Gtk.Align.CENTER,
        };
        name.add_css_class ("calendar-weekday");
        var number = new Gtk.Label (day.get_day_of_month ().to_string ()) {
            halign = Gtk.Align.CENTER,
            valign = Gtk.Align.CENTER,
        };
        number.add_css_class ("calendar-daynum");
        var stack = new Gtk.Box (Gtk.Orientation.VERTICAL, 2) {
            halign = Gtk.Align.CENTER,
            margin_top = 10,
            margin_bottom = 10,
        };
        stack.append (name);
        stack.append (number);
        var cell = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) { hexpand = true };
        cell.add_css_class ("calendar-week-col");
        cell.add_css_class ("calendar-week-day");
        if (today)
            cell.add_css_class ("calendar-week-day-today");
        var weekday = day.get_day_of_week ();
        if (weekday >= 6)
            cell.add_css_class ("calendar-week-day-weekend");
        if (same_day (day, this.shown_day) && !today)
            cell.add_css_class ("calendar-week-day-on");
        cell.append (stack);

        var all_day = new GenericArray<EventItem> ();
        var events = events_on (day);
        for (uint i = 0; i < events.length; i++) {
            if (events[i].all_day)
                all_day.add (events[i]);
        }
        if (all_day.length > 0) {
            var cards = new Gtk.Box (Gtk.Orientation.VERTICAL, 4) {
                margin_start = 6,
                margin_end = 6,
                margin_bottom = 8,
            };
            var shown = uint.min (all_day.length, 3);
            for (uint i = 0; i < shown; i++)
                cards.append (allday_card (all_day[i], day));
            if (all_day.length > shown) {
                var rest = new Gtk.Box (Gtk.Orientation.VERTICAL, 4) {
                    margin_top = 6,
                    margin_bottom = 6,
                    margin_start = 6,
                    margin_end = 6,
                    width_request = 220,
                };
                for (uint i = shown; i < all_day.length; i++)
                    rest.append (allday_card (all_day[i], day));
                var list = new Gtk.Popover () { child = rest };
                /* Opening an event closes the list. */
                for (var card = rest.get_first_child (); card != null; card = card.get_next_sibling ())
                    ((Gtk.Button) card).clicked.connect (() => list.popdown ());
                var more = new Gtk.MenuButton () {
                    child = new Gtk.Label (ngettext ("%u more", "%u more", all_day.length - shown).printf (all_day.length - shown)),
                    popover = list,
                    halign = Gtk.Align.START,
                    margin_start = 2,
                };
                more.add_css_class ("calendar-month-more");
                more.cursor = new Gdk.Cursor.from_name ("pointer", null);
                cards.append (more);
            }
            cell.append (cards);
        }
        return cell;
    }

    /* One all-day event under its day: what kind of day it is, then the
     * title, on the calendar's colour. */
    private Gtk.Widget allday_card (EventItem event, DateTime day) {
        var bar = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
            width_request = 3,
        };
        bar.add_css_class ("calendar-allday-bar");
        paint_color (bar, color_for (event.calendar_key));
        int index, total;
        span_days (event, day, out index, out total);
        /* Narrow columns: two short lines rather than a cut word. */
        var caption = new Gtk.Label (total > 1 ? _("Day %d of %d").printf (index, total) : _("All-day event")) {
            xalign = 0,
            wrap = true,
            wrap_mode = Pango.WrapMode.WORD_CHAR,
            lines = 2,
            ellipsize = Pango.EllipsizeMode.END,
        };
        caption.add_css_class ("calendar-allday-caption");
        var title = new Gtk.Label (event.title) {
            xalign = 0,
            ellipsize = Pango.EllipsizeMode.END,
            single_line_mode = true,
            hexpand = true,
        };
        title.add_css_class ("calendar-allday-title");
        var text = new Gtk.Box (Gtk.Orientation.VERTICAL, 1) { hexpand = true };
        text.append (caption);
        text.append (with_kind_icon (event, title, 12));
        var row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 7) { hexpand = true };
        row.append (bar);
        row.append (text);
        var button = new Gtk.Button () {
            child = row,
            hexpand = true,
            tooltip_text = event.location.length > 0 ? "%s\n%s".printf (event.title, event.location) : event.title,
        };
        button.add_css_class ("flat");
        button.add_css_class ("calendar-allday-card");
        paint_color (button, color_for (event.calendar_key), true);
        mark_unsynced (button, event);
        mark_show_as (button, event);
        button.clicked.connect (() => open_editor (event));
        return button;
    }

    private Gtk.Widget column_with_rule (Gtk.Widget child) {
        var line = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
            width_request = 1,
            vexpand = false,
            valign = Gtk.Align.FILL,
        };
        line.add_css_class ("calendar-vline");
        var row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) {
            hexpand = true,
            vexpand = false,
        };
        row.append (line);
        row.append (child);
        return row;
    }

    private Gtk.Widget week_column (DateTime day, bool today) {
        var lines = new Gtk.DrawingArea () {
            hexpand = true,
            height_request = 24 * HOUR_PX,
            can_target = false,
        };
        lines.set_draw_func ((widget, cr, width, height) => {
            draw_week_grid (widget, cr, width, height, today);
        });
        var placed = place_timed (day);
        var layer = new Gtk.Overlay () {
            hexpand = true,
            height_request = 24 * HOUR_PX,
        };
        layer.child = lines;
        /* Blocks are placed while the overlay lays out (never while it
         * draws): each gets its lane's share of the column width. */
        var slots = new HashTable<Gtk.Widget, TimedPlacement> (direct_hash, direct_equal);
        for (uint i = 0; i < placed.length; i++) {
            var item = placed[i];
            var chip = week_block (item.event, item.height, true);
            slots.set (chip, item);
            layer.add_overlay (chip);
        }
        layer.get_child_position.connect ((child, out allocation) => {
            allocation = Gdk.Rectangle ();
            var item = slots.get (child);
            if (item == null)
                return false;
            int width = layer.get_width ();
            int lanes = int.max (item.lanes, 1);
            int lane_w = width / lanes;
            int min_w, nat_w, min_h, nat_h, base_a, base_b;
            child.measure (Gtk.Orientation.HORIZONTAL, -1, out min_w, out nat_w, out base_a, out base_b);
            int w = int.max (lane_w - 8, min_w);
            child.measure (Gtk.Orientation.VERTICAL, w, out min_h, out nat_h, out base_a, out base_b);
            allocation.x = item.lane * lane_w + 4;
            allocation.y = item.y;
            allocation.width = w;
            allocation.height = int.max (item.height, min_h);
            return true;
        });
        /* Double-click an empty slot: new event there, on the half hour. */
        var create = new Gtk.GestureClick () { button = 1 };
        create.pressed.connect ((n_press, x, y) => {
            if (n_press != 2)
                return;
            var picked = layer.pick (x, y, Gtk.PickFlags.DEFAULT);
            if (picked != null && picked != layer && picked != lines)
                return;
            var minutes = ((int) (y * 60 / HOUR_PX) / 30) * 30;
            minutes = minutes.clamp (0, 23 * 60 + 30);
            create.set_state (Gtk.EventSequenceState.CLAIMED);
            open_editor (null, start_of_day (day).add_minutes (minutes));
        });
        layer.add_controller (create);
        var cell = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) { hexpand = true };
        cell.add_css_class ("calendar-week-col");
        cell.append (layer);
        return cell;
    }

    private void draw_week_grid (Gtk.Widget widget, Cairo.Context cr, int width, int height, bool today) {
        int scale = widget.scale_factor;
        if (scale < 1)
            scale = 1;
        var fg = widget.get_color ();
        if (today) {
            cr.set_source_rgba (0.88, 0.11, 0.14, 0.05);
            cr.rectangle (0, 0, width, height);
            cr.fill ();
        }
        cr.set_line_width (1.0 / scale);
        double snap (int css) {
            return ((css * scale) + 0.5) / scale;
        }
        for (int hour = 0; hour <= 24; hour++) {
            double y = snap (hour * HOUR_PX);
            if (y > height)
                break;
            cr.set_source_rgba (fg.red, fg.green, fg.blue, 0.22);
            cr.move_to (0, y);
            cr.line_to (width, y);
            cr.stroke ();
            if (hour == 24)
                break;
            double mid = snap (hour * HOUR_PX + HOUR_PX / 2);
            cr.set_source_rgba (fg.red, fg.green, fg.blue, 0.10);
            cr.move_to (0, mid);
            cr.line_to (width, mid);
            cr.stroke ();
        }
    }

    private Gtk.Widget week_block (EventItem event, int height, bool timed) {
        var bar = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
            width_request = 3,
            vexpand = timed,
        };
        paint_color (bar, color_for (event.calendar_key));
        var title = new Gtk.Label (event.title) {
            xalign = 0,
            yalign = 0,
            ellipsize = Pango.EllipsizeMode.END,
            wrap = height >= 48,
            wrap_mode = Pango.WrapMode.WORD_CHAR,
            hexpand = true,
        };
        title.add_css_class ("caption");
        var text = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
            hexpand = true,
            valign = Gtk.Align.START,
        };
        text.append (with_kind_icon (event, title, 12));
        if (timed && height >= 40) {
            var when = new Gtk.Label ("%s – %s".printf (
                event.start.format ("%H:%M"),
                event.end.format ("%H:%M")
            )) {
                xalign = 0,
                ellipsize = Pango.EllipsizeMode.END,
            };
            when.add_css_class ("caption");
            when.add_css_class ("dim-label");
            text.append (when);
        }
        if (timed && height >= 58 && event.location.length > 0) {
            var place = new Gtk.Label (event.location) {
                xalign = 0,
                ellipsize = Pango.EllipsizeMode.END,
            };
            place.add_css_class ("caption");
            place.add_css_class ("dim-label");
            text.append (place);
        }
        var row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4) { hexpand = true };
        row.append (bar);
        row.append (text);
        var button = new Gtk.Button () {
            child = row,
            hexpand = true,
            vexpand = timed,
            valign = timed ? Gtk.Align.FILL : Gtk.Align.START,
            height_request = timed ? height : 22,
        };
        button.add_css_class ("flat");
        button.add_css_class ("calendar-block");
        paint_color (button, color_for (event.calendar_key), true);
        mark_unsynced (button, event);
        mark_show_as (button, event);
        button.clicked.connect (() => open_editor (event));
        return button;
    }

    private GenericArray<TimedPlacement> place_timed (DateTime day) {
        var events = events_on (day);
        var timed = new GenericArray<EventItem> ();
        for (uint i = 0; i < events.length; i++) {
            if (!events[i].all_day)
                timed.add (events[i]);
        }
        timed.sort_with_data ((a, b) => {
            var by_start = a.start.compare (b.start);
            if (by_start != 0)
                return by_start;
            return a.end.compare (b.end);
        });
        var placed = new GenericArray<TimedPlacement> ();
        if (timed.length == 0)
            return placed;
        int64[] lane_end = new int64[0];
        int[] lane_of = new int[(int) timed.length];
        for (uint i = 0; i < timed.length; i++) {
            int lane = 0;
            while (lane < (int) lane_end.length && lane_end[lane] > timed[i].start.to_unix ())
                lane++;
            if (lane == (int) lane_end.length)
                lane_end += timed[i].end.to_unix ();
            else
                lane_end[lane] = timed[i].end.to_unix ();
            lane_of[i] = lane;
        }
        /* Events chained by overlaps form one cluster; every block in it
         * shares the cluster's column count so widths line up. */
        int[] lanes_of = new int[(int) timed.length];
        uint cluster_start = 0;
        int64 cluster_end = timed[0].end.to_unix ();
        int cluster_lanes = 1;
        for (uint i = 0; i <= timed.length; i++) {
            if (i == timed.length || timed[i].start.to_unix () >= cluster_end) {
                for (uint j = cluster_start; j < i; j++)
                    lanes_of[j] = cluster_lanes;
                if (i == timed.length)
                    break;
                cluster_start = i;
                cluster_end = timed[i].end.to_unix ();
                cluster_lanes = 1;
            }
            if (timed[i].end.to_unix () > cluster_end)
                cluster_end = timed[i].end.to_unix ();
            if (lane_of[i] + 1 > cluster_lanes)
                cluster_lanes = lane_of[i] + 1;
        }
        for (uint i = 0; i < timed.length; i++) {
            int lanes = lanes_of[i];
            int y, height;
            clip_minutes (day, timed[i], out y, out height);
            placed.add (new TimedPlacement () {
                event = timed[i],
                lane = lane_of[i],
                lanes = lanes,
                y = y,
                height = height,
            });
        }
        return placed;
    }

    private void clip_minutes (DateTime day, EventItem event, out int y, out int height) {
        var start = start_of_day (day);
        var end_day = start.add_days (1);
        var from = event.start.to_unix () < start.to_unix () ? start : event.start;
        var to = event.end.to_unix () > end_day.to_unix () ? end_day : event.end;
        int start_min = from.get_hour () * 60 + from.get_minute ();
        int end_min = to.to_unix () >= end_day.to_unix ()
            ? 24 * 60
            : to.get_hour () * 60 + to.get_minute ();
        if (end_min < start_min + 20)
            end_min = start_min + 20;
        y = start_min * HOUR_PX / 60;
        height = (end_min - start_min) * HOUR_PX / 60;
        if (y + height > 24 * HOUR_PX)
            height = 24 * HOUR_PX - y;
        if (height < 22)
            height = 22;
    }

    /* Agenda: a date column (weekday over number, today in red) and the
     * day's events as cards, months set apart by their name. It grows as
     * it is scrolled, and keeps its place when Letter repaints it. */
    private const int AGENDA_STEP_DAYS = 60;
    private int agenda_days = AGENDA_STEP_DAYS;
    private string agenda_anchor = "";
    private double agenda_keep;
    private int agenda_last_month;
    /* Timed events of today with their end: faded once over. */
    private GenericArray<Gtk.Widget>? agenda_timed;

    private void paint_agenda (string query) {
        var anchor = this.shown_day.format ("%F") + "|" + query;
        if (anchor != this.agenda_anchor) {
            this.agenda_anchor = anchor;
            this.agenda_keep = 0;
            this.agenda_days = AGENDA_STEP_DAYS;
        }
        var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
            margin_top = 4,
            margin_bottom = 24,
            margin_start = 16,
            margin_end = 16,
        };
        var marks = new GenericArray<AgendaMark> ();
        this.agenda_last_month = 0;
        this.agenda_timed = new GenericArray<Gtk.Widget> ();
        var start = query.length > 0 ? this.shown_day.add_days (-30) : this.shown_day;
        var days = query.length > 0 ? 400 : this.agenda_days;
        var any = append_agenda_days (box, marks, start, days, query);
        if (!any && query.length > 0) {
            this.title_label.label = leading_cap (this.shown_day.format ("%B %Y"));
            this.timeline.append (new Adw.StatusPage () {
                title = _("No matching events"),
                icon_name = Utils.icon ("x-office-calendar-symbolic"),
                vexpand = true,
            });
            return;
        }
        if (!any) {
            var empty = new Gtk.Label (_("Nothing planned in the next weeks.")) {
                margin_top = 24,
            };
            empty.add_css_class ("dim-label");
            box.append (empty);
        }
        this.title_label.label = leading_cap ((marks.length > 0 ? marks[0].day : this.shown_day).format ("%B %Y"));
        var clamp = new Adw.Clamp () {
            maximum_size = 900,
            tightening_threshold = 700,
            child = box,
        };
        var scroll = new Gtk.ScrolledWindow () {
            child = clamp,
            hexpand = true,
            vexpand = true,
            hscrollbar_policy = Gtk.PolicyType.NEVER,
        };
        this.agenda_scroll = scroll;
        this.agenda_content = box;
        this.agenda_marks = marks;
        var adj = scroll.vadjustment;
        /* Back where it was before the repaint, once the rows are there. */
        if (this.agenda_keep > 0) {
            var keep = this.agenda_keep;
            ulong restore = 0;
            restore = adj.changed.connect (() => {
                if (adj.upper - adj.page_size < keep)
                    return;
                adj.disconnect (restore);
                adj.value = keep;
            });
        }
        adj.value_changed.connect (() => {
            if (this.agenda_scroll != scroll)
                return;
            this.agenda_keep = adj.value;
            sync_agenda_heading ();
            /* Near the end: the next weeks join the list. */
            if (query.length == 0 && adj.upper > 0 && adj.value + adj.page_size > adj.upper - 600
                && this.agenda_days < 730) {
                var from = this.shown_day.add_days (this.agenda_days);
                this.agenda_days += AGENDA_STEP_DAYS;
                Idle.add (() => {
                    if (this.agenda_scroll == scroll) {
                        append_agenda_days (box, marks, from, AGENDA_STEP_DAYS, "");
                        cover_shown_day ();
                    }
                    return Source.REMOVE;
                });
            }
        });
        this.timeline.append (scroll);
        ensure_now_timer ();
    }

    private bool append_agenda_days (Gtk.Box box, GenericArray<AgendaMark> marks, DateTime start, int days, string query) {
        var any = false;
        var now = new DateTime.now_local ();
        for (int i = 0; i < days; i++) {
            var day = start.add_days (i);
            var events = events_on (day);
            if (query.length > 0) {
                var matched = new GenericArray<EventItem> ();
                foreach (var event in events) {
                    if (event_matches (event, query))
                        matched.add (event);
                }
                events = matched;
            }
            if (events.length == 0)
                continue;
            any = true;
            var month = day.get_year () * 12 + day.get_month ();
            /* The first month is already the page title. */
            if (month != this.agenda_last_month && this.agenda_last_month != 0) {
                this.agenda_last_month = month;
                var heading = new Gtk.Label (leading_cap (day.format ("%B %Y"))) {
                    xalign = 0,
                    margin_top = 26,
                    margin_bottom = 6,
                };
                heading.add_css_class ("calendar-agenda-month");
                box.append (heading);
            }
            this.agenda_last_month = month;
            var today = same_day (day, now);
            var name = new Gtk.Label (day.format ("%a").up ().replace (".", ""));
            name.add_css_class ("calendar-weekday");
            if (day.get_day_of_week () >= 6)
                name.add_css_class ("calendar-weekday-weekend");
            var number = new Gtk.Label (day.get_day_of_month ().to_string ()) {
                halign = Gtk.Align.CENTER,
            };
            number.add_css_class ("calendar-agenda-num");
            if (today) {
                name.add_css_class ("calendar-weekday-today");
                number.add_css_class ("calendar-agenda-num-today");
            }
            var date = new Gtk.Box (Gtk.Orientation.VERTICAL, 2) {
                width_request = 56,
                valign = Gtk.Align.START,
                margin_top = 8,
            };
            date.append (name);
            date.append (number);
            var list = new Gtk.Box (Gtk.Orientation.VERTICAL, 4) {
                hexpand = true,
                margin_top = 8,
                margin_bottom = 8,
            };
            foreach (var event in events)
                list.append (agenda_card (event, day, now));
            var row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 14);
            row.add_css_class ("calendar-agenda-day");
            if (today)
                row.add_css_class ("calendar-agenda-today");
            row.append (date);
            row.append (list);
            box.append (row);
            marks.add (new AgendaMark () { row = row, day = day });
        }
        return any;
    }

    /* Same card as the other views: colour, bar, time in bold. */
    private Gtk.Widget agenda_card (EventItem event, DateTime day, DateTime now) {
        var bar = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) { width_request = 3 };
        bar.add_css_class ("calendar-allday-bar");
        paint_color (bar, color_for (event.calendar_key));
        var when = new Gtk.Label (agenda_when (event, day)) {
            xalign = 0,
            yalign = 0,
            width_chars = 15,
            max_width_chars = 15,
            ellipsize = Pango.EllipsizeMode.END,
            valign = Gtk.Align.START,
        };
        when.add_css_class ("calendar-agenda-when");
        var title = new Gtk.Label (event.title) {
            xalign = 0,
            ellipsize = Pango.EllipsizeMode.END,
            hexpand = true,
        };
        title.add_css_class ("calendar-agenda-title");
        var text = new Gtk.Box (Gtk.Orientation.VERTICAL, 1) { hexpand = true };
        text.append (with_kind_icon (event, title, 14));
        if (event.location.length > 0) {
            var place = new Gtk.Label (event.location) {
                xalign = 0,
                ellipsize = Pango.EllipsizeMode.END,
            };
            place.add_css_class ("caption");
            place.add_css_class ("dim-label");
            text.append (place);
        }
        var row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 10);
        row.append (bar);
        row.append (when);
        row.append (text);
        var button = new Gtk.Button () {
            child = row,
            hexpand = true,
        };
        button.add_css_class ("flat");
        button.add_css_class ("calendar-agenda-card");
        paint_color (button, color_for (event.calendar_key), true);
        mark_unsynced (button, event);
        mark_show_as (button, event);
        if (!event.all_day && same_day (day, now)) {
            button.set_data<int64?> ("ends", event.end.to_unix ());
            this.agenda_timed.add (button);
            mark_agenda_past (button, now.to_unix ());
        }
        button.clicked.connect (() => open_editor (event));
        return button;
    }

    /* Over today: the card fades, as a day goes by. */
    private static void mark_agenda_past (Gtk.Widget card, int64 now) {
        var ends = card.get_data<int64?> ("ends");
        if (ends != null && ends <= now)
            card.add_css_class ("calendar-past");
    }

    private static string agenda_when (EventItem event, DateTime day) {
        if (event.all_day) {
            int index, total;
            span_days (event, day, out index, out total);
            return total > 1 ? _("Day %d of %d").printf (index, total) : _("All day");
        }
        var starts_here = same_day (event.start, day);
        var ends_here = same_day (event.end.add_seconds (-1), day);
        if (starts_here && ends_here)
            return "%s – %s".printf (event.start.format ("%H:%M"), event.end.format ("%H:%M"));
        if (starts_here)
            return _("From %s").printf (event.start.format ("%H:%M"));
        if (ends_here)
            return _("Until %s").printf (event.end.format ("%H:%M"));
        return _("All day");
    }

    /* Which day of an all-day event this is, and how many it has. Whole
     * days, rounded: a DST change makes one day 23 or 25 hours. */
    private static void span_days (EventItem event, DateTime day, out int index, out int total) {
        var first = start_of_day (event.start);
        var last = start_of_day (event.end);
        total = (int) ((last.difference (first) + TimeSpan.HOUR * 12) / TimeSpan.DAY) + 1;
        index = (int) ((start_of_day (day).difference (first) + TimeSpan.HOUR * 12) / TimeSpan.DAY) + 1;
    }

    private void sync_agenda_heading () {
        if (this.agenda_scroll == null || this.agenda_content == null || this.agenda_marks == null)
            return;
        double y = this.agenda_scroll.vadjustment.value;
        DateTime? current = null;
        for (uint i = 0; i < this.agenda_marks.length; i++) {
            var mark = this.agenda_marks[i];
            Graphene.Rect bounds;
            if (!mark.row.compute_bounds (this.agenda_content, out bounds))
                continue;
            if (bounds.origin.y <= y + 8)
                current = mark.day;
            else
                break;
        }
        if (current == null && this.agenda_marks.length > 0)
            current = this.agenda_marks[0].day;
        if (current != null)
            this.title_label.label = leading_cap (current.format ("%B %Y"));
    }

    /* Free time reads lighter; tentative is striped. */
    private static void mark_show_as (Gtk.Widget widget, EventItem event) {
        if (event.show_as == "free")
            widget.add_css_class ("calendar-free");
        else if (event.show_as == "tentative")
            widget.add_css_class ("calendar-tentative");
        /* Invitations: still to answer, or turned down. */
        if (!event.is_organizer) {
            if (event.my_response == "declined") {
                widget.add_css_class ("calendar-declined");
                widget.tooltip_text = _("You declined this meeting");
            } else if (event.my_response != "accepted" && event.my_response != "tentativelyAccepted") {
                widget.add_css_class ("calendar-awaiting");
                widget.tooltip_text = _("Waiting for your reply");
            }
        }
    }

    /* Changes still on their way to Microsoft look a little faded. */
    private void mark_unsynced (Gtk.Widget widget, EventItem event) {
        if (!is_remote_key (event.calendar_key) || !is_unsynced (event))
            return;
        widget.add_css_class ("calendar-unsynced");
        widget.tooltip_text = event.calendar_key.has_prefix ("google|")
            ? _("Not sent to Google yet") : _("Not sent to Microsoft yet");
    }

    /* The event's kind icon in front of its title; the title alone when
     * the event has no kind. */
    /* Title line of a block, pill or agenda row: the kind icon before it,
     * a repeat mark after it for events of a series. */
    private static Gtk.Widget with_kind_icon (EventItem event, Gtk.Widget title, int size) {
        var repeats = event.in_series || event.recurrence != null;
        if (!EventKind.is_known (event.kind) && !repeats)
            return title;
        var line = new Gtk.Box (Gtk.Orientation.HORIZONTAL, size >= 16 ? 6 : 3) { hexpand = true };
        if (EventKind.is_known (event.kind)) {
            var icon = new Gtk.Image.from_icon_name (EventKind.icon (event.kind)) {
                pixel_size = size,
                valign = Gtk.Align.START,
                margin_top = size >= 16 ? 1 : 2,
                tooltip_text = EventKind.label (event.kind),
            };
            icon.add_css_class ("calendar-kind-icon");
            line.append (icon);
        }
        title.hexpand = true;
        line.append (title);
        if (repeats) {
            var mark = new Gtk.Image.from_icon_name ("letter-event-repeat-symbolic") {
                pixel_size = size >= 16 ? 14 : 11,
                valign = Gtk.Align.START,
                margin_top = size >= 16 ? 2 : 2,
                tooltip_text = _("Repeating event"),
            };
            mark.add_css_class ("calendar-repeat-icon");
            line.append (mark);
        }
        return line;
    }

    internal GenericArray<EventItem> events_on (DateTime day) {
        if (this.day_index == null)
            build_day_index ();
        var found = this.day_index.get (start_of_day (day).format ("%Y-%m-%d"));
        var list = new GenericArray<EventItem> ();
        if (found != null) {
            for (uint i = 0; i < found.length; i++)
                list.add (found[i]);
        }
        return list;
    }

    /* One pass over every visible event, filed under each day it touches,
     * so month and week cells don't each scan all calendars. */
    private void build_day_index () {
        this.day_index = new HashTable<string, GenericArray<EventItem>> (str_hash, str_equal);
        var visible = new HashTable<string, bool> (str_hash, str_equal);
        var all = new GenericArray<EventItem> ();
        var from = this.shown_day.add_days (-62);
        var to = this.shown_day.add_days (400);
        for (uint i = 0; i < this.local_calendars.length; i++)
            add_local_events (this.local_calendars[i], from, to, all);
        for (uint i = 0; i < this.system_events.length; i++)
            all.add (this.system_events[i]);
        for (uint i = 0; i < this.remote_events.length; i++)
            all.add (this.remote_events[i]);
        for (uint i = 0; i < all.length; i++) {
            var event = all[i];
            bool shown;
            if (!visible.lookup_extended (event.calendar_key, null, out shown)) {
                shown = calendar_visible (event.calendar_key);
                visible.set (event.calendar_key, shown);
            }
            if (!shown || event.end.to_unix () <= event.start.to_unix ())
                continue;
            var day = start_of_day (event.start);
            /* Cap absurd spans (a year-long event still files ~366 days). */
            for (int guard = 0; guard < 400 && day.to_unix () < event.end.to_unix (); guard++) {
                var key = day.format ("%Y-%m-%d");
                var bucket = this.day_index.get (key);
                if (bucket == null) {
                    bucket = new GenericArray<EventItem> ();
                    this.day_index.set (key, bucket);
                }
                bucket.add (event);
                day = day.add_days (1);
            }
        }
        this.day_index.foreach ((key, bucket) => {
            bucket.sort_with_data ((a, b) => {
                if (a.all_day != b.all_day)
                    return a.all_day ? -1 : 1;
                return a.start.compare (b.start);
            });
        });
    }

    /* A local calendar's events in [from, to): repeating ones as their
     * occurrences. */
    private static void add_local_events (LocalCalendar calendar, DateTime from, DateTime to, GenericArray<EventItem> into) {
        for (uint e = 0; e < calendar.events.length; e++) {
            var event = calendar.events[e];
            if (event.recurrence == null) {
                into.add (event);
                continue;
            }
            var length = event.end.difference (event.start);
            var starts = event.recurrence.starts_between (event.start, from.add (-length), to);
            for (uint s = 0; s < starts.length; s++)
                into.add (event.occurrence_at (starts[s]));
        }
    }

    private bool calendar_visible (string key) {
        for (uint i = 0; i < this.calendars.length; i++) {
            if (this.calendars[i].key == key)
                return this.calendars[i].visible;
        }
        return !this.hidden.contains (key);
    }

    /* The mailbox owner's own calendars (local ones included): shared and
     * colleagues' calendars never make the owner busy. */
    internal bool is_own_calendar (string key) {
        if (!is_remote_key (key))
            return true;
        for (uint i = 0; i < this.remote_calendars.length; i++) {
            if (this.remote_calendars[i].key == key)
                return this.remote_calendars[i].own;
        }
        return false;
    }

    internal string color_for (string key) {
        for (uint i = 0; i < this.calendars.length; i++) {
            if (this.calendars[i].key == key)
                return this.calendars[i].color;
        }
        return "#3584e4";
    }

    private static bool event_matches (EventItem event, string query) {
        if (event.title.down ().contains (query))
            return true;
        if (event.location.down ().contains (query))
            return true;
        return event.notes.down ().contains (query);
    }

    private void open_editor (EventItem? event, DateTime? slot = null) {
        var dialog = new EventEditor (event, this, slot);
        dialog.present (get_root () as Gtk.Widget);
    }

    internal CalRef? preferred_calendar () {
        for (uint i = 0; i < this.calendars.length; i++) {
            if (this.calendars[i].key == this.preferred_key && this.calendars[i].editable)
                return this.calendars[i];
        }
        for (uint i = 0; i < this.calendars.length; i++) {
            if (this.calendars[i].editable)
                return this.calendars[i];
        }
        return null;
    }

    internal GenericArray<CalChoice> writable_choices () {
        var list = new GenericArray<CalChoice> ();
        for (uint i = 0; i < this.calendars.length; i++) {
            var calendar = this.calendars[i];
            if (!calendar.editable)
                continue;
            var name = calendar.local
                ? calendar.name
                : "%s — %s".printf (calendar.section, calendar.name);
            list.add (new CalChoice () {
                key = calendar.key,
                name = name,
                calendar_name = calendar.name,
                section = calendar.local ? _("Local") : calendar.section,
                color = calendar.color,
            });
        }
        return list;
    }

    /* Saving never waits for the network: Letter's copy changes now and the
     * server gets it from the journal (right away when online, on the next
     * sync otherwise). */
    internal async void save_editor (EventEditor editor) throws Error {
        if (editor.series_id.length > 0 && editor.scope == "series") {
            save_series (editor);
            return;
        }
        if (editor.series_id.length > 0 && editor.original_key.has_prefix ("local:")) {
            /* This occurrence only: it leaves the series as an event of its own. */
            skip_local_occurrence (editor);
            editor.event_id = "";
            editor.recurrence = null;
        }
        var key = editor.calendar_key;
        var previous = editor.original_key;
        if (key.has_prefix ("local:")) {
            write_local_event (editor, key);
            if (is_remote_key (previous) && previous != key) {
                queue_remote_delete (previous, editor.event_id);
                drop_remote_event (previous, editor.event_id);
            }
            else if (previous.has_prefix ("local:") && previous != key)
                remove_local_event (previous, editor.event_id);
            save_local ();
            rebuild_timeline ();
            return;
        }
        string account_id, calendar_id;
        if (!split_remote_key (key, out account_id, out calendar_id))
            return;
        var same = previous == key && editor.event_id.length > 0;
        var id = same ? editor.event_id : PimJournal.new_pending_id ();
        var fields = new Json.Object ();
        fields.set_string_member ("title", editor.event_title);
        fields.set_int_member ("start", editor.starts.to_unix ());
        fields.set_int_member ("end", editor.ends.to_unix ());
        fields.set_boolean_member ("all_day", editor.all_day);
        fields.set_string_member ("location", editor.place);
        /* Notes go only when edited (or for a new event). An event moving
         * between Microsoft calendars takes its full body and files along. */
        var moving_remote = is_remote_key (previous) && previous != key && editor.event_id.length > 0;
        /* Google events carry their whole notes in Letter's copy: they go
         * along as they are. Files stay with Microsoft. */
        var copy_body = moving_remote && previous.has_prefix ("graph|") && key.has_prefix ("graph|");
        if (editor.notes_changed || (!same && !copy_body))
            put_notes (fields, editor);
        if (copy_body) {
            fields.set_string_member ("copy_from", editor.event_id);
            if (editor.removed_file_ids.length > 0)
                fields.set_string_member ("skip_files", string.joinv (",", editor.removed_file_ids));
        }
        if ((!same && editor.kind.length > 0) || (same && editor.kind != editor.original_kind))
            fields.set_string_member ("kind", editor.kind);
        if (!same || editor.reminder != editor.original_reminder)
            fields.set_int_member ("reminder", editor.reminder);
        if (!same || editor.show_as != editor.original_show_as)
            fields.set_string_member ("show_as", editor.show_as);
        if (editor.attendees != editor.original_attendees)
            fields.set_string_member ("attendees", editor.attendees);
        /* A single event that starts (or stops) repeating. An occurrence on
         * its own never carries the rule. */
        if (editor.series_id.length == 0
            && ((!same && editor.recurrence != null) || (same && !Recurrence.equal (editor.recurrence, editor.original_recurrence))))
            put_rule (fields, editor.recurrence, editor.starts, editor.all_day);
        put_files (fields, editor, previous.has_prefix ("local:"), same);
        journal ().enqueue_upsert ("calendar", account_id, calendar_id, id, fields);
        if (previous.has_prefix ("local:"))
            remove_local_event (previous, editor.event_id);
        else if (is_remote_key (previous) && previous != key && editor.event_id.length > 0) {
            queue_remote_delete (previous, editor.event_id);
            drop_remote_event (previous, editor.event_id);
        }
        remember_remote_event (editor, key, id);
        save_local ();
        rebuild_timeline ();
        schedule_flush ();
    }

    internal async void delete_editor (EventEditor editor) throws Error {
        if (editor.series_id.length > 0 && editor.original_key.has_prefix ("local:")) {
            var master = find_local_event (editor.original_key, editor.series_id);
            if (editor.scope == "single")
                skip_local_occurrence (editor);
            else if (master != null && master.recurrence != null && !series_head (editor, master.start.to_unix ()))
                master.recurrence.until = day_before (editor.occurrence_start);
            else
                remove_local_event (editor.original_key, editor.series_id);
            save_local ();
            rebuild_timeline ();
            return;
        }
        if (editor.series_id.length > 0 && editor.scope == "series" && can_split_remote (editor)) {
            /* This and the later ones: the series now ends the day before. */
            var cut = editor.original_recurrence.copy ();
            cut.until = day_before (editor.occurrence_start);
            enqueue_series_rule (editor, cut);
            drop_remote_from (editor);
            save_remote_cache ();
            rebuild_timeline ();
            schedule_flush ();
            return;
        }
        if (editor.series_id.length > 0 && editor.scope == "series") {
            queue_remote_delete (editor.original_key, editor.series_id);
            for (int i = (int) this.remote_events.length - 1; i >= 0; i--) {
                if (this.remote_events[i].calendar_key == editor.original_key
                    && this.remote_events[i].series_id == editor.series_id)
                    this.remote_events.remove_index (i);
            }
            save_remote_cache ();
            rebuild_timeline ();
            schedule_flush ();
            return;
        }
        if (is_remote_key (editor.original_key)) {
            queue_remote_delete (editor.original_key, editor.event_id);
            drop_remote_event (editor.original_key, editor.event_id);
            rebuild_timeline ();
            schedule_flush ();
            return;
        }
        remove_local_event (editor.original_key, editor.event_id);
        save_local ();
        rebuild_timeline ();
    }

    /* Answers to invitations travel apart from edits, so they never fold
     * into an event update. */
    private const string RESPOND_DOMAIN = "calendar-respond";

    private const string UID_TARGET = "uid:";

    /* Mail on a Microsoft account: invitations are answered through
     * Outlook's copy of the event, as the calendar does. */
    public bool answers_invitations (Account account) {
        var ident = identity_for (account);
        if (ident == null)
            return false;
        var kind = (ident.kind ?? "").down ();
        return kind == "microsoft" || kind == "ms365" || google_calendar_account (account);
    }

    /* By Outlook's event id (meeting mail read through Graph) or else by
     * the iCalendar UID. */
    private EventItem? invited_event (Account account, string event_id, string uid) {
        var prefix = provider_prefix (account.source_uid ?? account.uid);
        for (uint pass = 0; pass < 2; pass++) {
            for (uint i = 0; i < this.remote_events.length; i++) {
                var event = this.remote_events[i];
                if (!event.calendar_key.has_prefix (prefix))
                    continue;
                if (pass == 0 && event_id.length > 0 && (event.id == event_id || event.series_id == event_id))
                    return event;
                if (pass == 1 && uid.length > 0 && event.ical_uid.down () == uid.down ())
                    return event;
            }
        }
        return null;
    }

    /* Answer mail proposing a new time: open the event with the proposal
     * ready to take. False when the event is not in the loaded calendar. */
    public bool review_proposal (Account account, Invitation invitation, string who) {
        var event = invited_event (account, invitation.graph_event_id, invitation.uid);
        if (event == null)
            return false;
        this.shown_day = start_of_day (event.start);
#if HAVE_GTK_CALENDAR_SET_DATE
        this.mini.set_date (this.shown_day);
#else
        this.mini.select_day (this.shown_day);
#endif
        rebuild_timeline ();
        cover_shown_day ();
        var dialog = new EventEditor (event, this, null);
        dialog.add_proposal (who.length > 0 ? who : _("A guest"), invitation.proposed_start, invitation.proposed_end);
        dialog.present (get_root () as Gtk.Widget);
        return true;
    }

    /* The answer Outlook holds for a mailed invitation, "" when unknown. */
    public string invitation_answer (Account account, string event_id, string uid) {
        var event = invited_event (account, event_id, uid);
        return event != null ? event.my_response : "";
    }

    /* Answer from the mail: through the journal, like the editor does.
     * Gmail: the invitation goes into Google Calendar as it was mailed (it
     * may not be there yet) and Letter mails the answer to the organiser,
     * as calendar programs do. */
    public void answer_invitation (Account account, string event_id, string uid, string response, string ics = "") {
        var account_id = account.source_uid ?? account.uid;
        var event = invited_event (account, event_id, uid);
        var ident = identity_for (account);
        if (ics.length > 0 && ident != null && google_calendar_account (account)) {
            string acc = "", calendar_id = "primary";
            if (event != null)
                split_remote_key (event.calendar_key, out acc, out calendar_id);
            var fields = new Json.Object ();
            fields.set_string_member ("response", response);
            fields.set_string_member ("ics", ics);
            fields.set_string_member ("me", (ident.email ?? account.email ?? "").down ());
            fields.set_string_member ("name", ident.effective_sender_name ());
            journal ().enqueue_upsert (RESPOND_DOMAIN, account_id, calendar_id, UID_TARGET + uid, fields);
            if (event != null)
                apply_answer (event.calendar_key, event.series_id.length > 0 ? event.series_id : event.id, response);
            else
                schedule_flush ();
            return;
        }
        if (event == null) {
            var fields = new Json.Object ();
            fields.set_string_member ("response", response);
            journal ().enqueue_upsert (RESPOND_DOMAIN, account_id, "",
                event_id.length > 0 ? event_id : UID_TARGET + uid, fields);
            schedule_flush ();
            return;
        }
        string acc, calendar_id;
        if (!split_remote_key (event.calendar_key, out acc, out calendar_id))
            return;
        /* The mail names the series or one occurrence; the editor answers
         * the series. Keep what the mail meant. */
        var target = event_id.length > 0 ? event_id
            : (event.series_id.length > 0 ? event.series_id : event.id);
        var fields = new Json.Object ();
        fields.set_string_member ("response", response);
        journal ().enqueue_upsert (RESPOND_DOMAIN, account_id, calendar_id, target, fields);
        apply_answer (event.calendar_key, target, response);
    }

    private void apply_answer (string key, string target, string response) {
        for (uint i = 0; i < this.remote_events.length; i++) {
            var event = this.remote_events[i];
            if (event.calendar_key == key && (event.id == target || event.series_id == target))
                event.my_response = response;
        }
        save_remote_cache ();
        if (this.opened)
            rebuild_timeline ();
        schedule_flush ();
    }

    /* The mailbox owner answers an invitation: Letter shows it now, the
     * journal tells Outlook (which tells the organiser). A series is
     * answered as a whole. */
    internal void respond_editor (EventEditor editor, string response) {
        string account_id, calendar_id;
        if (!split_remote_key (editor.original_key, out account_id, out calendar_id))
            return;
        var target = editor.series_id.length > 0 ? editor.series_id : editor.event_id;
        var fields = new Json.Object ();
        fields.set_string_member ("response", response);
        journal ().enqueue_upsert (RESPOND_DOMAIN, account_id, calendar_id, target, fields);
        apply_answer (editor.original_key, target, response);
    }

    /* "rule": the Graph pattern (JSON) or "" to stop repeating; timed
     * series travel in local wall-clock time. */
    private static void put_rule (Json.Object fields, Recurrence? rule, DateTime start, bool all_day) {
        if (rule == null) {
            fields.set_string_member ("recurrence", "");
            return;
        }
        var zone = LetterGraph.Client.series_zone ();
        fields.set_string_member ("recurrence", Json.to_string (wrap_json (rule.to_graph (start, zone)), false));
        fields.set_boolean_member ("wall_clock", !all_day);
    }

    /* The local series stops showing this occurrence. */
    private void skip_local_occurrence (EventEditor editor) {
        var master = find_local_event (editor.original_key, editor.series_id);
        if (master == null || master.recurrence == null || editor.occurrence_start == null)
            return;
        var skip = master.recurrence.skip;
        skip += editor.occurrence_start.format ("%Y-%m-%d");
        master.recurrence.skip = skip;
    }

    private EventItem? find_local_event (string key, string id) {
        if (!key.has_prefix ("local:"))
            return null;
        var local = find_local (key.substring (6));
        if (local == null)
            return null;
        for (uint i = 0; i < local.events.length; i++) {
            if (local.events[i].id == id)
                return local.events[i];
        }
        return null;
    }

    /* Every event of the series: the edit moves the series by as much as
     * this occurrence moved, and a new rule replaces the old one. */
    private void save_series (EventEditor editor) {
        if (editor.original_key.has_prefix ("local:")) {
            var master = find_local_event (editor.original_key, editor.series_id);
            if (master != null && master.recurrence != null && !series_head (editor, master.start.to_unix ())) {
                split_local_series (editor, master);
                return;
            }
        } else if (can_split_remote (editor)) {
            split_remote_series (editor);
            return;
        }
        whole_series (editor);
    }

    /* The occurrence being edited is the first of its series. */
    private static bool series_head (EventEditor editor, int64 series_start) {
        return editor.occurrence_start == null || series_start <= 0
            || same_day (editor.occurrence_start, new DateTime.from_unix_local (series_start));
    }

    private static string day_before (DateTime? day) {
        return (day ?? new DateTime.now_local ()).add_days (-1).format ("%Y-%m-%d");
    }

    /* A Microsoft series Letter can end early: its rule is known and this
     * is not its first event. */
    private static bool can_split_remote (EventEditor editor) {
        return is_remote_key (editor.original_key) && editor.original_recurrence != null
            && editor.original_recurrence.editable && editor.series_start > 0
            && !series_head (editor, editor.series_start);
    }

    /* The old series stops the day before; the edited occurrence starts a
     * new one with the new details (or stands alone). */
    private void split_local_series (EventEditor editor, EventItem master) {
        var occurrence_day = editor.occurrence_start.format ("%Y-%m-%d");
        var next_rule = editor.recurrence != null ? editor.recurrence.copy () : null;
        if (next_rule != null) {
            string[] later = {};
            foreach (var day in next_rule.skip) {
                if (day >= occurrence_day)
                    later += day;
            }
            next_rule.skip = later;
        }
        master.recurrence.until = day_before (editor.occurrence_start);
        var local = find_local (editor.original_key.substring (6));
        if (local == null)
            return;
        var next = new EventItem () {
            id = Uuid.string_random (),
            calendar_key = editor.original_key,
            title = editor.event_title,
            start = editor.starts,
            end = editor.ends,
            all_day = editor.all_day,
            location = editor.place,
            notes = editor.notes_text,
            notes_html = editor.notes_html,
            kind = editor.kind,
            reminder = editor.reminder,
            show_as = editor.show_as,
            recurrence = next_rule,
        };
        store_local_files (next, editor);
        local.events.add (next);
        save_local ();
        rebuild_timeline ();
    }

    private void split_remote_series (EventEditor editor) {
        string account_id, calendar_id;
        if (!split_remote_key (editor.original_key, out account_id, out calendar_id))
            return;
        var cut = editor.original_recurrence.copy ();
        cut.until = day_before (editor.occurrence_start);
        enqueue_series_rule (editor, cut);
        drop_remote_from (editor);
        var id = PimJournal.new_pending_id ();
        var fields = new Json.Object ();
        fields.set_string_member ("title", editor.event_title);
        fields.set_int_member ("start", editor.starts.to_unix ());
        fields.set_int_member ("end", editor.ends.to_unix ());
        fields.set_boolean_member ("all_day", editor.all_day);
        fields.set_string_member ("location", editor.place);
        /* The new series keeps the old one's body and files unless edited
         * (Google's notes are all in Letter's copy already). */
        if (editor.notes_changed || editor.original_key.has_prefix ("google|"))
            put_notes (fields, editor);
        else
            fields.set_string_member ("copy_from", editor.series_id);
        if (editor.removed_file_ids.length > 0)
            fields.set_string_member ("skip_files", string.joinv (",", editor.removed_file_ids));
        if (editor.kind.length > 0)
            fields.set_string_member ("kind", editor.kind);
        fields.set_int_member ("reminder", editor.reminder);
        fields.set_string_member ("show_as", editor.show_as);
        if (editor.attendees.length > 0)
            fields.set_string_member ("attendees", editor.attendees);
        if (editor.recurrence != null)
            put_rule (fields, editor.recurrence, editor.starts, editor.all_day);
        put_files (fields, editor, false, false);
        journal ().enqueue_upsert ("calendar", account_id, calendar_id, id, fields);
        var event = new EventItem () {
            id = id,
            calendar_key = editor.original_key,
            title = editor.event_title,
            start = editor.starts,
            end = editor.ends,
            all_day = editor.all_day,
            location = editor.place,
            notes = editor.notes_text,
            kind = editor.kind,
            reminder = editor.reminder,
            show_as = editor.show_as,
            recurrence = editor.recurrence,
            attendees = editor.attendees,
        };
        this.remote_events.add (event);
        save_remote_cache ();
        rebuild_timeline ();
        schedule_flush ();
    }

    /* A new rule for the Microsoft series (here: an earlier end). */
    private void enqueue_series_rule (EventEditor editor, Recurrence rule) {
        string account_id, calendar_id;
        if (!split_remote_key (editor.original_key, out account_id, out calendar_id))
            return;
        var fields = new Json.Object ();
        fields.set_boolean_member ("series", true);
        var first = new DateTime.from_unix_local (editor.series_start);
        var zone = LetterGraph.Client.series_zone ();
        fields.set_string_member ("recurrence", Json.to_string (wrap_json (rule.to_graph (first, zone)), false));
        journal ().enqueue_upsert ("calendar", account_id, calendar_id, editor.series_id, fields);
    }

    /* Letter's copy: occurrences from this one on go now. */
    private void drop_remote_from (EventEditor editor) {
        var from = editor.occurrence_start.to_unix ();
        for (int i = (int) this.remote_events.length - 1; i >= 0; i--) {
            var event = this.remote_events[i];
            if (event.calendar_key == editor.original_key && event.series_id == editor.series_id
                && event.start.to_unix () >= from)
                this.remote_events.remove_index (i);
        }
    }

    /* From the first event: the whole series changes. */
    private void whole_series (EventEditor editor) {
        var key = editor.original_key;
        var occurrence = editor.occurrence_start ?? editor.starts;
        var moved = editor.starts.difference (occurrence);
        var length = editor.ends.difference (editor.starts);
        var times_changed = moved != 0 || (editor.occurrence_end != null && editor.ends.difference (editor.occurrence_end) != 0);
        var rule_changed = !Recurrence.equal (editor.recurrence, editor.original_recurrence);
        if (key.has_prefix ("local:")) {
            var master = find_local_event (key, editor.series_id);
            if (master == null)
                return;
            if (editor.recurrence == null) {
                /* No longer repeating: the event stays where it was edited. */
                master.start = editor.starts;
                master.end = editor.ends;
            } else {
                master.start = master.start.add (moved);
                master.end = master.start.add (length);
            }
            master.recurrence = editor.recurrence;
            master.title = editor.event_title;
            master.all_day = editor.all_day;
            master.location = editor.place;
            master.notes = editor.notes_text;
            master.notes_html = editor.notes_html;
            store_local_files (master, editor);
            master.kind = editor.kind;
            master.reminder = editor.reminder;
            master.show_as = editor.show_as;
            save_local ();
            rebuild_timeline ();
            return;
        }
        string account_id, calendar_id;
        if (!split_remote_key (key, out account_id, out calendar_id))
            return;
        var fields = new Json.Object ();
        fields.set_boolean_member ("series", true);
        fields.set_string_member ("title", editor.event_title);
        fields.set_string_member ("location", editor.place);
        if (editor.notes_changed)
            put_notes (fields, editor);
        if (editor.kind != editor.original_kind)
            fields.set_string_member ("kind", editor.kind);
        if (editor.reminder != editor.original_reminder)
            fields.set_int_member ("reminder", editor.reminder);
        if (editor.show_as != editor.original_show_as)
            fields.set_string_member ("show_as", editor.show_as);
        if (editor.attendees != editor.original_attendees)
            fields.set_string_member ("attendees", editor.attendees);
        var first = editor.series_start > 0 ? new DateTime.from_unix_local (editor.series_start).add (moved) : editor.starts;
        var day_moved = editor.series_start > 0 && !same_day (first, new DateTime.from_unix_local (editor.series_start));
        if (editor.series_start > 0 && (times_changed || rule_changed)) {
            fields.set_int_member ("start", first.to_unix ());
            fields.set_int_member ("end", first.add (length).to_unix ());
            fields.set_boolean_member ("all_day", editor.all_day);
            fields.set_boolean_member ("wall_clock", !editor.all_day);
        }
        /* Weekly and monthly rules name the day: a series that moves day
         * gets its rule again. */
        if (rule_changed || (day_moved && editor.recurrence != null && editor.recurrence.editable))
            put_rule (fields, editor.recurrence, first, editor.all_day);
        put_files (fields, editor, false, true);
        journal ().enqueue_upsert ("calendar", account_id, calendar_id, editor.series_id, fields);
        /* Letter's copy now; a new rule shows its days after the sync. */
        for (uint i = 0; i < this.remote_events.length; i++) {
            var event = this.remote_events[i];
            if (event.calendar_key != key || event.series_id != editor.series_id)
                continue;
            event.title = editor.event_title;
            event.location = editor.place;
            event.notes = editor.notes_text;
            event.kind = editor.kind;
            event.reminder = editor.reminder;
            event.show_as = editor.show_as;
            event.attendees = editor.attendees;
            event.all_day = editor.all_day;
            if (times_changed) {
                event.start = event.start.add (moved);
                event.end = event.start.add (length);
            }
            event.recurrence = editor.recurrence;
            if (editor.series_start > 0) {
                event.series_start = first.to_unix ();
                event.series_end = first.add (length).to_unix ();
            }
        }
        save_remote_cache ();
        rebuild_timeline ();
        schedule_flush ();
    }

    private void queue_remote_delete (string key, string event_id) {
        if (event_id.length == 0)
            return;
        string account_id, calendar_id;
        if (!split_remote_key (key, out account_id, out calendar_id))
            return;
        journal ().enqueue_delete ("calendar", account_id, calendar_id, event_id);
    }

    /* ---------- reminders ---------- */

    /* Desktop reminders for local calendars and the user's own Microsoft
     * calendars (not colleagues' shared ones), when shown in the sidebar. Checked every 30 s while
     * Letter runs; a reminder whose moment passed while Letter was closed
     * still shows if the event has not started yet. */
    private void start_reminders () {
        if (this.reminder_timer != 0)
            return;
        load_fired_reminders ();
        check_reminders ();
        this.reminder_timer = Timeout.add_seconds (30, () => {
            if (!this.alive) {
                this.reminder_timer = 0;
                return Source.REMOVE;
            }
            check_reminders ();
            return Source.CONTINUE;
        });
    }

    private void check_reminders () {
        var now = new DateTime.now_local ().to_unix ();
        check_snoozed (now);
        var due = new GenericArray<EventItem> ();
        var today = new DateTime.now_local ();
        /* Reminders reach at most a week (and a day) ahead. */
        var local = new GenericArray<EventItem> ();
        for (uint i = 0; i < this.local_calendars.length; i++)
            add_local_events (this.local_calendars[i], today.add_days (-2), today.add_days (9), local);
        for (uint e = 0; e < local.length; e++)
            collect_due (local[e], now, due);
        var own = new HashTable<string, bool> (str_hash, str_equal);
        for (uint i = 0; i < this.remote_calendars.length; i++) {
            if (this.remote_calendars[i].own)
                own.set (this.remote_calendars[i].key, true);
        }
        for (uint i = 0; i < this.remote_events.length; i++) {
            if (own.contains (this.remote_events[i].calendar_key))
                collect_due (this.remote_events[i], now, due);
        }
        if (due.length == 0)
            return;
        for (uint i = 0; i < due.length; i++) {
            this.fired_reminders.set (reminder_key (due[i]), due[i].start.to_unix ());
            notify_reminder (due[i]);
        }
        save_fired_reminders ();
    }

    private void notify_reminder (EventItem event) {
        var settings = new Settings (Config.APP_ID);
        if (!settings.get_boolean ("event-notifications"))
            return;
        var app = GLib.Application.get_default () as Application;
        var body = reminder_body (event);
        /* Which calendar it comes from, as in the sidebar. */
        var source = reminder_source (event.calendar_key);
        if (source.length > 0)
            body = "%s\n%s".printf (body, source);
        app?.show_calendar_reminder (event.title, body, EVENT_TOKEN + event_key (event));
    }

    /* The sidebar may not be built yet at startup: read the stores too. */
    private string reminder_source (string key) {
        if (key.has_prefix ("local:")) {
            var local = find_local (key.substring (6));
            return local != null ? local.name : "";
        }
        for (uint i = 0; i < this.remote_calendars.length; i++) {
            var remote = this.remote_calendars[i];
            if (remote.key != key)
                continue;
            if (remote.section.length == 0)
                return remote.name;
            return "%s — %s".printf (remote.section, remote.name);
        }
        return "";
    }

    private const string EVENT_TOKEN = "event\x1f";

    /* One occurrence of one event. */
    private static string event_key (EventItem event) {
        return "%s|%s|%s".printf (event.calendar_key, event.id, event.start.to_unix ().to_string ());
    }

    private EventItem? event_by_key (string key) {
        var parts = key.split ("|");
        int64 when = 0;
        if (parts.length > 0)
            int64.try_parse (parts[parts.length - 1], out when);
        var around = new DateTime.from_unix_local (when);
        var local = new GenericArray<EventItem> ();
        for (uint i = 0; i < this.local_calendars.length; i++)
            add_local_events (this.local_calendars[i], around.add_days (-1), around.add_days (2), local);
        for (uint e = 0; e < local.length; e++) {
            if (event_key (local[e]) == key)
                return local[e];
        }
        for (uint i = 0; i < this.remote_events.length; i++) {
            if (event_key (this.remote_events[i]) == key)
                return this.remote_events[i];
        }
        return null;
    }

    /* Snoozes that came due; an event that ended or vanished just goes. */
    private void check_snoozed (int64 now) {
        /* Own copies: removing an entry frees the table's key string, and
         * the event lookup after it compared freed memory (snoozes vanished). */
        string[] came_due = {};
        this.snoozed_reminders.foreach ((key, at) => {
            if (at != null && now >= at)
                came_due += key;
        });
        if (came_due.length == 0)
            return;
        foreach (var key in came_due) {
            this.snoozed_reminders.remove (key);
            var event = event_by_key (key);
            if (event != null && event.end.to_unix () > now && calendar_visible (event.calendar_key))
                notify_reminder (event);
        }
        save_fired_reminders ();
    }

    /* From the notification: View opens the event, Snooze asks when. */
    public void reminder_action (string kind, string token) {
        ensure_open ();
        if (!token.has_prefix (EVENT_TOKEN))
            return;
        var key = token.substring (EVENT_TOKEN.length);
        var event = event_by_key (key);
        if (event == null) {
            var window = get_root () as Window;
            window?.show_toast (_("This event is no longer in the calendar."));
            return;
        }
        if (kind == "snooze") {
            ask_snooze.begin (event, key);
            return;
        }
        this.shown_day = start_of_day (event.start);
#if HAVE_GTK_CALENDAR_SET_DATE
        this.mini.set_date (this.shown_day);
#else
        this.mini.select_day (this.shown_day);
#endif
        rebuild_timeline ();
        cover_shown_day ();
        open_editor (event);
    }

    private async void ask_snooze (EventItem event, string key) {
        var parent = get_root () as Gtk.Widget;
        if (parent == null)
            return;
        var alert = new Adw.AlertDialog (_("Remind me again"), event.title);
        /* Stacked buttons show last-added on top: add from the bottom up,
         * so the list reads 5 min, 10 min, … with Cancel last. */
        var now = new DateTime.now_local ().to_unix ();
        var start = event.start.to_unix ();
        alert.add_response ("cancel", _("Cancel"));
        if (!event.all_day && start > now + 60)
            alert.add_response ("start", _("At the start"));
        alert.add_response ("60", _("In 1 hour"));
        alert.add_response ("30", _("In 30 minutes"));
        alert.add_response ("10", _("In 10 minutes"));
        alert.add_response ("5", _("In 5 minutes"));
        alert.prefer_wide_layout = false;
        alert.close_response = "cancel";
        alert.default_response = "10";
        var response = yield alert.choose (parent, null);
        if (response == "cancel" || !this.alive)
            return;
        int64 at = response == "start" ? start : now + int64.parse (response) * 60;
        this.snoozed_reminders.set (key, at);
        save_fired_reminders ();
    }

    private void collect_due (EventItem event, int64 now, GenericArray<EventItem> due) {
        if (event.reminder < 0 || event.start == null)
            return;
        /* A hidden calendar keeps quiet: what is not on screen does not ring. */
        if (!calendar_visible (event.calendar_key))
            return;
        var start = event.start.to_unix ();
        var at = start - (int64) event.reminder * 60;
        /* All-day events stay worth a reminder until the day is over. */
        var until = event.all_day ? event.end.to_unix () : start + 60;
        if (now < at || now > until)
            return;
        if (this.fired_reminders.contains (reminder_key (event)))
            return;
        due.add (event);
    }

    private static string reminder_key (EventItem event) {
        return "%s|%s|%s|%d".printf (event.calendar_key, event.id, event.start.to_unix ().to_string (), event.reminder);
    }

    private static string reminder_body (EventItem event) {
        var now = new DateTime.now_local ();
        string when;
        if (event.all_day) {
            when = same_day (event.start, now) ? _("Today, all day")
                : same_day (event.start, now.add_days (1)) ? _("Tomorrow, all day")
                : event.start.format ("%a %e %b");
        } else {
            var range = "%s – %s".printf (event.start.format ("%H:%M"), event.end.format ("%H:%M"));
            when = same_day (event.start, now) ? range
                : same_day (event.start, now.add_days (1)) ? _("Tomorrow, %s").printf (range)
                : "%s, %s".printf (event.start.format ("%a %e %b"), range);
        }
        if (event.location.length > 0)
            return "%s · %s".printf (when, event.location);
        return when;
    }

    private static string reminders_path () {
        return Path.build_filename (Environment.get_user_data_dir (), "letter", "calendar-reminders.json");
    }

    private void load_fired_reminders () {
        this.fired_reminders = new HashTable<string, int64?> (str_hash, str_equal);
        this.snoozed_reminders = new HashTable<string, int64?> (str_hash, str_equal);
        try {
            var parser = new Json.Parser ();
            parser.load_from_file (reminders_path ());
            var root = parser.get_root ();
            if (root == null || root.get_node_type () != Json.NodeType.OBJECT)
                return;
            var top = root.get_object ();
            read_times (top.has_member ("fired") ? top.get_object_member ("fired") : top, this.fired_reminders);
            if (top.has_member ("snoozed"))
                read_times (top.get_object_member ("snoozed"), this.snoozed_reminders);
        } catch (Error e) {
            /* First run: nothing fired yet. */
        }
    }

    private static void read_times (Json.Object from, HashTable<string, int64?> into) {
        foreach (var key in from.get_members ()) {
            var node = from.get_member (key);
            if (node.get_node_type () == Json.NodeType.VALUE && node.get_value_type () == typeof (int64))
                into.set (key, node.get_int ());
        }
    }

    /* Keeps two days of history: enough to never repeat one. */
    private void save_fired_reminders () {
        var horizon = new DateTime.now_local ().add_days (-2).to_unix ();
        var fired = new Json.Object ();
        this.fired_reminders.foreach ((key, start) => {
            if (start >= horizon)
                fired.set_int_member (key, start);
        });
        var snoozed = new Json.Object ();
        this.snoozed_reminders.foreach ((key, at) => snoozed.set_int_member (key, at));
        var top = new Json.Object ();
        top.set_object_member ("fired", fired);
        top.set_object_member ("snoozed", snoozed);
        var node = new Json.Node (Json.NodeType.OBJECT);
        node.set_object (top);
        var generator = new Json.Generator ();
        generator.set_root (node);
        try {
            DirUtils.create_with_parents (Path.get_dirname (reminders_path ()), 0700);
            FileUtils.set_contents (reminders_path (), generator.to_data (null));
        } catch (Error e) {
            warning ("Calendar reminders: %s", e.message);
        }
    }

    /* ---------- pending changes ---------- */

    private PimJournal journal () {
        if (this.pending == null) {
            this.pending = new PimJournal (
                Path.build_filename (Environment.get_user_data_dir (), "letter", "calendar-pending.json"));
            this.pending.load ();
        }
        return this.pending;
    }

    internal bool is_unsynced (EventItem event) {
        if (PimJournal.is_pending_id (event.id))
            return true;
        string account_id, calendar_id;
        if (!split_remote_key (event.calendar_key, out account_id, out calendar_id))
            return false;
        return journal ().has_item ("calendar", account_id, event.id)
            || (event.series_id.length > 0 && journal ().has_item ("calendar", account_id, event.series_id));
    }

    /* A short pause first, so a quick series of edits goes as one request. */
    private void schedule_flush () {
        if (this.flush_timer != 0)
            Source.remove (this.flush_timer);
        this.flush_timer = Timeout.add_seconds (3, () => {
            this.flush_timer = 0;
            flush_pending.begin ();
            return Source.REMOVE;
        });
    }

    /* Send what is due, one change at a time. Network trouble leaves the
     * change for later; a refusal from Microsoft drops it and brings the
     * server's copy back. Returns when nothing more is due now. */
    private async void flush_pending () {
        if (this.flushing)
            return;
        this.flushing = true;
        var pending = journal ();
        var refused = new GenericArray<string> ();
        var refused_google = false;
        /* Series changes: Outlook decides the occurrences, so ask again. */
        var reshaped = false;
        while (this.alive) {
            var op = pending.next_due (get_monotonic_time ());
            if (op == null)
                break;
            var ident = identity_by_id (op.account_id);
            if (ident == null) {
                /* Account gone or not loaded yet: nothing to send it with. */
                pending.defer (op, "no account", get_monotonic_time ());
                continue;
            }
            if (copy_waits_for (op)) {
                pending.defer (op, "waits for the copy", get_monotonic_time ());
                continue;
            }
            pending.begin (op);
            Error? err = null;
            var progress = new PushProgress ();
            SourceFunc resume = flush_pending.callback;
            new Thread<void*> ("letter-calendar-push", () => {
                try {
                    push_op (ident, op, progress);
                } catch (Error e) {
                    err = e;
                }
                Idle.add (() => {
                    resume ();
                    return Source.REMOVE;
                });
                return null;
            });
            yield;
            /* What reached Microsoft stays done even if a later step
             * failed: a created event is updated next time, not created
             * again, and sent files are not sent twice. */
            if (progress.created.length > 0 && op.is_create) {
                var old_id = op.item_id;
                pending.rekey ("calendar", op.account_id, old_id, progress.created);
                rekey_remote_event (op.account_id, old_id, progress.created);
            }
            foreach (var member in progress.sent)
                op.fields.remove_member (member);
            if (progress.copied.length > 0) {
                var skip = op.fields.has_member ("skip_files") ? op.fields.get_string_member ("skip_files") : "";
                foreach (var copied in progress.copied)
                    skip += (skip.length > 0 ? "," : "") + copied;
                op.fields.set_string_member ("skip_files", skip);
            }
            if (err == null) {
                reshaped = reshaped || op.action == "delete" || op.fields.has_member ("recurrence")
                    || op.fields.has_member ("series") || op.fields.has_member ("ics");
                pending.done (op);
                continue;
            }
            var status = http_status (err.message);
            if (op.action == "delete" && status == 404) {
                pending.done (op);
                continue;
            }
            if (op.domain == RESPOND_DOMAIN && status == 404) {
                pending.done (op);
                (get_root () as Window)?.show_toast (ident.is_goa_google ()
                    ? _("This invitation is not in your Google calendar, so the answer was not sent.")
                    : _("This invitation is not in your Outlook calendar, so the answer was not sent."));
                continue;
            }
            if (status >= 400 && status < 500 && status != 401 && status != 408 && status != 429) {
                warning ("Calendar change refused (%u): %s", status, err.message);
                refused.add (op.fields.has_member ("title") ? op.fields.get_string_member ("title") : "");
                refused_google = refused_google || ident.is_goa_google ();
                if (op.is_create)
                    drop_remote_event_by_id (op.account_id, op.item_id);
                pending.done (op);
                continue;
            }
            debug ("Calendar change waits: %s", err.message);
            pending.defer (op, err.message, get_monotonic_time ());
        }
        this.flushing = false;
        if (refused.length > 0 && this.alive) {
            var window = get_root () as Window;
            if (refused_google && refused.length == 1 && refused[0].length > 0)
                window?.show_toast (_("Google refused the change to “%s”; its calendar copy is shown again.").printf (refused[0]));
            else if (refused_google)
                window?.show_toast (_("Google refused some calendar changes; its copy is shown again."));
            else if (refused.length == 1 && refused[0].length > 0)
                window?.show_toast (_("Microsoft refused the change to “%s”; its calendar copy is shown again.").printf (refused[0]));
            else
                window?.show_toast (_("Microsoft refused some calendar changes; its copy is shown again."));
            if (this.opened)
                refresh_system.begin ();
        }
        if (this.opened)
            rebuild_timeline ();
        if (reshaped && this.opened && refused.length == 0)
            refresh_system.begin ();
    }

    /* What one push got done (filled on the worker thread). */
    private class PushProgress {
        public string created = "";
        public string[] sent = {};
        public string[] copied = {};
    }

    /* Runs on a worker thread. */
    private static void push_op (IdentityAccount ident, PimOp op, PushProgress progress) throws Error {
        if (ident.is_goa_google ()) {
            push_google_op (ident, op, progress);
            return;
        }
        var token = IdentityOAuth.ensure_microsoft_graph_access_sync (ident);
        var client = new LetterGraph.Client (token);
        if (op.domain == RESPOND_DOMAIN) {
            var target = op.item_id;
            /* Answered from the mail before Letter saw the event. */
            if (target.has_prefix (UID_TARGET)) {
                target = client.find_event_by_uid_sync (target.substring (UID_TARGET.length), null);
                if (target == null)
                    throw new IOError.NOT_FOUND ("Invitation not in the calendar: HTTP 404 ");
            }
            client.respond_event_sync (target, op.fields.get_string_member ("response"), null);
            return;
        }
        if (op.action == "delete") {
            client.delete_calendar_event_sync (op.item_id, null);
            return;
        }
        var f = op.fields;
        /* Moving between calendars (or splitting a series): the new event
         * takes the old one's full body and files. */
        string? notes = f.has_member ("notes") ? f.get_string_member ("notes") : null;
        LetterGraph.EventBody? source = null;
        if (f.has_member ("copy_from")) {
            source = client.fetch_event_body_sync (f.get_string_member ("copy_from"), null);
            if (notes == null && op.is_create)
                notes = source.is_html ? LetterGraph.Client.HTML_NOTES + source.content : source.content;
        }
        string? attendees = f.has_member ("attendees") ? f.get_string_member ("attendees") : null;
        var has_files = source != null && source.files.length > 0;
        foreach (var member in f.get_members ())
            has_files = has_files || member.has_prefix (FILE_MEMBER) || member.has_prefix (DROP_MEMBER);
        /* Outlook mails invitations and updates as soon as the event
         * changes: files go first, so the mail carries them. A new meeting
         * is created without its guests, who are added at the end. */
        var invite_later = op.is_create && has_files && attendees != null && attendees.length > 0;
        if (!op.is_create)
            send_files (client, op.item_id, f, source, progress);
        var all_day = f.has_member ("all_day") && f.get_boolean_member ("all_day");
        int? reminder = null;
        if (f.has_member ("reminder"))
            reminder = (int) f.get_int_member ("reminder");
        var timed = f.has_member ("start") && f.has_member ("end");
        var saved = client.save_calendar_event_sync (
            op.container_id,
            op.is_create ? null : op.item_id,
            !op.is_create,
            f.has_member ("title") ? f.get_string_member ("title") : "",
            timed ? new DateTime.from_unix_local (f.get_int_member ("start")) : null,
            timed ? new DateTime.from_unix_local (f.get_int_member ("end")) : null,
            all_day,
            f.has_member ("location") ? f.get_string_member ("location") : "",
            notes,
            f.has_member ("kind") ? f.get_string_member ("kind") : null,
            reminder,
            f.has_member ("show_as") ? f.get_string_member ("show_as") : null,
            f.has_member ("recurrence") ? f.get_string_member ("recurrence") : null,
            f.has_member ("wall_clock") && f.get_boolean_member ("wall_clock"),
            invite_later ? null : attendees,
            null
        );
        if (!op.is_create)
            return;
        progress.created = saved;
        if (saved.length == 0)
            return;
        send_files (client, saved, f, source, progress);
        if (invite_later)
            client.set_event_attendees_sync (saved, attendees, null);
    }

    /* Runs on a worker thread. Google keeps no files here: file members
     * are let go, and the notes travel in the fields. */
    private static void push_google_op (IdentityAccount ident, PimOp op, PushProgress progress) throws Error {
        var client = new LetterGoogle.Client (IdentityOAuth.ensure_access_token_sync (ident));
        if (op.domain == RESPOND_DOMAIN && op.fields.has_member ("ics")) {
            answer_google_mail (client, ident, op);
            return;
        }
        if (op.domain == RESPOND_DOMAIN) {
            var calendar_id = op.container_id.length > 0 ? op.container_id : "primary";
            var target = op.item_id;
            if (target.has_prefix (UID_TARGET)) {
                target = client.find_event_by_uid_sync (target.substring (UID_TARGET.length), out calendar_id, null);
                if (target == null)
                    throw new IOError.NOT_FOUND ("Invitation not in the calendar: HTTP 404 ");
            }
            client.respond_sync (calendar_id, target, op.fields.get_string_member ("response"), null);
            return;
        }
        if (op.action == "delete") {
            client.delete_event_sync (op.container_id, op.item_id, null);
            return;
        }
        var saved = client.save_event_sync (op.container_id, op.is_create ? null : op.item_id, op.fields, null);
        foreach (var member in op.fields.get_members ()) {
            if (member.has_prefix (FILE_MEMBER) || member.has_prefix (DROP_MEMBER))
                progress.sent += member;
        }
        if (op.is_create)
            progress.created = saved;
    }

    /* A Gmail invitation answered from the mail (worker thread): the event
     * goes into the calendar with the answer, then the organiser gets the
     * iTIP reply. A failed mail retries both; the calendar step repeats
     * harmlessly. */
    private static void answer_google_mail (LetterGoogle.Client client, IdentityAccount ident, PimOp op) throws Error {
        var f = op.fields;
        var ics = f.get_string_member ("ics");
        var response = f.get_string_member ("response");
        var me = f.has_member ("me") ? f.get_string_member ("me") : (ident.email ?? "");
        /* Unanswered first: Google hides an invitation from an unknown
         * sender until the answer changes, and the change shows it. */
        var body = CalendarStore.google_import_body (ics, me, "", LetterGoogle.Client.local_zone ());
        if (body == null)
            throw new IOError.INVALID_ARGUMENT ("Unreadable invitation: HTTP 400 ");
        /* Already in the calendar, maybe hidden (Gmail adds invitations
         * itself and hides those from unknown senders): answer that copy.
         * Importing over it is refused (eventTypeRestriction). A calendar
         * the organiser's mail no longer needs: when Google refuses for
         * good, the answer is still mailed, then the refusal reported. */
        Error? refused = null;
        try {
            var calendar_id = op.container_id.length > 0 ? op.container_id : "primary";
            string found_calendar;
            var event_id = client.find_event_by_uid_sync (body.get_string_member ("iCalUID"), out found_calendar, null);
            if (event_id != null)
                calendar_id = found_calendar;
            else
                event_id = client.import_event_sync (calendar_id, body, null);
            if (event_id.length > 0)
                client.respond_sync (calendar_id, event_id, response, null, false);
        } catch (Error e) {
            if (!Mail.MutationErrors.is_permanent (e))
                throw e;
            refused = e;
        }

        var organizer = CalendarStore.organizer_of (ics);
        var reply = CalendarStore.reply_ics (ics, me, response);
        if (organizer.length == 0 || organizer == me || reply == null) {
            if (refused != null)
                throw refused;
            return;
        }
        var summary = body.get_string_member ("summary");
        var name = f.has_member ("name") ? f.get_string_member ("name") : "";
        var who = name.length > 0 ? name : me;
        string subject, plain;
        switch (response) {
        case "accepted":
            subject = _("Accepted: %s").printf (summary);
            plain = _("%s has accepted this invitation.").printf (who);
            break;
        case "tentativelyAccepted":
            subject = _("Tentative: %s").printf (summary);
            plain = _("%s might attend.").printf (who);
            break;
        default:
            subject = _("Declined: %s").printf (summary);
            plain = _("%s has declined this invitation.").printf (who);
            break;
        }
        var rfc822 = LetterSmtp.MimeBuilder.build_imip_reply (name, me, organizer, subject, plain, reply);
        var recipients = new GenericArray<string> ();
        recipients.add (organizer);
        ImapMailBackend.send_raw_sync (ident, me, recipients, rfc822, null);
        if (refused != null)
            throw refused;
    }

    /* Op members for an event's files: "file:<key>" to add, "drop:<id>" to remove. */
    private const string FILE_MEMBER = "file:";
    private const string DROP_MEMBER = "drop:";

    /* Runs on a worker thread: copied files, removals, then new files. */
    private static void send_files (LetterGraph.Client client, string event_id, Json.Object f,
                                    LetterGraph.EventBody? source, PushProgress progress) throws Error {
        if (source != null) {
            var skip = f.has_member ("skip_files") ? f.get_string_member ("skip_files").split (",") : new string[0];
            foreach (var file in source.files) {
                if (file.data == null || file.id in skip)
                    continue;
                client.add_event_attachment_sync (event_id, file.name, file.mime, file.data,
                    file.is_inline, file.content_id.length > 0 ? file.content_id : null, null);
                progress.copied += file.id;
            }
        }
        foreach (var member in f.get_members ()) {
            if (member.has_prefix (DROP_MEMBER)) {
                try {
                    client.delete_event_attachment_sync (event_id, member.substring (DROP_MEMBER.length), null);
                } catch (Error e) {
                    if (http_status (e.message) != 404)
                        throw e;
                }
                progress.sent += member;
                continue;
            }
            if (!member.has_prefix (FILE_MEMBER))
                continue;
            var file = f.get_object_member (member);
            var path = file.has_member ("path") ? file.get_string_member ("path") : "";
            if (FileUtils.test (path, FileTest.EXISTS)) {
                uint8[] raw;
                FileUtils.get_data (path, out raw);
                client.add_event_attachment_sync (event_id,
                    file.has_member ("name") ? file.get_string_member ("name") : "file",
                    file.has_member ("mime") ? file.get_string_member ("mime") : "application/octet-stream",
                    new Bytes.take ((owned) raw),
                    file.has_member ("inline") && file.get_boolean_member ("inline"),
                    file.has_member ("content_id") ? file.get_string_member ("content_id") : null,
                    null);
                FileUtils.unlink (path);
            }
            progress.sent += member;
        }
    }

    /* A delete must wait while a copy still needs the event's body. */
    private bool copy_waits_for (PimOp op) {
        if (op.domain != "calendar" || op.action != "delete")
            return false;
        var pending = journal ();
        for (uint i = 0; i < pending.length; i++) {
            var other = pending.get_op (i);
            if (other != op && other.account_id == op.account_id && other.fields.has_member ("copy_from")
                && other.fields.get_string_member ("copy_from") == op.item_id)
                return true;
        }
        return false;
    }

    private static uint http_status (string message) {
        var at = message.index_of (" HTTP ");
        if (at < 0)
            return 0;
        uint64 code = 0;
        if (!uint64.try_parse (message.substring (at + 6, 3), out code, null, 10))
            return 0;
        return (uint) code;
    }

    private void rekey_remote_event (string account_id, string old_id, string new_id) {
        var prefix = provider_prefix (account_id);
        /* A refresh during the create may already have brought the server
         * copy: then the placeholder just goes. */
        for (uint i = 0; i < this.remote_events.length; i++) {
            if (this.remote_events[i].id == new_id && this.remote_events[i].calendar_key.has_prefix (prefix)) {
                drop_remote_event_by_id (account_id, old_id);
                return;
            }
        }
        for (uint i = 0; i < this.remote_events.length; i++) {
            var event = this.remote_events[i];
            if (event.id == old_id && event.calendar_key.has_prefix (prefix)) {
                event.id = new_id;
                save_remote_cache ();
                return;
            }
        }
    }

    private void drop_remote_event_by_id (string account_id, string id) {
        var prefix = provider_prefix (account_id);
        for (uint i = 0; i < this.remote_events.length; i++) {
            if (this.remote_events[i].id == id && this.remote_events[i].calendar_key.has_prefix (prefix)) {
                this.remote_events.remove_index (i);
                save_remote_cache ();
                return;
            }
        }
    }

    /* Server data just arrived: lay the changes still waiting on top, so a
     * refresh never undoes (or resurrects) what the user did. */
    private void overlay_pending (GenericArray<EventItem> events, GenericArray<RemoteCalendar> calendars) {
        var pending = journal ();
        for (uint i = 0; i < pending.length; i++) {
            var op = pending.get_op (i);
            var prefix = provider_prefix (op.account_id);
            if (op.domain == RESPOND_DOMAIN) {
                for (uint e = 0; e < events.length; e++) {
                    if ((events[e].id == op.item_id || events[e].series_id == op.item_id)
                        && events[e].calendar_key.has_prefix (prefix))
                        events[e].my_response = op.fields.get_string_member ("response");
                }
                continue;
            }
            if (op.domain != "calendar")
                continue;
            EventItem? found = null;
            uint at = 0;
            for (uint e = 0; e < events.length; e++) {
                if (events[e].id == op.item_id && events[e].calendar_key.has_prefix (prefix)) {
                    found = events[e];
                    at = e;
                    break;
                }
            }
            if (op.action == "delete") {
                if (found != null)
                    events.remove_index (at);
                for (int e = (int) events.length - 1; e >= 0; e--) {
                    if (events[e].series_id == op.item_id && events[e].calendar_key.has_prefix (prefix))
                        events.remove_index (e);
                }
                continue;
            }
            if (op.fields.has_member ("series") && op.fields.get_boolean_member ("series")) {
                /* The series itself is not shown: its occurrences are. Times
                 * and rules come back from Outlook after the sync. */
                for (uint e = 0; e < events.length; e++) {
                    if (events[e].series_id == op.item_id && events[e].calendar_key.has_prefix (prefix))
                        overlay_text (events[e], op.fields);
                }
                continue;
            }
            var key = prefix + op.container_id;
            if (found == null) {
                found = new EventItem () { id = op.item_id };
                events.add (found);
            }
            var f = op.fields;
            found.calendar_key = key;
            if (f.has_member ("title"))
                found.title = f.get_string_member ("title");
            if (f.has_member ("start"))
                found.start = new DateTime.from_unix_local (f.get_int_member ("start"));
            if (f.has_member ("end"))
                found.end = new DateTime.from_unix_local (f.get_int_member ("end"));
            if (f.has_member ("all_day"))
                found.all_day = f.get_boolean_member ("all_day");
            if (f.has_member ("location"))
                found.location = f.get_string_member ("location");
            if (f.has_member ("notes"))
                found.notes = f.has_member ("notes_plain") ? f.get_string_member ("notes_plain") : f.get_string_member ("notes");
            if (f.has_member ("kind"))
                found.kind = f.get_string_member ("kind");
            if (f.has_member ("reminder"))
                found.reminder = (int) f.get_int_member ("reminder");
            if (f.has_member ("show_as"))
                found.show_as = f.get_string_member ("show_as");
            if (f.has_member ("attendees"))
                found.attendees = f.get_string_member ("attendees");
        }
        /* Placeholders from an earlier session whose change is gone. */
        for (int e = (int) events.length - 1; e >= 0; e--) {
            if (PimJournal.is_pending_id (events[e].id) && !is_unsynced (events[e]))
                events.remove_index (e);
        }
    }

    private static void overlay_text (EventItem event, Json.Object f) {
        if (f.has_member ("title"))
            event.title = f.get_string_member ("title");
        if (f.has_member ("location"))
            event.location = f.get_string_member ("location");
        if (f.has_member ("notes"))
            event.notes = f.has_member ("notes_plain") ? f.get_string_member ("notes_plain") : f.get_string_member ("notes");
        if (f.has_member ("kind"))
            event.kind = f.get_string_member ("kind");
        if (f.has_member ("reminder"))
            event.reminder = (int) f.get_int_member ("reminder");
        if (f.has_member ("show_as"))
            event.show_as = f.get_string_member ("show_as");
        if (f.has_member ("attendees"))
            event.attendees = f.get_string_member ("attendees");
    }

    internal void report_remote_error (Error e, bool saving) {
        warning ("Calendar: %s", e.message);
        var window = get_root () as Window;
        if (window == null)
            return;
        if (e.message.contains ("HTTP 403") || e.message.contains ("ErrorAccessDenied")) {
            window.show_toast (_("Microsoft has not granted calendar access yet. Sign in again after the permission is added in Azure."));
            return;
        }
        window.show_toast (saving ? _("Could not save the event.") : _("Could not delete the event."));
    }

    private async void add_local_calendar_dialog () {
        var entry = new Adw.EntryRow () { title = _("Name") };
        var save = new Gtk.Button.with_label (_("Save")) { valign = Gtk.Align.CENTER };
        save.add_css_class ("suggested-action");
        var header = new Adw.HeaderBar () {
            show_start_title_buttons = false,
            show_end_title_buttons = false,
            title_widget = new Adw.WindowTitle (_("New calendar"), ""),
        };
        header.pack_end (save);
        var page = new Adw.PreferencesPage ();
        var group = new Adw.PreferencesGroup ();
        group.add (entry);
        page.add (group);
        var content = new Adw.ToolbarView () { content = page };
        content.add_top_bar (header);
        var dialog = new Adw.Dialog () {
            title = _("New calendar"),
            content_width = 400,
            content_height = 180,
            child = content,
        };
        string? name = null;
        void commit () {
            var entered = entry.text.strip ();
            if (entered.length == 0)
                return;
            name = entered;
            dialog.close ();
        }
        save.clicked.connect (commit);
        entry.entry_activated.connect (commit);
        var parent = get_root () as Gtk.Widget;
        if (parent == null)
            return;
        dialog.closed.connect (() => add_local_calendar_dialog.callback ());
        dialog.present (parent);
        yield;
        if (name != null && this.alive)
            add_local_calendar (name, PALETTE[this.local_calendars.length % PALETTE.length], true);
    }

    private void add_local_calendar (string name, string color, bool prefer) {
        var local = new LocalCalendar () {
            id = Uuid.string_random (),
            name = name,
            color = color,
        };
        this.local_calendars.add (local);
        if (prefer || this.preferred_key.length == 0)
            this.preferred_key = "local:" + local.id;
        save_local ();
        rebuild_sidebar ();
    }

    private async void add_remote_calendar_dialog (string account_id) {
        var entry = new Adw.EntryRow () { title = _("Name") };
        var save = new Gtk.Button.with_label (_("Save")) { valign = Gtk.Align.CENTER };
        save.add_css_class ("suggested-action");
        var header = new Adw.HeaderBar () {
            show_start_title_buttons = false,
            show_end_title_buttons = false,
            title_widget = new Adw.WindowTitle (_("New calendar"), ""),
        };
        header.pack_end (save);
        var page = new Adw.PreferencesPage ();
        var group = new Adw.PreferencesGroup ();
        group.add (entry);
        page.add (group);
        var content = new Adw.ToolbarView () { content = page };
        content.add_top_bar (header);
        var dialog = new Adw.Dialog () {
            title = _("New calendar"),
            content_width = 400,
            content_height = 180,
            child = content,
        };
        string? name = null;
        void commit () {
            var entered = entry.text.strip ();
            if (entered.length == 0)
                return;
            name = entered;
            dialog.close ();
        }
        save.clicked.connect (commit);
        entry.entry_activated.connect (commit);
        var parent = get_root () as Gtk.Widget;
        if (parent == null)
            return;
        dialog.closed.connect (() => add_remote_calendar_dialog.callback ());
        dialog.present (parent);
        yield;
        if (name != null && this.alive)
            yield create_remote_calendar (account_id, name);
    }

    private async void create_remote_calendar (string account_id, string name) {
        var ident = identity_by_id (account_id);
        if (ident == null)
            return;
        Error? err = null;
        SourceFunc resume = create_remote_calendar.callback;
        new Thread<void*> ("letter-calendar-create", () => {
            try {
                var token = IdentityOAuth.ensure_microsoft_graph_access_sync (ident);
                var client = new LetterGraph.Client (token);
                client.create_calendar_sync (name, null);
            } catch (Error e) {
                err = e;
            }
            Idle.add (() => {
                resume ();
                return Source.REMOVE;
            });
            return null;
        });
        yield;
        if (!this.alive)
            return;
        if (err != null) {
            warning ("Calendar: %s", err.message);
            var window = get_root () as Window;
            window?.show_toast (_("Could not create the calendar."));
            return;
        }
        refresh_system.begin ();
    }

    private void confirm_delete_calendar (CalRef calendar) {
        var dialog = new Adw.AlertDialog (
            _("Delete this calendar?"),
            _("Events in this calendar are deleted on the server as well.")
        );
        dialog.add_response ("cancel", _("Cancel"));
        dialog.add_response ("delete", _("Delete"));
        dialog.set_response_appearance ("delete", Adw.ResponseAppearance.DESTRUCTIVE);
        dialog.default_response = "cancel";
        dialog.close_response = "cancel";
        var parent = get_root () as Gtk.Widget;
        if (parent == null)
            return;
        dialog.choose.begin (parent, null, (obj, res) => {
            if (dialog.choose.end (res) != "delete" || !this.alive)
                return;
            delete_remote_calendar.begin (calendar);
        });
    }

    private async void delete_remote_calendar (CalRef calendar) {
        string account_id, calendar_id;
        if (!split_graph_key (calendar.key, out account_id, out calendar_id))
            return;
        var ident = identity_by_id (account_id);
        if (ident == null)
            return;
        Error? err = null;
        SourceFunc resume = delete_remote_calendar.callback;
        new Thread<void*> ("letter-calendar-drop", () => {
            try {
                var token = IdentityOAuth.ensure_microsoft_graph_access_sync (ident);
                var client = new LetterGraph.Client (token);
                client.delete_calendar_sync (calendar_id, null);
            } catch (Error e) {
                err = e;
            }
            Idle.add (() => {
                resume ();
                return Source.REMOVE;
            });
            return null;
        });
        yield;
        if (!this.alive)
            return;
        if (err != null) {
            warning ("Calendar: %s", err.message);
            var window = get_root () as Window;
            window?.show_toast (_("Could not delete the calendar."));
            return;
        }
        for (uint i = this.remote_events.length; i > 0; i--) {
            if (this.remote_events[i - 1].calendar_key == calendar.key)
                this.remote_events.remove_index (i - 1);
        }
        for (uint i = 0; i < this.remote_calendars.length; i++) {
            if (this.remote_calendars[i].key != calendar.key)
                continue;
            this.remote_calendars.remove_index (i);
            break;
        }
        if (this.preferred_key == calendar.key)
            this.preferred_key = "";
        save_remote_cache ();
        rebuild_sidebar ();
        rebuild_timeline ();
        refresh_system.begin ();
    }

    private LocalCalendar? find_local (string id) {
        for (uint i = 0; i < this.local_calendars.length; i++) {
            if (this.local_calendars[i].id == id)
                return this.local_calendars[i];
        }
        return null;
    }

    private void write_local_event (EventEditor editor, string key) {
        var local = find_local (key.substring (6));
        if (local == null)
            return;
        EventItem? event = null;
        if (editor.original_key == key && editor.event_id.length > 0) {
            for (uint i = 0; i < local.events.length; i++) {
                if (local.events[i].id == editor.event_id) {
                    event = local.events[i];
                    break;
                }
            }
        }
        if (event == null) {
            event = new EventItem () {
                id = Uuid.string_random (),
                calendar_key = key,
            };
            local.events.add (event);
        }
        event.title = editor.event_title;
        event.start = editor.starts;
        event.end = editor.ends;
        event.all_day = editor.all_day;
        event.location = editor.place;
        event.notes = editor.notes_text;
        event.notes_html = editor.notes_html;
        store_local_files (event, editor);
        event.kind = editor.kind;
        event.reminder = editor.reminder;
        event.show_as = editor.show_as;
        event.recurrence = editor.recurrence;
        event.calendar_key = key;
    }

    /* A local event's files live in their own folder; the editor's list
     * is the truth (new ones written, removed ones deleted). */
    private static void store_local_files (EventItem event, EventEditor editor) {
        var dir = Path.build_filename (Environment.get_user_data_dir (), "letter", "event-files", event.id);
        var kept = new GenericArray<EventFileItem> ();
        foreach (var f in editor.files) {
            if (f.path.has_prefix (dir + "/")) {
                kept.add (f);
                continue;
            }
            var bytes = f.bytes ();
            if (bytes == null)
                continue;
            try {
                DirUtils.create_with_parents (dir, 0700);
                var name = Path.get_basename (f.name.length > 0 ? f.name : "file");
                var target = Path.build_filename (dir, name);
                for (var n = 2; FileUtils.test (target, FileTest.EXISTS); n++)
                    target = Path.build_filename (dir, "%d-%s".printf (n, name));
                FileUtils.set_data (target, bytes.get_data ());
                kept.add (new EventFileItem () { name = f.name, mime = f.mime, path = target });
            } catch (Error e) {
                warning ("Event file “%s”: %s", f.name, e.message);
            }
        }
        foreach (var old in event.files) {
            var still = false;
            foreach (var k in kept)
                still = still || k.path == old.path;
            if (!still && old.path.has_prefix (dir + "/"))
                FileUtils.unlink (old.path);
        }
        event.files = kept;
    }

    private static void drop_local_files (string event_id) {
        if (event_id.length == 0)
            return;
        var dir = Path.build_filename (Environment.get_user_data_dir (), "letter", "event-files", event_id);
        try {
            var folder = Dir.open (dir);
            string? name;
            while ((name = folder.read_name ()) != null)
                FileUtils.unlink (Path.build_filename (dir, name));
            DirUtils.remove (dir);
        } catch (FileError e) {
        }
    }

    /* Event file changes travel inside the event's own change, so Outlook
     * gets them before it mails anyone: new files wait on disk until sent,
     * removals go by Outlook's id. */
    private static void put_files (Json.Object fields, EventEditor editor, bool upload_local, bool same) {
        var changed = false;
        foreach (var f in editor.files) {
            if (f.is_new || (upload_local && f.path.length > 0))
                changed = put_file (fields, f) || changed;
        }
        foreach (var f in editor.inline_files) {
            if (f.is_new)
                changed = put_file (fields, f) || changed;
        }
        if (same) {
            foreach (var id in editor.removed_file_ids) {
                fields.set_boolean_member (DROP_MEMBER + id, true);
                changed = true;
            }
        }
        /* A meeting's guests hear about new files with the next update:
         * sending the notes again makes sure there is one. */
        if (changed && same && editor.attendees.length > 0 && editor.body_loaded && !fields.has_member ("notes"))
            put_notes (fields, editor);
    }

    private static bool put_file (Json.Object fields, EventFileItem f) {
        var bytes = f.bytes ();
        if (bytes == null)
            return false;
        var key = Uuid.string_random ();
        var dir = Path.build_filename (Environment.get_user_data_dir (), "letter", "calendar-files-pending");
        var path = Path.build_filename (dir, key);
        try {
            DirUtils.create_with_parents (dir, 0700);
            FileUtils.set_data (path, bytes.get_data ());
        } catch (Error e) {
            warning ("Event file “%s” not queued: %s", f.name, e.message);
            return false;
        }
        var file = new Json.Object ();
        file.set_string_member ("path", path);
        file.set_string_member ("name", f.name);
        file.set_string_member ("mime", f.mime);
        if (f.inline_part) {
            file.set_boolean_member ("inline", true);
            file.set_string_member ("content_id", f.content_id);
        }
        fields.set_object_member (FILE_MEMBER + key, file);
        return true;
    }

    /* Notes as they travel: rich text as HTML, plus a plain copy for
     * Letter's own preview until the next refresh. */
    private static void put_notes (Json.Object fields, EventEditor editor) {
        var wire = editor.notes_html.length > 0 ? LetterGraph.Client.HTML_NOTES + editor.notes_html : editor.notes_text;
        fields.set_string_member ("notes", wire);
        fields.set_string_member ("notes_plain", editor.notes_text);
    }

    /* The editor asks for an event's full notes and files. */
    internal async void load_event_body (EventEditor editor) {
        string account_id, calendar_id;
        IdentityAccount? ident = null;
        if (split_graph_key (editor.original_key, out account_id, out calendar_id))
            ident = identity_by_id (account_id);
        if (ident == null) {
            editor.body_arrived (null);
            return;
        }
        var id = editor.event_id;
        LetterGraph.EventBody? body = null;
        SourceFunc resume = load_event_body.callback;
        new Thread<void*> ("letter-event-body", () => {
            try {
                var token = IdentityOAuth.ensure_microsoft_graph_access_sync (ident);
                body = new LetterGraph.Client (token).fetch_event_body_sync (id, null);
            } catch (Error e) {
                debug ("Event body: %s", e.message);
            }
            Idle.add (() => {
                resume ();
                return Source.REMOVE;
            });
            return null;
        });
        yield;
        editor.body_arrived (body);
    }

    private void remove_local_event (string key, string id) {
        if (!key.has_prefix ("local:") || id.length == 0)
            return;
        var local = find_local (key.substring (6));
        if (local == null)
            return;
        for (uint i = 0; i < local.events.length; i++) {
            if (local.events[i].id != id)
                continue;
            local.events.remove_index (i);
            drop_local_files (id);
            return;
        }
    }

    private void remember_remote_event (EventEditor editor, string key, string id) {
        if (id.length == 0)
            return;
        EventItem? event = null;
        if (editor.original_key == key) {
            for (uint i = 0; i < this.remote_events.length; i++) {
                if (this.remote_events[i].id == editor.event_id) {
                    event = this.remote_events[i];
                    break;
                }
            }
        }
        if (event == null) {
            event = new EventItem ();
            this.remote_events.add (event);
        }
        event.id = id;
        event.calendar_key = key;
        event.title = editor.event_title;
        event.start = editor.starts;
        event.end = editor.ends;
        event.all_day = editor.all_day;
        event.location = editor.place;
        event.notes = editor.notes_text;
        event.kind = editor.kind;
        event.reminder = editor.reminder;
        event.show_as = editor.show_as;
        event.attendees = editor.attendees;
        event.read_only = false;
        if (editor.series_id.length == 0)
            event.recurrence = editor.recurrence;
        save_remote_cache ();
    }

    private void drop_remote_event (string key, string id) {
        for (uint i = 0; i < this.remote_events.length; i++) {
            if (this.remote_events[i].calendar_key == key && this.remote_events[i].id == id) {
                this.remote_events.remove_index (i);
                save_remote_cache ();
                return;
            }
        }
    }

    private IdentityAccount? identity_by_id (string account_id) {
        for (uint i = 0; i < this.accounts.length; i++) {
            var id = this.accounts[i].source_uid ?? this.accounts[i].uid;
            if (id == account_id)
                return identity_for (this.accounts[i]);
        }
        return null;
    }

    private static IdentityAccount? identity_for (Account account) {
        try {
            var catalog = IdentityCatalog.load ();
            var id = account.source_uid ?? account.uid;
            for (uint i = 0; i < catalog.accounts.length; i++) {
                if (catalog.accounts[i].id == id)
                    return catalog.accounts[i];
            }
        } catch (Error e) {
            warning ("Identity catalog: %s", e.message);
        }
        return null;
    }

    /* Gmail signed in through Online Accounts: its token carries the
     * calendar scope. Letter's own Google client does not ask for it. */
    private static bool google_calendar_account (Account account) {
        if (account.kind != AccountKind.GOOGLE || account.backend_name != "letter-imap")
            return false;
        var ident = identity_for (account);
        return ident != null && ident.is_goa_google ();
    }

    /* "graph|account|calendar" or "google|account|calendar". */
    private static bool split_remote_key (string key, out string account_id, out string calendar_id) {
        if (key.has_prefix ("google|")) {
            account_id = "";
            calendar_id = "";
            var rest = key.substring (7);
            var bar = rest.index_of_char ('|');
            if (bar <= 0)
                return false;
            account_id = rest.substring (0, bar);
            calendar_id = rest.substring (bar + 1);
            return calendar_id.length > 0;
        }
        return split_graph_key (key, out account_id, out calendar_id);
    }

    /* Calendar key prefix of an account's calendars. */
    private string provider_prefix (string account_id) {
        for (uint i = 0; i < this.accounts.length; i++) {
            var account = this.accounts[i];
            if ((account.source_uid ?? account.uid) == account_id)
                return "%s|%s|".printf (account.backend_name == "letter-graph" ? "graph" : "google", account_id);
        }
        return "graph|%s|".printf (account_id);
    }

    private static bool is_remote_key (string key) {
        return key.has_prefix ("graph|") || key.has_prefix ("google|");
    }

    private static bool split_graph_key (string key, out string account_id, out string calendar_id) {
        account_id = "";
        calendar_id = "";
        if (!key.has_prefix ("graph|"))
            return false;
        var rest = key.substring (6);
        var bar = rest.index_of_char ('|');
        if (bar <= 0)
            return false;
        account_id = rest.substring (0, bar);
        calendar_id = rest.substring (bar + 1);
        return calendar_id.length > 0;
    }

    /* Sync, F5, a new account or calendar: read the months around the
     * shown day again. */
    private async void refresh_system () {
        DateTime from, to;
        visible_window (out from, out to);
        request_range (from, to);
    }

    /* Reads [from, to) from every Microsoft account. Events outside it stay
     * as they were; inside it Microsoft's answer replaces Letter's copy. */
    private async void read_range (DateTime from, DateTime to) {
        var mailboxes = new GenericArray<RemoteMailbox> ();
        for (uint i = 0; i < this.accounts.length; i++) {
            var account = this.accounts[i];
            var ident = identity_for (account);
            if (ident == null)
                continue;
            mailboxes.add (new RemoteMailbox () {
                id = account.source_uid ?? account.uid,
                name = account.email ?? account.display_name,
                identity = ident,
                provider = account.backend_name == "letter-graph" ? "graph" : "google",
            });
        }
        var providers = new HashTable<string, string> (str_hash, str_equal);
        for (uint i = 0; i < mailboxes.length; i++)
            providers.set (mailboxes[i].id, mailboxes[i].provider);
        var start_iso = from.to_utc ().format ("%Y-%m-%dT%H:%M:%SZ");
        var end_iso = to.to_utc ().format ("%Y-%m-%dT%H:%M:%SZ");
        var remote_cals = new GenericArray<RemoteCalendar> ();
        var remote_hits = new GenericArray<LetterGraph.GraphEvent> ();
        var series_hits = new GenericArray<LetterGraph.GraphSeries> ();
        /* Owning mailbox of each hit: a shared calendar can be listed by two
         * accounts, so the calendar id alone is not a unique key. */
        var hit_accounts = new GenericArray<string> ();
        var fetched_ids = new GenericArray<string> ();
        var denied = false;
        SourceFunc resume = read_range.callback;
        new Thread<void*> ("letter-calendar", () => {
            for (uint i = 0; i < mailboxes.length; i++) {
                var box = mailboxes[i];
                if (box.provider == "google") {
                    read_google_range (box, start_iso, end_iso, remote_cals, remote_hits,
                        series_hits, hit_accounts, fetched_ids);
                    continue;
                }
                try {
                    var token = IdentityOAuth.ensure_microsoft_graph_access_sync (box.identity);
                    var client = new LetterGraph.Client (token);
                    var cals = client.list_calendars_sync (null);
                    fetched_ids.add (box.id);
                    var own_address = box.name.down ();
                    for (uint c = 0; c < cals.length; c++) {
                        var cal = cals[c];
                        var owner = cal.owner_address.down ();
                        remote_cals.add (new RemoteCalendar () {
                            key = "graph|%s|%s".printf (box.id, cal.id),
                            account_id = box.id,
                            calendar_id = cal.id,
                            name = cal.name,
                            section = box.name,
                            color = cal.color,
                            can_edit = cal.can_edit,
                            is_default = cal.is_default,
                            own = owner.length == 0 || owner == own_address || cal.is_default,
                        });
                        var first_hit = remote_hits.length;
                        try {
                            client.list_calendar_view_sync (cal.id, start_iso, end_iso, remote_hits, null);
                        } catch (Error e) {
                            warning ("Calendar “%s”: %s", cal.name, e.message);
                        }
                        /* The rule and first event of each series seen. */
                        var wanted = new GenericArray<string> ();
                        for (uint h = first_hit; h < remote_hits.length; h++) {
                            var series = remote_hits[h].series_id;
                            if (series.length > 0 && !wanted.find_with_equal_func (series, str_equal))
                                wanted.add (series);
                        }
                        try {
                            client.list_series_sync (cal.id, wanted, series_hits, null);
                        } catch (Error e) {
                            warning ("Calendar series “%s”: %s", cal.name, e.message);
                        }
                        while (hit_accounts.length < remote_hits.length)
                            hit_accounts.add (box.id);
                    }
                } catch (Error e) {
                    warning ("Microsoft calendars “%s”: %s", box.name, e.message);
                    if (e.message.contains ("HTTP 403") || e.message.contains ("ErrorAccessDenied"))
                        denied = true;
                }
            }
            Idle.add (() => {
                resume ();
                return Source.REMOVE;
            });
            return null;
        });
        yield;
        if (!this.alive)
            return;
        var fetched = new HashTable<string, uint8> (str_hash, str_equal);
        for (uint i = 0; i < fetched_ids.length; i++)
            fetched.set (fetched_ids[i], 1);
        var still = new HashTable<string, uint8> (str_hash, str_equal);
        for (uint i = 0; i < mailboxes.length; i++)
            still.set (mailboxes[i].id, 1);
        var keys = new HashTable<string, RemoteCalendar> (str_hash, str_equal);
        for (uint i = 0; i < remote_cals.length; i++)
            keys.set (remote_cals[i].key, remote_cals[i]);
        var series_by_id = new HashTable<string, LetterGraph.GraphSeries> (str_hash, str_equal);
        for (uint i = 0; i < series_hits.length; i++)
            series_by_id.set (series_hits[i].id, series_hits[i]);
        var remote = new GenericArray<EventItem> ();
        for (uint i = 0; i < remote_hits.length; i++) {
            var hit = remote_hits[i];
            var calendar = keys.get ("%s|%s|%s".printf (
                providers.get (hit_accounts[i]) ?? "graph", hit_accounts[i], hit.calendar_id));
            if (calendar == null)
                continue;
            remote.add (new EventItem () {
                id = hit.id,
                calendar_key = calendar.key,
                title = hit.title,
                start = new DateTime.from_unix_local (hit.start_unix),
                end = new DateTime.from_unix_local (hit.end_unix),
                all_day = hit.all_day,
                location = hit.location,
                notes = hit.notes,
                /* Invitees or an invitation: shown as a meeting. */
                kind = EventKind.is_known (hit.kind) ? hit.kind
                    : (hit.attendees.length > 0 || !hit.is_organizer ? "meeting" : ""),
                reminder = hit.reminder,
                show_as = hit.show_as,
                read_only = !calendar.can_edit,
                series_id = hit.series_id,
                attendees = hit.attendees,
                organizer = hit.organizer,
                is_organizer = hit.is_organizer,
                my_response = hit.my_response,
                ical_uid = hit.ical_uid,
            });
            var series = hit.series_id.length > 0 ? series_by_id.get (hit.series_id) : null;
            if (series != null) {
                var item = remote[remote.length - 1];
                if (series.ical_uid.length > 0)
                    item.ical_uid = series.ical_uid;
                item.series_start = series.start_unix;
                item.series_end = series.end_unix;
                if (series.recurrence.has_prefix ("RRULE:") || series.recurrence.has_prefix ("EXDATE")
                    || series.recurrence.has_prefix ("RDATE")) {
                    item.recurrence = Recurrence.from_rrule (series.recurrence);
                } else {
                    try {
                        var parser = new Json.Parser ();
                        parser.load_from_data (series.recurrence);
                        item.recurrence = Recurrence.from_graph (parser.get_root ());
                    } catch (Error e) {
                    }
                }
            }
        }
        var before = remote_signature (this.remote_calendars, this.remote_events);
        var merged_cals = new GenericArray<RemoteCalendar> ();
        var merged_events = new GenericArray<EventItem> ();
        for (uint i = 0; i < this.remote_calendars.length; i++) {
            var prior = this.remote_calendars[i];
            if (!still.contains (prior.account_id) || fetched.contains (prior.account_id))
                continue;
            merged_cals.add (prior);
        }
        var from_unix = from.to_unix ();
        var to_unix = to.to_unix ();
        for (uint i = 0; i < this.remote_events.length; i++) {
            var prior = this.remote_events[i];
            string account_id, calendar_id;
            if (!split_remote_key (prior.calendar_key, out account_id, out calendar_id))
                continue;
            if (!still.contains (account_id))
                continue;
            if (fetched.contains (account_id)) {
                /* Read again: what touches the range comes from the answer;
                 * a calendar that is gone takes its events along. */
                if (prior.end.to_unix () > from_unix && prior.start.to_unix () < to_unix)
                    continue;
                if (!keys.contains (prior.calendar_key))
                    continue;
            }
            merged_events.add (prior);
        }
        for (uint i = 0; i < remote_cals.length; i++)
            merged_cals.add (remote_cals[i]);
        for (uint i = 0; i < remote.length; i++)
            merged_events.add (remote[i]);
        overlay_pending (merged_events, merged_cals);
        var read_at = new DateTime.now_utc ().to_unix ();
        foreach (var account_id in fetched_ids) {
            for (var month = month_start (from); month.compare (to) < 0; month = month.add_months (1))
                this.covered_months.set (account_id + "|" + month.format ("%Y-%m"), read_at);
        }
        this.system_events = new GenericArray<EventItem> ();
        this.remote_calendars = merged_cals;
        this.remote_events = merged_events;
        /* Cached view already on screen and nothing changed: leave it. */
        if (remote_signature (merged_cals, merged_events) != before) {
            rebuild_sidebar ();
            rebuild_timeline ();
        }
        if (fetched_ids.length > 0)
            save_remote_cache ();
        if (denied && !this.told_graph_denied) {
            this.told_graph_denied = true;
            var window = get_root () as Window;
            window?.show_toast (_("Microsoft has not granted calendar access yet. Sign in again after the permission is added in Azure."));
        }
    }

    /* One Google account, on the worker thread: calendars, the events of
     * [start_iso, end_iso) and the series they belong to. */
    private static void read_google_range (
        RemoteMailbox box,
        string start_iso,
        string end_iso,
        GenericArray<RemoteCalendar> remote_cals,
        GenericArray<LetterGraph.GraphEvent> remote_hits,
        GenericArray<LetterGraph.GraphSeries> series_hits,
        GenericArray<string> hit_accounts,
        GenericArray<string> fetched_ids
    ) {
        try {
            var token = IdentityOAuth.ensure_access_token_sync (box.identity);
            var client = new LetterGoogle.Client (token);
            var cals = client.list_calendars_sync (null);
            fetched_ids.add (box.id);
            for (uint c = 0; c < cals.length; c++) {
                var cal = cals[c];
                remote_cals.add (new RemoteCalendar () {
                    key = "google|%s|%s".printf (box.id, cal.id),
                    account_id = box.id,
                    calendar_id = cal.id,
                    name = cal.name,
                    section = box.name,
                    color = cal.color,
                    can_edit = cal.can_edit,
                    is_default = cal.is_default,
                    own = cal.owner_address.length == 0,
                });
                var first_hit = remote_hits.length;
                try {
                    client.list_events_sync (cal, start_iso, end_iso, remote_hits, null);
                } catch (Error e) {
                    warning ("Google calendar “%s”: %s", cal.name, e.message);
                }
                /* The rule and first event of each series seen. */
                var wanted = new GenericArray<string> ();
                for (uint h = first_hit; h < remote_hits.length; h++) {
                    var series = remote_hits[h].series_id;
                    if (series.length > 0 && !wanted.find_with_equal_func (series, str_equal))
                        wanted.add (series);
                }
                for (uint w = 0; w < wanted.length; w++) {
                    try {
                        var series = client.get_series_sync (cal.id, wanted[w], null);
                        if (series != null)
                            series_hits.add (series);
                    } catch (Error e) {
                        debug ("Google series: %s", e.message);
                    }
                }
                while (hit_accounts.length < remote_hits.length)
                    hit_accounts.add (box.id);
            }
        } catch (Error e) {
            warning ("Google calendars “%s”: %s", box.name, e.message);
        }
    }

    private static void read_options (Json.Object o, EventItem item) {
        if (o.has_member ("reminder") && o.get_member ("reminder").get_value_type () == typeof (int64))
            item.reminder = (int) o.get_int_member ("reminder");
        var shown = json_string (o, "show_as");
        if (shown.length > 0)
            item.show_as = shown;
        if (o.has_member ("recurrence"))
            item.recurrence = Recurrence.from_json (o.get_member ("recurrence"));
        item.series_id = json_string (o, "series_id");
        if (o.has_member ("series_start"))
            item.series_start = o.get_int_member ("series_start");
        if (o.has_member ("series_end"))
            item.series_end = o.get_int_member ("series_end");
        item.attendees = json_string (o, "attendees");
        item.organizer = json_string (o, "organizer");
        item.is_organizer = !o.has_member ("is_organizer") || o.get_boolean_member ("is_organizer");
        item.my_response = json_string (o, "my_response");
        item.ical_uid = json_string (o, "ical_uid");
        item.notes_html = json_string (o, "notes_html");
        if (o.has_member ("files") && o.get_member ("files").get_node_type () == Json.NodeType.ARRAY) {
            foreach (var node in o.get_array_member ("files").get_elements ()) {
                if (node.get_node_type () != Json.NodeType.OBJECT)
                    continue;
                var f = node.get_object ();
                item.files.add (new EventFileItem () {
                    name = json_string (f, "name"),
                    mime = json_string (f, "mime"),
                    path = json_string (f, "path"),
                });
            }
        }
    }

    private static void write_options (Json.Object o, EventItem event) {
        o.set_int_member ("reminder", event.reminder);
        o.set_string_member ("show_as", event.show_as);
        if (event.recurrence != null)
            o.set_object_member ("recurrence", event.recurrence.to_json ());
        if (event.in_series && event.master == null) {
            o.set_string_member ("series_id", event.series_id);
            o.set_int_member ("series_start", event.series_start);
            o.set_int_member ("series_end", event.series_end);
        }
        if (event.attendees.length > 0)
            o.set_string_member ("attendees", event.attendees);
        if (event.organizer.length > 0)
            o.set_string_member ("organizer", event.organizer);
        if (!event.is_organizer)
            o.set_boolean_member ("is_organizer", false);
        if (event.my_response.length > 0)
            o.set_string_member ("my_response", event.my_response);
        if (event.ical_uid.length > 0)
            o.set_string_member ("ical_uid", event.ical_uid);
        if (event.notes_html.length > 0)
            o.set_string_member ("notes_html", event.notes_html);
        if (event.files.length > 0) {
            var list = new Json.Array ();
            foreach (var f in event.files) {
                if (f.path.length == 0)
                    continue;
                var entry = new Json.Object ();
                entry.set_string_member ("name", f.name);
                entry.set_string_member ("mime", f.mime);
                entry.set_string_member ("path", f.path);
                list.add_object_element (entry);
            }
            o.set_array_member ("files", list);
        }
    }

    private static string remote_signature (GenericArray<RemoteCalendar> cals, GenericArray<EventItem> events) {
        var sig = new StringBuilder ();
        for (uint i = 0; i < cals.length; i++) {
            var c = cals[i];
            sig.append_printf ("C|%s|%s|%s|%s|%d|%d|%d\n", c.key, c.name, c.section, c.color,
                (int) c.can_edit, (int) c.is_default, (int) c.own);
        }
        for (uint i = 0; i < events.length; i++) {
            var e = events[i];
            sig.append_printf ("E|%s|%s|%s|%s|%s|%d|%s|%s|%d|%s\n", e.calendar_key, e.id, e.title,
                e.start.to_unix ().to_string (), e.end.to_unix ().to_string (), (int) e.all_day,
                e.location, e.notes, (int) e.read_only, "%s|%d|%s|%s|%s|%s".printf (e.kind, e.reminder, e.show_as,
                e.series_id + e.attendees + e.organizer + e.my_response + (e.is_organizer ? "o" : "a"), e.series_start.to_string (), e.recurrence != null ? Json.to_string (wrap_json (e.recurrence.to_json ()), false) : ""));
        }
        return Checksum.compute_for_string (ChecksumType.SHA1, sig.str);
    }

    private static Json.Node wrap_json (Json.Object o) {
        var node = new Json.Node (Json.NodeType.OBJECT);
        node.set_object (o);
        return node;
    }

    private void load_local () {
        this.local_calendars = new GenericArray<LocalCalendar> ();
        this.hidden = new HashTable<string, bool> (str_hash, str_equal);
        this.folded = new HashTable<string, bool> (str_hash, str_equal);
        this.color_overrides = new HashTable<string, string> (str_hash, str_equal);
        var file = File.new_for_path (store_path ());
        if (!file.query_exists ())
            return;
        try {
            uint8[] data;
            file.load_contents (null, out data, null);
            var parser = new Json.Parser ();
            parser.load_from_data ((string) data);
            var root = parser.get_root ().get_object ();
            this.preferred_key = root.get_string_member ("preferred");
            if (root.has_member ("hidden")) {
                foreach (var node in root.get_array_member ("hidden").get_elements ())
                    this.hidden.set (node.get_string (), true);
            }
            if (root.has_member ("folded")) {
                foreach (var node in root.get_array_member ("folded").get_elements ())
                    this.folded.set (node.get_string (), true);
            }
            if (root.has_member ("colors")) {
                var colors = root.get_object_member ("colors");
                foreach (var key in colors.get_members ())
                    this.color_overrides.set (key, colors.get_string_member (key));
            }
            if (!root.has_member ("calendars"))
                return;
            foreach (var node in root.get_array_member ("calendars").get_elements ()) {
                var obj = node.get_object ();
                var local = new LocalCalendar () {
                    id = obj.get_string_member ("id"),
                    name = obj.get_string_member ("name"),
                    color = obj.get_string_member ("color"),
                };
                if (obj.has_member ("events")) {
                    foreach (var event_node in obj.get_array_member ("events").get_elements ()) {
                        var event_obj = event_node.get_object ();
                        var item = new EventItem () {
                            id = json_string (event_obj, "id"),
                            calendar_key = "local:" + local.id,
                            title = json_string (event_obj, "title"),
                            all_day = event_obj.has_member ("all_day") && event_obj.get_boolean_member ("all_day"),
                            location = json_string (event_obj, "location"),
                            notes = json_string (event_obj, "notes"),
                            kind = json_string (event_obj, "kind"),
                        };
                        read_options (event_obj, item);
                        if (item.id.length == 0 || !read_when (event_obj, item))
                            continue;
                        local.events.add (item);
                    }
                }
                this.local_calendars.add (local);
            }
        } catch (Error e) {
            warning ("Local calendars: %s", e.message);
        }
    }

    private void save_local () {
        var root = new Json.Object ();
        root.set_string_member ("preferred", this.preferred_key);
        var hidden_array = new Json.Array ();
        this.hidden.foreach ((key, value) => {
            hidden_array.add_string_element (key);
        });
        root.set_array_member ("hidden", hidden_array);
        var folded_array = new Json.Array ();
        this.folded.foreach ((key, value) => {
            folded_array.add_string_element (key);
        });
        root.set_array_member ("folded", folded_array);
        var colors = new Json.Object ();
        this.color_overrides.foreach ((key, value) => {
            colors.set_string_member (key, value);
        });
        root.set_object_member ("colors", colors);
        var calendars = new Json.Array ();
        for (uint i = 0; i < this.local_calendars.length; i++) {
            var local = this.local_calendars[i];
            var obj = new Json.Object ();
            obj.set_string_member ("id", local.id);
            obj.set_string_member ("name", local.name);
            obj.set_string_member ("color", local.color);
            var events = new Json.Array ();
            for (uint e = 0; e < local.events.length; e++) {
                var event = local.events[e];
                var event_obj = new Json.Object ();
                event_obj.set_string_member ("id", event.id);
                event_obj.set_string_member ("title", event.title);
                write_when (event_obj, event);
                event_obj.set_string_member ("location", event.location);
                event_obj.set_string_member ("notes", event.notes);
                if (event.kind.length > 0)
                    event_obj.set_string_member ("kind", event.kind);
                write_options (event_obj, event);
                events.add_object_element (event_obj);
            }
            obj.set_array_member ("events", events);
            calendars.add_object_element (obj);
        }
        root.set_array_member ("calendars", calendars);
        var generator = new Json.Generator () { pretty = true };
        var node = new Json.Node (Json.NodeType.OBJECT);
        node.set_object (root);
        generator.set_root (node);
        var dir = File.new_for_path (Path.build_filename (Environment.get_user_data_dir (), "letter"));
        try {
            dir.make_directory_with_parents ();
        } catch (Error e) {
            if (!(e is IOError.EXISTS))
                warning ("Calendar folder: %s", e.message);
        }
        try {
            generator.to_file (store_path ());
        } catch (Error e) {
            warning ("Save calendars: %s", e.message);
        }
    }

    private static string store_path () {
        return Path.build_filename (Environment.get_user_data_dir (), "letter", "local-calendars.json");
    }

    private static string remote_store_path () {
        return Path.build_filename (Environment.get_user_data_dir (), "letter", "calendar-remote.json");
    }

    private void load_remote_cache () {
        this.remote_calendars = new GenericArray<RemoteCalendar> ();
        this.remote_events = new GenericArray<EventItem> ();
        this.covered_months = new HashTable<string, int64?> (str_hash, str_equal);
        var file = File.new_for_path (remote_store_path ());
        if (!file.query_exists ())
            return;
        try {
            uint8[] data;
            file.load_contents (null, out data, null);
            var parser = new Json.Parser ();
            parser.load_from_data ((string) data);
            var root = parser.get_root ().get_object ();
            if (root.has_member ("calendars")) {
                foreach (var node in root.get_array_member ("calendars").get_elements ()) {
                    var o = node.get_object ();
                    var key = json_string (o, "key");
                    if (!is_remote_key (key))
                        continue;
                    this.remote_calendars.add (new RemoteCalendar () {
                        key = key,
                        account_id = json_string (o, "account_id"),
                        calendar_id = json_string (o, "calendar_id"),
                        name = json_string (o, "name"),
                        section = json_string (o, "section"),
                        color = json_string (o, "color"),
                        can_edit = !o.has_member ("can_edit") || o.get_boolean_member ("can_edit"),
                        is_default = o.has_member ("is_default") && o.get_boolean_member ("is_default"),
                        own = !o.has_member ("own") || o.get_boolean_member ("own"),
                    });
                }
            }
            if (root.has_member ("covered")) {
                var covered = root.get_object_member ("covered");
                foreach (var key in covered.get_members ())
                    this.covered_months.set (key, covered.get_int_member (key));
            }
            if (root.has_member ("events")) {
                foreach (var node in root.get_array_member ("events").get_elements ()) {
                    var o = node.get_object ();
                    var key = json_string (o, "calendar_key");
                    if (!is_remote_key (key) || !o.has_member ("start") || !o.has_member ("end"))
                        continue;
                    var item = new EventItem () {
                        id = json_string (o, "id"),
                        calendar_key = key,
                        title = json_string (o, "title"),
                        all_day = o.has_member ("all_day") && o.get_boolean_member ("all_day"),
                        location = json_string (o, "location"),
                        notes = json_string (o, "notes"),
                        kind = json_string (o, "kind"),
                        read_only = o.has_member ("read_only") && o.get_boolean_member ("read_only"),
                    };
                    read_options (o, item);
                    if (read_when (o, item))
                        this.remote_events.add (item);
                }
            }
        } catch (Error e) {
            warning ("Calendar cache: %s", e.message);
        }
    }

    private void save_remote_cache () {
        var calendars = new Json.Array ();
        for (uint i = 0; i < this.remote_calendars.length; i++) {
            var cal = this.remote_calendars[i];
            var o = new Json.Object ();
            o.set_string_member ("key", cal.key);
            o.set_string_member ("account_id", cal.account_id);
            o.set_string_member ("calendar_id", cal.calendar_id);
            o.set_string_member ("name", cal.name);
            o.set_string_member ("section", cal.section);
            o.set_string_member ("color", cal.color);
            o.set_boolean_member ("can_edit", cal.can_edit);
            o.set_boolean_member ("is_default", cal.is_default);
            o.set_boolean_member ("own", cal.own);
            calendars.add_object_element (o);
        }
        var events = new Json.Array ();
        for (uint i = 0; i < this.remote_events.length; i++) {
            var event = this.remote_events[i];
            var o = new Json.Object ();
            o.set_string_member ("id", event.id);
            o.set_string_member ("calendar_key", event.calendar_key);
            o.set_string_member ("title", event.title);
            write_when (o, event);
            o.set_string_member ("location", event.location);
            o.set_string_member ("notes", event.notes);
            if (event.kind.length > 0)
                o.set_string_member ("kind", event.kind);
            write_options (o, event);
            o.set_boolean_member ("read_only", event.read_only);
            events.add_object_element (o);
        }
        var root = new Json.Object ();
        root.set_array_member ("calendars", calendars);
        root.set_array_member ("events", events);
        var covered = new Json.Object ();
        this.covered_months.foreach ((key, at) => covered.set_int_member (key, at));
        root.set_object_member ("covered", covered);
        var node = new Json.Node (Json.NodeType.OBJECT);
        node.set_object (root);
        var generator = new Json.Generator ();
        generator.set_pretty (true);
        generator.set_root (node);
        var dir = File.new_for_path (Path.build_filename (Environment.get_user_data_dir (), "letter"));
        try {
            dir.make_directory_with_parents ();
        } catch (Error e) {
            if (!(e is IOError.EXISTS))
                warning ("Calendar folder: %s", e.message);
        }
        try {
            generator.to_file (remote_store_path ());
        } catch (Error e) {
            warning ("Save calendar cache: %s", e.message);
        }
    }

    /* All-day events are dates, not instants: stored as YYYY-MM-DD so they
     * stay on their day when the computer's time zone changes. Timestamps
     * are kept too, and are what older files carry. */
    private static void write_when (Json.Object o, EventItem event) {
        o.set_int_member ("start", event.start.to_unix ());
        o.set_int_member ("end", event.end.to_unix ());
        o.set_boolean_member ("all_day", event.all_day);
        if (event.all_day) {
            o.set_string_member ("start_date", event.start.format ("%Y-%m-%d"));
            o.set_string_member ("end_date", event.end.format ("%Y-%m-%d"));
        }
    }

    private static bool read_when (Json.Object o, EventItem event) {
        if (event.all_day) {
            var start = local_date (json_string (o, "start_date"), 0, 0);
            var end = local_date (json_string (o, "end_date"), 23, 59);
            if (start != null && end != null) {
                event.start = start;
                event.end = end;
                return true;
            }
        }
        if (!o.has_member ("start") || !o.has_member ("end"))
            return false;
        event.start = new DateTime.from_unix_local (o.get_int_member ("start"));
        event.end = new DateTime.from_unix_local (o.get_int_member ("end"));
        return event.start != null && event.end != null;
    }

    private static DateTime? local_date (string text, int hour, int minute) {
        var parts = text.split ("-");
        if (parts.length != 3)
            return null;
        int year = 0, month = 0, day = 0;
        if (!int.try_parse (parts[0], out year, null, 10)
            || !int.try_parse (parts[1], out month, null, 10)
            || !int.try_parse (parts[2], out day, null, 10))
            return null;
        return new DateTime.local (year, month, day, hour, minute, 0);
    }

    private static string json_string (Json.Object o, string key) {
        if (!o.has_member (key))
            return "";
        return o.get_string_member (key);
    }

    private static void paint_color (Gtk.Widget widget, string color, bool tint = false) {
        if (color.length != 7 || color.get_char (0) != '#')
            color = "#3584e4";
        widget.add_css_class ((tint ? "cal-tint-" : "cal-") + color.substring (1));
    }

    private void flush_color_css () {
        var display = Gdk.Display.get_default ();
        if (display != null && !this.color_css_ready) {
            Gtk.StyleContext.add_provider_for_display (
                display,
                this.color_css,
                Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION
            );
            this.color_css_ready = true;
        }
        var css = new StringBuilder ();
        var seen = new HashTable<string, bool> (str_hash, str_equal);
        void add (string color) {
            if (color.length != 7 || color.get_char (0) != '#')
                return;
            if (seen.contains (color))
                return;
            seen.set (color, true);
            var id = color.substring (1);
            css.append_printf (".cal-%s { background: %s; }\n", id, color);
            css.append_printf (
                ".cal-tint-%s { background: color-mix(in srgb, %s 24%%, transparent); }\n",
                id,
                color
            );
        }
        foreach (var hex in PALETTE)
            add (hex);
        for (uint i = 0; i < this.local_calendars.length; i++)
            add (this.local_calendars[i].color);
        for (uint i = 0; i < this.calendars.length; i++)
            add (this.calendars[i].color);
        var text = css.len > 0 ? css.str : ".cal-none {}";
        /* Reloading a display-wide provider restyles the whole window: only
         * do it when a colour actually changed. */
        if (text == this.color_css_text)
            return;
        this.color_css_text = text;
        try {
            this.color_css.load_from_string (text);
        } catch (Error e) {
            warning ("Calendar color: %s", e.message);
        }
    }

    private static Gtk.Button icon_button (string name, string tooltip) {
        var button = new Gtk.Button.from_icon_name (Utils.icon (name)) {
            valign = Gtk.Align.CENTER,
            tooltip_text = tooltip,
        };
        button.add_css_class ("flat");
        return button;
    }

    private static DateTime start_of_day (DateTime dt) {
        return new DateTime.local (dt.get_year (), dt.get_month (), dt.get_day_of_month (), 0, 0, 0);
    }

    /* 1 = Monday … 7 = Sunday, from the user's regional first weekday. */
    private static int first_column_weekday () {
        return letter_first_weekday ();
    }

    private static DateTime week_start (DateTime dt) {
        var day = start_of_day (dt);
        int first = first_column_weekday ();
        int delta = ((int) day.get_day_of_week () - first + 7) % 7;
        return day.add_days (-delta);
    }

    private static string leading_cap (string text) {
        if (text.length == 0)
            return text;
        var first = text.get_char (0).toupper ().to_string ();
        int next = text.index_of_nth_char (1);
        if (next < 0)
            return first;
        return first + text.substring (next);
    }

    private static string range_month_title (DateTime origin, int days) {
        DateTime best = origin;
        int best_count = 0;
        int run = 0;
        int run_year = 0;
        int run_month = 0;
        for (int i = 0; i < days; i++) {
            var day = origin.add_days (i);
            if (i == 0 || day.get_year () != run_year || day.get_month () != run_month) {
                run = 1;
                run_year = day.get_year ();
                run_month = day.get_month ();
            } else
                run++;
            if (run > best_count) {
                best_count = run;
                best = day;
            }
        }
        return leading_cap (best.format ("%B %Y"));
    }


    private static bool same_day (DateTime a, DateTime b) {
        return a.get_year () == b.get_year () && a.get_day_of_year () == b.get_day_of_year ();
    }
}
