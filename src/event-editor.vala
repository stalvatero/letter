/* A file on an event: on Microsoft (id, bytes once loaded) or in a local
 * calendar (path). New ones wait for the save. */
public class Mail.EventFileItem : Object {
    public string id = "";
    public string name = "";
    public string mime = "application/octet-stream";
    public Bytes? data;
    public string path = "";
    public bool inline_part;
    public string content_id = "";
    public bool is_new;

    public Bytes? bytes () {
        if (this.data != null)
            return this.data;
        if (this.path.length == 0)
            return null;
        try {
            uint8[] raw;
            FileUtils.get_data (this.path, out raw);
            return new Bytes.take ((owned) raw);
        } catch (Error e) {
            return null;
        }
    }

    public Attachment to_attachment () {
        var a = new Attachment () {
            filename = this.name,
            mime_type = this.mime,
            data = this.data,
        };
        if (this.path.length > 0)
            a.file = File.new_for_path (this.path);
        if (this.data != null)
            a.size_bytes = (int64) this.data.get_size ();
        return a;
    }
}

/* Event editor: one card per concern (what, when, where, notes). Times
 * accept free typing or a 15-minute list, the end follows the start, and a
 * strip of the day shows what else is booked and lets the block be dragged. */
internal class Mail.EventEditor : Adw.Dialog {
    /* Read by CalendarView.save_editor / delete_editor. */
    public string event_id = "";
    public string calendar_key = "";
    public string original_key = "";
    public string event_title = "";
    public DateTime starts;
    public DateTime ends;
    public bool all_day;
    public string place = "";
    public string notes_text = "";
    /* Rich notes: HTML as stored (Microsoft: cid: images; local: data:). */
    public string notes_html = "";
    public bool notes_changed;
    /* The full Microsoft body arrived (else only the preview is known). */
    public bool body_loaded;
    /* Files shown on the event, inline images apart, and removed ones. */
    public GenericArray<EventFileItem> files = new GenericArray<EventFileItem> ();
    public GenericArray<EventFileItem> inline_files = new GenericArray<EventFileItem> ();
    public string[] removed_file_ids = {};
    /* EventKind id ("" none) and what the event had when opened. */
    public string kind = "";
    public string original_kind = "";
    public string original_notes = "";
    /* Minutes before the start, -1 none; Graph showAs value. */
    public int reminder = -1;
    public int original_reminder = -1;
    public string show_as = "busy";
    public string original_show_as = "busy";
    /* How it repeats (null: once) and how it did when opened. */
    public Recurrence? recurrence;
    public Recurrence? original_recurrence;
    /* Opened on an occurrence of a series: the series and the occurrence. */
    public string series_id = "";
    public DateTime? occurrence_start;
    public DateTime? occurrence_end;
    public int64 series_start;
    public int64 series_end;
    /* For an occurrence: "single" (this event) or "series" (all). */
    public string scope = "";
    /* Meeting (Microsoft calendars): compact JSON list of invitees. */
    public string attendees = "";
    public string original_attendees = "";
    private string organizer = "";
    private bool is_organizer = true;
    private string my_response = "";

    private unowned CalendarView owner;
    private bool read_only;
    /* Someone else's meeting: look, answer, close. */
    private bool invited;
    /* What the event looked like when opened; null until built. */
    private string? clean_state;
    private GenericArray<CalendarView.CalChoice> choices;

    /* Working copy; ends is exclusive while editing timed events. */
    private DateTime start;
    private DateTime end;
    private bool syncing;

    private Gtk.Entry title_entry;
    private Gtk.MenuButton kind_button;
    private Gtk.Image kind_image;
    private Gtk.Popover kind_popover;
    /* The kind came from the user (or the saved event), not a guess. */
    private bool kind_chosen;
    /* Kind defaults (length, all day) only shape new events whose length
     * the user has not set by hand. */
    private bool is_new;
    private bool length_touched;
    private bool applying_kind;
    private bool all_day_from_kind;
    private bool reminder_touched;
    private bool show_as_touched;
    private Gtk.DropDown reminder_drop;
    private Gtk.DropDown show_as_drop;
    private int[] reminder_values = {};
    private Gtk.MenuButton repeat_button;
    private Gtk.Box repeat_list;
    private string[] repeat_ids = {};
    private string[] repeat_labels = {};
    private Gtk.Image[] repeat_checks = {};
    private Gtk.MenuButton until_button;
    private Gtk.Calendar until_calendar;
    private Gtk.Box until_box;
    private Gtk.Widget people_section;
    private RecipientEditor? invite_row;
    private Gtk.Box? proposals_box;
    /* One row per proposed slot; the sender's own name from the mail wins
     * over the name stored with the invitee. */
    private HashTable<string, Gtk.Label> proposal_rows = new HashTable<string, Gtk.Label> (str_hash, str_equal);
    private Gtk.Label people_summary;
    private Gtk.Box answer_box;
    private Gtk.ToggleButton[] answer_buttons = {};
    private Gtk.MenuButton calendar_button;
    private Gtk.DrawingArea calendar_dot;
    private Gtk.Label calendar_name;
    private Gtk.Label calendar_section;
    private Gtk.Popover calendar_popover;
    private Gtk.MenuButton start_date_button;
    private Gtk.MenuButton end_date_button;
    private Gtk.Calendar start_calendar;
    private Gtk.Calendar end_calendar;
    private EventTimeField start_field;
    private EventTimeField end_field;
    private Gtk.Label duration_label;
    private Gtk.Box chips;
    private Gtk.Switch all_day_switch;
    private EventDayStrip strip;
    private Gtk.Box conflict_box;
    private Gtk.Label conflict_label;
    private Gtk.Entry place_entry;
    private ComposeHtmlView notes_editor;
    private FormatToolbar notes_toolbar;
    /* Outlook's notes could not be loaded: they stay locked until they are. */
    private Adw.Banner notes_offline;
    private Adw.WrapBox files_box;
    private Gtk.Button attach_button;
    /* Typing counts as a change only once the text in the editor is final. */
    private bool notes_settled;
    private string initial_notes_html = "";
    private Gtk.Button save_button;

    public EventEditor (CalendarView.EventItem? event, CalendarView owner, DateTime? slot = null) {
        this.owner = owner;
        this.invited = event != null && !event.is_organizer && remote_key (event.calendar_key);
        this.read_only = event != null && (event.read_only || this.invited);
        this.choices = owner.writable_choices ();

        if (event != null) {
            this.event_id = event.id;
            this.event_title = event.title;
            this.place = event.location;
            this.notes_text = event.notes;
            this.notes_html = event.notes_html;
            this.initial_notes_html = event.notes_html.length > 0 ? event.notes_html
                : (event.notes.length > 0 ? plain_to_html (event.notes) : "");
            foreach (var f in event.files) {
                this.files.add (new EventFileItem () {
                    id = f.id, name = f.name, mime = f.mime, data = f.data, path = f.path,
                });
            }
            this.original_notes = event.notes;
            this.kind = EventKind.is_known (event.kind) ? event.kind : "";
            this.original_kind = this.kind;
            this.kind_chosen = this.kind.length > 0;
            this.reminder = event.reminder;
            this.original_reminder = event.reminder;
            this.show_as = event.show_as;
            this.original_show_as = event.show_as;
            this.recurrence = event.recurrence != null ? event.recurrence.copy () : null;
            this.original_recurrence = event.recurrence;
            this.series_id = event.series_id;
            this.occurrence_start = event.start;
            this.occurrence_end = event.end;
            this.series_start = event.series_start;
            this.series_end = event.series_end;
            this.attendees = event.attendees;
            this.original_attendees = event.attendees;
            this.organizer = event.organizer;
            this.is_organizer = event.is_organizer;
            this.my_response = event.my_response;
            /* Invitees, or an invitation: a meeting unless told otherwise. */
            if (this.kind.length == 0 && (this.attendees.length > 0 || !this.is_organizer)) {
                this.kind = "meeting";
                this.original_kind = this.kind;
                this.kind_chosen = true;
            }
            this.calendar_key = event.calendar_key;
            this.original_key = event.calendar_key;
            this.all_day = event.all_day;
            this.start = event.start;
            this.end = event.all_day ? day_of (event.end).add_days (1) : event.end;
        } else {
            this.is_new = true;
            this.start = slot ?? suggested_start ();
            this.end = this.start.add_hours (1);
            this.reminder = EventKind.default_reminder ("", false);
            this.show_as = EventKind.default_show_as ("", false);
        }
        var preferred = owner.preferred_calendar ();
        if (this.calendar_key.length == 0 && preferred != null)
            this.calendar_key = preferred.key;

        title = this.invited ? _("Invitation")
            : (this.read_only ? _("Event") : (event == null ? _("New event") : _("Edit event")));
        content_width = 680;
        content_height = 780;
        follow_window_height ();

        var body = new Gtk.Box (Gtk.Orientation.VERTICAL, 18) {
            margin_top = 12,
            margin_bottom = 24,
            margin_start = 18,
            margin_end = 18,
            vexpand = true,
        };
        body.append (build_what ());
        body.append (build_when ());
        body.append (build_where ());
        this.people_section = build_people ();
        body.append (this.people_section);
        body.append (build_notes ());

        if (this.read_only && !this.invited) {
            var notice = new Gtk.Label (_("This calendar cannot be edited.")) {
                xalign = 0,
                wrap = true,
            };
            notice.add_css_class ("dim-label");
            body.prepend (notice);
        }

        var clamp = new Adw.Clamp () {
            maximum_size = 600,
            child = body,
            vexpand = true,
        };
        var scroller = new Gtk.ScrolledWindow () {
            hscrollbar_policy = Gtk.PolicyType.NEVER,
            child = clamp,
            vexpand = true,
        };

        var header = new Adw.HeaderBar () {
            show_start_title_buttons = false,
            show_end_title_buttons = false,
        };
        var close_button = new Gtk.Button.with_label (this.read_only ? _("Close") : _("Cancel")) {
            valign = Gtk.Align.CENTER,
        };
        close_button.clicked.connect (() => this.close ());
        close_button.visible = !this.invited;
        header.pack_start (close_button);
        /* An invitation has nothing to save: answers go out at once. */
        this.save_button = new Gtk.Button.with_label (this.invited ? _("OK") : _("Save")) {
            valign = Gtk.Align.CENTER,
            visible = !this.read_only || this.invited,
        };
        this.save_button.add_css_class ("suggested-action");
        this.save_button.clicked.connect (() => {
            if (this.invited || !is_dirty ())
                this.close ();
            else
                save ();
        });
        header.pack_end (this.save_button);
        if (event != null && !this.read_only) {
            var remove = new Gtk.Button.from_icon_name (Utils.icon ("user-trash-symbolic")) {
                valign = Gtk.Align.CENTER,
                tooltip_text = _("Delete event"),
            };
            remove.add_css_class ("flat");
            remove.add_css_class ("event-delete");
            remove.clicked.connect (() => confirm_delete (remove));
            header.pack_end (remove);
        }
        default_widget = this.save_button;

        var view = new Adw.ToolbarView () { content = scroller };
        view.add_top_bar (header);
        child = view;

        apply_read_only ();
        sync_all ();
        this.clean_state = state_signature ();
        sync_save_label ();
        if (needs_body ()) {
            this.notes_toolbar.sensitive = false;
            owner.load_event_body.begin (this);
        }
        focus_widget = this.invited ? (Gtk.Widget) this.save_button
            : (this.read_only ? (Gtk.Widget) close_button : (Gtk.Widget) this.title_entry);
    }

    private void confirm_delete (Gtk.Button remove) {
        if (this.series_id.length > 0) {
            ask_scope (true, (scope) => {
                this.scope = scope;
                run_delete (remove);
            });
            return;
        }
        var title_text = this.title_entry.text.strip ();
        var alert = new Adw.AlertDialog (
            _("Delete this event?"),
            (title_text.length > 0
                ? _("“%s” will be removed from the calendar.").printf (title_text)
                : _("The event will be removed from the calendar.")) + cancel_notice ()
        );
        alert.add_response ("cancel", _("Cancel"));
        alert.add_response ("delete", _("Delete"));
        alert.set_response_appearance ("delete", Adw.ResponseAppearance.DESTRUCTIVE);
        alert.default_response = "cancel";
        alert.close_response = "cancel";
        alert.response.connect ((response) => {
            if (response == "delete")
                run_delete (remove);
        });
        alert.present (this);
    }

    private void run_delete (Gtk.Button remove) {
        remove.sensitive = false;
        this.save_button.sensitive = false;
        this.owner.delete_editor.begin (this, (obj, res) => {
            try {
                this.owner.delete_editor.end (res);
                this.close ();
            } catch (Error e) {
                remove.sensitive = true;
                sync_validity ();
                this.owner.report_remote_error (e, false);
            }
        });
    }

    /* ---------- sections ---------- */

    private Gtk.Widget build_what () {
        var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 6);
        this.title_entry = new Gtk.Entry () {
            text = this.event_title,
            placeholder_text = _("Add a title"),
            activates_default = true,
            hexpand = true,
        };
        this.title_entry.add_css_class ("event-title-entry");
        this.title_entry.changed.connect (() => {
            sync_validity ();
            if (!this.kind_chosen && !this.read_only)
                set_kind (EventKind.suggest (this.title_entry.text), false);
        });
        var title_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
        title_row.append (build_kind_button ());
        title_row.append (this.title_entry);
        box.append (title_row);

        this.calendar_dot = new Gtk.DrawingArea () {
            content_width = 10,
            content_height = 10,
            valign = Gtk.Align.CENTER,
        };
        this.calendar_dot.set_draw_func ((area, cr, w, h) => {
            var rgba = Gdk.RGBA ();
            if (!rgba.parse (this.owner.color_for (this.calendar_key)))
                rgba.parse ("#3584e4");
            cr.arc (w / 2.0, h / 2.0, double.min (w, h) / 2.0, 0, 2 * Math.PI);
            Gdk.cairo_set_source_rgba (cr, rgba);
            cr.fill ();
        });
        this.calendar_name = new Gtk.Label ("") { ellipsize = Pango.EllipsizeMode.END };
        this.calendar_section = new Gtk.Label ("") { ellipsize = Pango.EllipsizeMode.END };
        this.calendar_section.add_css_class ("dim-label");
        var chip = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
        chip.append (this.calendar_dot);
        chip.append (this.calendar_name);
        chip.append (this.calendar_section);
        chip.append (new Gtk.Image.from_icon_name (Utils.icon ("pan-down-symbolic")));

        var list = new Gtk.ListBox () { selection_mode = Gtk.SelectionMode.NONE };
        list.add_css_class ("navigation-sidebar");
        for (uint i = 0; i < this.choices.length; i++) {
            var choice = this.choices[i];
            var row_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 10) {
                margin_top = 4,
                margin_bottom = 4,
            };
            var dot = new Gtk.DrawingArea () {
                content_width = 10,
                content_height = 10,
                valign = Gtk.Align.CENTER,
            };
            var color = choice.color;
            dot.set_draw_func ((area, cr, w, h) => {
                var rgba = Gdk.RGBA ();
                if (!rgba.parse (color))
                    rgba.parse ("#3584e4");
                cr.arc (w / 2.0, h / 2.0, double.min (w, h) / 2.0, 0, 2 * Math.PI);
                Gdk.cairo_set_source_rgba (cr, rgba);
                cr.fill ();
            });
            var labels = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            labels.append (new Gtk.Label (choice.name) { xalign = 0 });
            if (choice.section.length > 0) {
                var section = new Gtk.Label (choice.section) { xalign = 0 };
                section.add_css_class ("caption");
                section.add_css_class ("dim-label");
                labels.append (section);
            }
            row_box.append (dot);
            row_box.append (labels);
            var row = new Gtk.ListBoxRow () { child = row_box };
            row.set_data ("key", choice.key);
            list.append (row);
        }
        list.row_activated.connect ((row) => {
            this.calendar_key = row.get_data<string> ("key");
            this.calendar_popover.popdown ();
            sync_calendar ();
            this.strip.queue_draw ();
        });
        this.calendar_popover = new Gtk.Popover () { child = list };
        this.calendar_button = new Gtk.MenuButton () {
            child = chip,
            popover = this.calendar_popover,
            halign = Gtk.Align.START,
            always_show_arrow = false,
        };
        this.calendar_button.add_css_class ("flat");
        this.calendar_button.add_css_class ("event-calendar-chip");
        box.append (this.calendar_button);
        return box;
    }

    /* Kind picker: a square button holding the kind's icon, opening a grid
     * of the twelve kinds plus None. */
    private Gtk.Widget build_kind_button () {
        this.kind_image = new Gtk.Image () { pixel_size = 24 };
        var grid = new Gtk.Grid () {
            column_spacing = 4,
            row_spacing = 4,
            column_homogeneous = true,
            margin_top = 6,
            margin_bottom = 6,
            margin_start = 6,
            margin_end = 6,
        };
        string[] ids = {};
        foreach (var id in EventKind.IDS)
            ids += id;
        ids += "";
        for (int i = 0; i < ids.length; i++) {
            var id = ids[i];
            var cell = new Gtk.Box (Gtk.Orientation.VERTICAL, 4) {
                margin_top = 6,
                margin_bottom = 6,
            };
            cell.append (new Gtk.Image.from_icon_name (EventKind.icon (id)) { pixel_size = 24 });
            var name = new Gtk.Label (EventKind.label (id)) {
                ellipsize = Pango.EllipsizeMode.END,
                max_width_chars = 12,
            };
            name.add_css_class ("caption");
            cell.append (name);
            var pick = new Gtk.Button () { child = cell, tooltip_text = EventKind.label (id) };
            pick.add_css_class ("flat");
            pick.add_css_class ("event-kind-cell");
            pick.clicked.connect (() => {
                this.kind_popover.popdown ();
                set_kind (id, true);
            });
            /* None sits alone on the last row, centred. */
            if (id.length == 0)
                grid.attach (pick, 1, i / 4, 2, 1);
            else
                grid.attach (pick, i % 4, i / 4);
        }
        this.kind_popover = new Gtk.Popover () { child = grid };
        this.kind_button = new Gtk.MenuButton () {
            child = this.kind_image,
            popover = this.kind_popover,
            valign = Gtk.Align.CENTER,
            always_show_arrow = false,
        };
        this.kind_button.add_css_class ("event-kind-button");
        sync_kind ();
        return this.kind_button;
    }

    private void set_kind (string id, bool chosen) {
        if (chosen)
            this.kind_chosen = true;
        var changed = id != this.kind;
        this.kind = id;
        sync_kind ();
        if (changed || chosen)
            apply_kind_defaults ();
    }

    private void sync_kind () {
        if (this.kind_image == null)
            return;
        this.kind_image.icon_name = EventKind.icon (this.kind);
        if (this.kind.length == 0) {
            this.kind_button.tooltip_text = _("Choose a kind");
            this.kind_button.remove_css_class ("suggested");
            this.kind_image.add_css_class ("dim-label");
        } else {
            this.kind_image.remove_css_class ("dim-label");
            this.kind_button.tooltip_text = this.kind_chosen
                ? EventKind.label (this.kind)
                : _("%s (suggested from the title)").printf (EventKind.label (this.kind));
            if (this.kind_chosen)
                this.kind_button.remove_css_class ("suggested");
            else
                this.kind_button.add_css_class ("suggested");
        }
        sync_save_label ();
    }

    private void apply_kind_defaults () {
        if (!this.is_new || this.read_only)
            return;
        if (!this.length_touched)
            apply_kind_length ();
        apply_option_defaults ();
    }

    /* New events: reminder and "show as" follow kind and all day until the
     * user picks them. */
    private void apply_option_defaults () {
        if (!this.is_new || this.read_only || this.reminder_drop == null)
            return;
        if (!this.reminder_touched)
            this.reminder = EventKind.default_reminder (this.kind, this.all_day);
        if (!this.show_as_touched)
            this.show_as = EventKind.default_show_as (this.kind, this.all_day);
        this.syncing = true;
        sync_options ();
        this.syncing = false;
    }

    private void apply_kind_length () {
        this.applying_kind = true;
        if (EventKind.default_all_day (this.kind)) {
            if (!this.all_day) {
                toggle_all_day (true);
                this.all_day_from_kind = true;
            }
        } else {
            if (this.all_day && this.all_day_from_kind) {
                toggle_all_day (false);
                this.all_day_from_kind = false;
            }
            var minutes = EventKind.default_minutes (this.kind);
            if (!this.all_day)
                set_end_to (this.start.add_minutes (minutes > 0 ? minutes : 60));
        }
        this.applying_kind = false;
    }

    private Gtk.Widget build_when () {
        var card = section_card ();
        var grid = new Gtk.Grid () {
            column_spacing = 8,
            row_spacing = 8,
        };
        this.start_calendar = new Gtk.Calendar ();
        this.end_calendar = new Gtk.Calendar ();
        this.start_date_button = date_button (this.start_calendar);
        this.end_date_button = date_button (this.end_calendar);
        this.start_field = new EventTimeField ();
        this.end_field = new EventTimeField ();
        this.duration_label = new Gtk.Label ("") {
            xalign = 0,
            hexpand = true,
        };
        this.duration_label.add_css_class ("dim-label");
        this.duration_label.add_css_class ("numeric");

        /* All day comes first: switching it hides the time fields before
         * anyone fills them in. */
        var all_day_label = new Gtk.Label (_("All day")) {
            hexpand = true,
            xalign = 0,
        };
        this.all_day_switch = new Gtk.Switch () {
            active = this.all_day,
            valign = Gtk.Align.CENTER,
        };
        this.all_day_switch.notify["active"].connect (() => {
            if (this.syncing)
                return;
            toggle_all_day (this.all_day_switch.active);
        });
        var all_day_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
        all_day_row.append (all_day_label);
        all_day_row.append (this.all_day_switch);
        card.append (all_day_row);

        grid.attach (field_caption (_("Starts")), 0, 0);
        grid.attach (this.start_date_button, 1, 0);
        grid.attach (this.start_field, 2, 0);
        grid.attach (field_caption (_("Ends")), 0, 1);
        grid.attach (this.end_date_button, 1, 1);
        grid.attach (this.end_field, 2, 1);
        grid.attach (this.duration_label, 3, 1);
        card.append (grid);

        this.start_calendar.day_selected.connect (() => {
            if (this.syncing)
                return;
            var picked = this.start_calendar.get_date ();
            var moved = new DateTime.local (picked.get_year (), picked.get_month (), picked.get_day_of_month (),
                this.start.get_hour (), this.start.get_minute (), 0);
            shift_start_to (moved);
            this.start_date_button.popover.popdown ();
        });
        this.end_calendar.day_selected.connect (() => {
            if (this.syncing)
                return;
            var picked = this.end_calendar.get_date ();
            DateTime moved;
            if (this.all_day)
                moved = day_of (picked).add_days (1);
            else
                moved = new DateTime.local (picked.get_year (), picked.get_month (), picked.get_day_of_month (),
                    this.end.get_hour (), this.end.get_minute (), 0);
            set_end_to (moved);
            this.end_date_button.popover.popdown ();
        });
        this.start_field.picked.connect ((h, m) => {
            shift_start_to (new DateTime.local (this.start.get_year (), this.start.get_month (),
                this.start.get_day_of_month (), h, m, 0));
        });
        this.end_field.picked.connect ((h, m) => {
            var moved = new DateTime.local (this.end.get_year (), this.end.get_month (),
                this.end.get_day_of_month (), h, m, 0);
            /* "18:00 → 01:00" means the next day, as people expect. */
            if (moved.compare (this.start) <= 0 && same_day (this.start, this.end))
                moved = moved.add_days (1);
            set_end_to (moved);
        });

        this.chips = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6) {
            valign = Gtk.Align.CENTER,
        };
        int[] presets = { 15, 30, 60, 120 };
        foreach (var minutes in presets) {
            var chip = new Gtk.Button.with_label (CalendarTime.format_duration (minutes)) {
                valign = Gtk.Align.CENTER,
            };
            chip.add_css_class ("event-chip");
            chip.set_data ("minutes", minutes);
            chip.clicked.connect (() => {
                set_end_to (this.start.add_minutes (chip.get_data<int> ("minutes")));
            });
            this.chips.append (chip);
        }
        this.chips.margin_start = 8;
        grid.attach (this.chips, 3, 0);

        this.strip = new EventDayStrip (this);
        card.append (this.strip);

        this.conflict_label = new Gtk.Label ("") {
            xalign = 0,
            wrap = true,
            hexpand = true,
        };
        this.conflict_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
        this.conflict_box.add_css_class ("event-conflict");
        this.conflict_box.append (new Gtk.Image.from_icon_name (Utils.icon ("dialog-warning-symbolic")) {
            valign = Gtk.Align.START,
        });
        this.conflict_box.append (this.conflict_label);
        card.append (this.conflict_box);
        card.append (build_options ());

        return titled (_("When"), card);
    }

    /* Reminder and how the time shows to others: one row at the foot of
     * the When card, so the dialog stays short. */
    private Gtk.Widget build_options () {
        this.reminder_drop = new Gtk.DropDown (null, null) {
            hexpand = true,
            halign = Gtk.Align.START,
        };
        this.reminder_drop.notify["selected"].connect (() => {
            if (this.syncing)
                return;
            var index = (int) this.reminder_drop.selected;
            if (index >= 0 && index < this.reminder_values.length) {
                this.reminder = this.reminder_values[index];
                this.reminder_touched = true;
                sync_save_label ();
            }
        });
        string[] shows = {
            C_("show as", "Free"), C_("show as", "Tentative"), C_("show as", "Busy"),
            C_("show as", "Away"), C_("show as", "Working elsewhere"),
        };
        this.show_as_drop = new Gtk.DropDown.from_strings (shows) {
            hexpand = true,
            halign = Gtk.Align.START,
        };
        this.show_as_drop.notify["selected"].connect (() => {
            if (this.syncing)
                return;
            this.show_as = SHOW_AS[(int) this.show_as_drop.selected.clamp (0, SHOW_AS.length - 1)];
            this.show_as_touched = true;
            sync_save_label ();
        });
        this.reminder_drop.hexpand = false;
        this.show_as_drop.hexpand = false;
        var row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
        row.add_css_class ("event-options");
        var bell = new Gtk.Image.from_icon_name ("letter-event-reminder-symbolic") {
            tooltip_text = _("Reminder"),
        };
        bell.add_css_class ("dim-label");
        this.reminder_drop.tooltip_text = _("Reminder");
        this.show_as_drop.tooltip_text = _("Show as");
        var spacer = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) { hexpand = true };
        row.append (bell);
        row.append (this.reminder_drop);
        row.append (spacer);
        row.append (field_caption (_("Show as")));
        row.append (this.show_as_drop);
        row.append (build_repeat ());
        return row;
    }

    private const string[] SHOW_AS = { "free", "tentative", "busy", "oof", "workingElsewhere" };

    /* Repeat: an on/off icon; its popover lists the rules and, while the
     * event repeats, the last day. */
    private Gtk.Widget build_repeat () {
        this.until_calendar = new Gtk.Calendar ();
        this.until_calendar.day_selected.connect (() => {
            if (this.syncing || this.recurrence == null)
                return;
            var picked = this.until_calendar.get_date ();
            this.recurrence.until = picked.format ("%Y-%m-%d");
            this.until_button.popover.popdown ();
            sync_until ();
        });
        var no_end = new Gtk.Button.with_label (_("No end")) {
            margin_top = 6,
        };
        no_end.add_css_class ("flat");
        no_end.clicked.connect (() => {
            if (this.recurrence != null)
                this.recurrence.until = "";
            this.until_button.popover.popdown ();
            sync_until ();
        });
        var pop_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
        pop_box.append (this.until_calendar);
        pop_box.append (no_end);
        this.until_button = new Gtk.MenuButton () {
            popover = new Gtk.Popover () { child = pop_box },
            always_show_arrow = false,
            tooltip_text = _("Last day of the series"),
        };
        this.until_button.add_css_class ("event-date-button");
        this.until_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8) {
            margin_top = 6,
            margin_start = 8,
            margin_end = 8,
        };
        this.until_box.append (field_caption (_("Until")));
        this.until_box.append (this.until_button);

        this.repeat_list = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
        var content = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
            margin_top = 4,
            margin_bottom = 4,
        };
        content.append (this.repeat_list);
        content.append (this.until_box);
        this.repeat_button = new Gtk.MenuButton () {
            icon_name = "letter-event-repeat-symbolic",
            popover = new Gtk.Popover () { child = content },
            valign = Gtk.Align.CENTER,
            always_show_arrow = false,
        };
        this.repeat_button.add_css_class ("flat");
        this.repeat_button.add_css_class ("event-repeat-button");
        return this.repeat_button;
    }

    private void pick_repeat (string id) {
        if (this.syncing)
            return;
        this.repeat_button.popover.popdown ();
        var current = this.recurrence != null ? this.recurrence.choice_id () : "";
        if (id == current)
            return;
        if (id == "") {
            this.recurrence = null;
        } else if (id != "custom") {
            var until = this.recurrence != null ? this.recurrence.until : "";
            this.recurrence = new Recurrence.choice (id);
            this.recurrence.until = until;
        }
        sync_repeat ();
    }

    private string repeat_labels_for = "";

    /* Labels follow the start day ("every week on Thursday"); the list is
     * rebuilt only when they change. */
    private void sync_repeat () {
        if (this.repeat_button == null)
            return;
        var current_id = this.recurrence != null ? this.recurrence.choice_id () : "";
        var labels_key = this.start.format ("%Y-%m-%d") + "|" + (current_id == "custom" ? this.recurrence.label (this.start) : "");
        if (labels_key != this.repeat_labels_for) {
            this.repeat_labels_for = labels_key;
            string[] ids = { "" };
            string[] labels = { _("Does not repeat") };
            foreach (var id in Recurrence.CHOICES) {
                ids += id;
                labels += Recurrence.label_for (id, this.start);
            }
            if (current_id == "custom") {
                ids += "custom";
                labels += this.recurrence.label (this.start);
            }
            Gtk.Widget? child;
            while ((child = this.repeat_list.get_first_child ()) != null)
                this.repeat_list.remove (child);
            this.repeat_ids = ids;
            this.repeat_labels = labels;
            this.repeat_checks = {};
            for (int i = 0; i < ids.length; i++) {
                var id = ids[i];
                var check = new Gtk.Image.from_icon_name ("letter-attendee-accepted-symbolic");
                check.add_css_class ("event-repeat-check");
                var line = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
                line.append (check);
                line.append (new Gtk.Label (labels[i]) { xalign = 0, hexpand = true });
                var pick = new Gtk.Button () { child = line };
                pick.add_css_class ("flat");
                pick.clicked.connect (() => pick_repeat (id));
                this.repeat_checks += check;
                this.repeat_list.append (pick);
            }
        }
        string shown = _("Does not repeat");
        for (int i = 0; i < this.repeat_ids.length; i++) {
            var on = this.repeat_ids[i] == current_id;
            this.repeat_checks[i].opacity = on ? 1 : 0;
            if (on)
                shown = this.repeat_labels[i];
        }
        if (this.recurrence != null) {
            this.repeat_button.add_css_class ("active");
            this.repeat_button.tooltip_text = _("Repeats: %s").printf (shown);
        } else {
            this.repeat_button.remove_css_class ("active");
            this.repeat_button.tooltip_text = _("Does not repeat");
        }
        sync_until ();
    }

    private void sync_until () {
        var was = this.syncing;
        this.syncing = true;
        this.until_box.visible = this.recurrence != null && this.recurrence.editable;
        if (this.recurrence != null && this.recurrence.until.length > 0) {
            var parts = this.recurrence.until.split ("-");
            if (parts.length == 3) {
                var day = new DateTime.local (int.parse (parts[0]), int.parse (parts[1]), int.parse (parts[2]), 0, 0, 0);
                this.until_button.label = date_text (day);
                select_day (this.until_calendar, day);
            }
        } else {
            this.until_button.label = _("No end");
            select_day (this.until_calendar, this.start.add_months (3));
        }
        this.syncing = was;
        sync_save_label ();
    }

    /* Choices depend on all day; an unusual stored value gets its own row. */
    private void sync_options () {
        int[] values;
        string[] labels = {};
        if (this.all_day)
            values = { -1, EventKind.ALL_DAY_DAY_BEFORE, EventKind.ALL_DAY_DAY_BEFORE + 1440, EventKind.ALL_DAY_DAY_BEFORE + 6 * 1440 };
        else
            values = { -1, 0, 5, 15, 30, 60, 120, 1440 };
        var found = false;
        foreach (var v in values)
            found = found || v == this.reminder;
        if (!found)
            values += this.reminder;
        uint selected = 0;
        for (int i = 0; i < values.length; i++) {
            labels += reminder_label (values[i], this.all_day);
            if (values[i] == this.reminder)
                selected = i;
        }
        this.reminder_values = values;
        this.reminder_drop.model = new Gtk.StringList (labels);
        this.reminder_drop.selected = selected;
        uint shown = 2;
        for (int i = 0; i < SHOW_AS.length; i++) {
            if (SHOW_AS[i] == this.show_as)
                shown = i;
        }
        this.show_as_drop.selected = shown;
    }

    private static string reminder_label (int minutes, bool all_day) {
        if (minutes < 0)
            return C_("reminder", "None");
        if (all_day && minutes >= EventKind.ALL_DAY_DAY_BEFORE && (minutes - EventKind.ALL_DAY_DAY_BEFORE) % 1440 == 0) {
            var days = 1 + (minutes - EventKind.ALL_DAY_DAY_BEFORE) / 1440;
            if (days == 7)
                return _("A week before at 9:00");
            return ngettext ("%d day before at 9:00", "%d days before at 9:00", days).printf (days);
        }
        if (minutes == 0)
            return _("At the start");
        return _("%s before").printf (CalendarTime.format_duration (minutes));
    }

    private Gtk.Widget build_where () {
        this.place_entry = new Gtk.Entry () {
            text = this.place,
            placeholder_text = _("Add a place"),
            primary_icon_name = Utils.icon ("mark-location-symbolic"),
            hexpand = true,
        };
        this.place_entry.changed.connect (sync_save_label);
        return titled (_("Where"), this.place_entry);
    }

    private Gtk.Widget build_notes () {
        /* The notes take whatever height the window leaves. */
        this.notes_editor = new ComposeHtmlView (null, false, false, false, "",
            this.initial_notes_html.length > 0 ? this.initial_notes_html : "<p><br></p>") {
            height_request = 120,
            vexpand = true,
        };
        this.notes_editor.add_css_class ("event-notes-editor");
        this.notes_editor.content_changed.connect (() => {
            if (!this.notes_settled || this.read_only)
                return;
            this.notes_changed = true;
            sync_save_label ();
        });
        this.notes_editor.ready.connect (() => {
            this.notes_editor.add_style.begin ("#editor { min-height: calc(100vh - 32px); }");
            /* Microsoft events wait for their full notes. */
            if (!needs_body ())
                this.notes_settled = true;
            if (this.read_only || needs_body ())
                this.notes_editor.set_editable.begin (false);
        });
        this.notes_toolbar = new FormatToolbar (this.notes_editor);
        this.notes_toolbar.insert_image.connect (() => ComposeExtras.prompt_insert_image.begin (this, this.notes_editor));
        /* Files are added from the toolbar, as in a mail. */
        this.attach_button = new Gtk.Button.from_icon_name (Utils.icon ("mail-attachment-symbolic")) {
            valign = Gtk.Align.CENTER,
            tooltip_text = _("Attach file"),
        };
        this.attach_button.add_css_class ("flat");
        this.attach_button.clicked.connect (() => pick_files.begin ());
        this.notes_toolbar.append (this.attach_button);
        var card = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
            vexpand = true,
            overflow = Gtk.Overflow.HIDDEN,
        };
        card.add_css_class ("card");
        card.add_css_class ("event-notes-card");
        /* Editing the short preview would replace Outlook's full notes. */
        this.notes_offline = new Adw.Banner (_("The full notes could not be loaded from Outlook, so they cannot be edited for now.")) {
            button_label = _("Try again"),
            revealed = false,
        };
        this.notes_offline.button_clicked.connect (() => {
            this.notes_offline.revealed = false;
            this.owner.load_event_body.begin (this);
        });
        card.append (this.notes_offline);
        card.append (this.notes_toolbar);
        card.append (new Gtk.Separator (Gtk.Orientation.HORIZONTAL));
        card.append (this.notes_editor);

        this.files_box = new Adw.WrapBox () {
            child_spacing = 6,
            line_spacing = 6,
        };
        var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 8) { vexpand = true };
        box.append (card);
        box.append (this.files_box);
        sync_files ();
        var section = titled (_("Notes"), box);
        section.vexpand = true;
        return section;
    }

    /* As tall as the Letter window allows: Adwaita trims the sheet to its
     * own margin, which shrinks with the window, so it always fits. */
    private void follow_window_height () {
        var window = this.owner.get_root () as Gtk.Window;
        if (window == null)
            return;
        fit_window (window);
        var resized = window.notify["default-height"].connect (() => fit_window (window));
        var maximized = window.notify["maximized"].connect (() => Idle.add (() => {
            fit_window (window);
            return Source.REMOVE;
        }));
        this.closed.connect (() => {
            window.disconnect (resized);
            window.disconnect (maximized);
        });
    }

    private void fit_window (Gtk.Window window) {
        var h = window.get_height ();
        if (h > 0)
            this.content_height = int.max (360, h);
    }

    /* An event already on Microsoft: its notes and files come from Outlook. */
    private bool needs_body () {
        return !this.body_loaded && this.original_key.has_prefix ("graph|")
            && this.event_id.length > 0 && !PimJournal.is_pending_id (this.event_id);
    }

    /* Called by the calendar with Outlook's full body (null: offline).
     * Without it the notes stay as they are, read-only: the rest of the
     * event can still be changed, and the notes are left alone on save. */
    internal void body_arrived (LetterGraph.EventBody? body) {
        if (body == null) {
            if (!this.read_only)
                this.notes_offline.revealed = true;
            return;
        }
        this.notes_offline.revealed = false;
        if (!this.read_only)
            this.notes_toolbar.sensitive = true;
        this.body_loaded = true;
        this.files = new GenericArray<EventFileItem> ();
        this.inline_files = new GenericArray<EventFileItem> ();
        foreach (var f in body.files) {
            var item = new EventFileItem () {
                id = f.id,
                name = f.name,
                mime = f.mime,
                data = f.data,
                inline_part = f.is_inline && f.content_id.length > 0,
                content_id = f.content_id,
            };
            if (item.inline_part)
                this.inline_files.add (item);
            else
                this.files.add (item);
        }
        var html = body.is_html ? body_inner (body.content) : plain_to_html (body.content);
        /* cid: images show as data: inside the editor. */
        foreach (var item in this.inline_files) {
            if (item.data == null)
                continue;
            html = html.replace ("cid:" + item.content_id, data_uri (item));
        }
        this.notes_html = html;
        sync_files ();
        this.notes_editor.set_editor_html.begin (html, () => {
            this.notes_settled = true;
            if (!this.read_only)
                this.notes_editor.set_editable.begin (true);
        });
    }

    private static string data_uri (EventFileItem item) {
        return "data:%s;base64,%s".printf (item.mime, Base64.encode (item.data.get_data ()));
    }

    private static string plain_to_html (string text) {
        return Markup.escape_text (text.strip ()).replace ("\n", "<br>");
    }

    /* Outlook sends a whole document: the editor wants what is in <body>. */
    private static string body_inner (string html) {
        try {
            var re = new Regex ("<body[^>]*>(.*)</body>", RegexCompileFlags.DOTALL | RegexCompileFlags.CASELESS);
            MatchInfo info;
            if (re.match (html, 0, out info))
                return info.fetch (1);
        } catch (RegexError e) {
        }
        return html;
    }

    private void sync_files () {
        if (this.files_box == null)
            return;
        Gtk.Widget? child;
        while ((child = this.files_box.get_first_child ()) != null)
            this.files_box.remove (child);
        foreach (var item in this.files) {
            var chip = new AttachmentChip (item.to_attachment (), !this.read_only);
            var file = item;
            chip.removed.connect (() => {
                this.files.remove (file);
                if (file.id.length > 0)
                    this.removed_file_ids += file.id;
                sync_files ();
                sync_save_label ();
            });
            this.files_box.append (chip);
        }
        this.files_box.visible = this.files.length > 0;
    }

    private async void pick_files () {
        var chooser = new Gtk.FileDialog () { title = _("Attach file") };
        try {
            var picked = yield chooser.open_multiple (get_root () as Gtk.Window, null);
            for (uint i = 0; i < picked.get_n_items (); i++) {
                var file = (File) picked.get_item (i);
                uint8[] raw;
                yield file.load_contents_async (null, out raw, null);
                string mime = "application/octet-stream";
                try {
                    var info = yield file.query_info_async (FileAttribute.STANDARD_CONTENT_TYPE, FileQueryInfoFlags.NONE, Priority.DEFAULT, null);
                    mime = ContentType.get_mime_type (info.get_content_type () ?? "") ?? mime;
                } catch (Error e) {
                }
                this.files.add (new EventFileItem () {
                    name = file.get_basename () ?? _("Attachment"),
                    mime = mime,
                    data = new Bytes.take ((owned) raw),
                    is_new = true,
                });
            }
            sync_files ();
            sync_save_label ();
        } catch (Error e) {
            if (!(e is Gtk.DialogError.DISMISSED) && !(e is IOError.CANCELLED))
                this.owner.report_remote_error (e, true);
        }
    }

    /* The notes as they will be stored: on Microsoft, pictures travel as
     * inline attachments (cid:), new ones included. */
    private async void collect_notes () {
        string plain = "";
        string html = "";
        try {
            yield this.notes_editor.get_bodies (out plain, out html);
        } catch (Error e) {
            warning ("Event notes: %s", e.message);
            return;
        }
        this.notes_text = plain.strip ();
        if (this.calendar_key.has_prefix ("graph|"))
            html = pictures_to_cid (html);
        this.notes_html = is_blank_html (html) ? "" : html;
    }

    private string pictures_to_cid (string html) {
        var result = html;
        foreach (var item in this.inline_files) {
            if (item.data != null)
                result = result.replace (data_uri (item), "cid:" + item.content_id);
        }
        try {
            var re = new Regex ("src=\"(data:([a-z]+/[a-z0-9.+-]+);base64,([A-Za-z0-9+/=]+))\"", RegexCompileFlags.CASELESS);
            MatchInfo info;
            while (re.match (result, 0, out info)) {
                var uri = info.fetch (1);
                var item = new EventFileItem () {
                    name = "image%u.%s".printf (this.inline_files.length + 1, info.fetch (2).has_suffix ("png") ? "png" : "jpg"),
                    mime = info.fetch (2),
                    data = new Bytes.take (Base64.decode (info.fetch (3))),
                    inline_part = true,
                    content_id = "%s@letter".printf (Uuid.string_random ()),
                    is_new = true,
                };
                this.inline_files.add (item);
                result = result.replace (uri, "cid:" + item.content_id);
            }
        } catch (RegexError e) {
        }
        return result;
    }

    private static bool is_blank_html (string html) {
        var t = html.strip ().down ().replace (" ", "");
        return t.length == 0 || t == "<br>" || t == "<p><br></p>" || t == "<p></p>" || t == "<div><br></div>";
    }

    /* ---------- small builders ---------- */

    private static Gtk.Box section_card () {
        var card = new Gtk.Box (Gtk.Orientation.VERTICAL, 12);
        card.add_css_class ("card");
        card.add_css_class ("event-card");
        return card;
    }

    private static Gtk.Widget titled (string heading, Gtk.Widget content) {
        var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 6);
        var label = new Gtk.Label (heading) { xalign = 0 };
        label.add_css_class ("heading");
        label.add_css_class ("dim-label");
        box.append (label);
        box.append (content);
        return box;
    }

    private static Gtk.Label field_caption (string text) {
        var label = new Gtk.Label (text) { xalign = 0 };
        label.add_css_class ("dim-label");
        return label;
    }

    private static Gtk.MenuButton date_button (Gtk.Calendar calendar) {
        var popover = new Gtk.Popover () { child = calendar };
        var button = new Gtk.MenuButton () {
            popover = popover,
            always_show_arrow = false,
        };
        button.add_css_class ("event-date-button");
        return button;
    }

    /* ---------- state changes ---------- */

    private void shift_start_to (DateTime moved) {
        var length = this.end.to_unix () - this.start.to_unix ();
        this.start = moved;
        this.end = moved.add_seconds ((double) length);
        sync_all ();
    }

    private void set_end_to (DateTime moved) {
        if (!this.applying_kind)
            this.length_touched = true;
        if (moved.compare (this.start) <= 0) {
            /* Ending before the start drags the start along. */
            var length = this.end.to_unix () - this.start.to_unix ();
            this.start = moved.add_seconds (-(double) length);
        }
        this.end = moved;
        sync_all ();
    }

    /* Called by the strip while dragging. */
    internal void move_to (DateTime moved_start) {
        shift_start_to (moved_start);
    }

    private void toggle_all_day (bool on) {
        if (!this.applying_kind) {
            this.length_touched = true;
            this.all_day_from_kind = false;
        }
        this.all_day = on;
        apply_option_defaults ();
        if (on) {
            var first = day_of (this.start);
            var last = day_of (this.end.add_seconds (-1));
            this.start = first;
            this.end = last.add_days (1);
        } else {
            var first = day_of (this.start);
            var from = same_day (first, new DateTime.now_local ())
                ? CalendarTime.round_up (new DateTime.now_local ())
                : first.add_hours (9);
            this.start = from;
            this.end = from.add_hours (1);
        }
        sync_all ();
    }

    private void sync_all () {
        this.syncing = true;
        this.start_date_button.label = date_text (this.start);
        var last_day = this.all_day ? this.end.add_days (-1) : this.end;
        this.end_date_button.label = date_text (last_day);
        select_day (this.start_calendar, this.start);
        select_day (this.end_calendar, last_day);
        this.start_field.set_time (this.start);
        this.end_field.set_time (this.end);
        this.end_field.reference = this.start;
        this.all_day_switch.active = this.all_day;
        this.start_field.visible = !this.all_day;
        this.end_field.visible = !this.all_day;
        this.chips.visible = !this.all_day && !this.read_only;
        var minutes = (this.end.to_unix () - this.start.to_unix ()) / 60;
        this.duration_label.label = CalendarTime.format_duration (minutes);
        this.strip.visible = !this.all_day && same_day (this.start, this.end.add_seconds (-1));
        this.strip.queue_draw ();
        if (this.reminder_drop != null)
            sync_options ();
        sync_repeat ();
        this.syncing = false;
        sync_calendar ();
        sync_conflicts ();
        sync_validity ();
    }

    private void sync_calendar () {
        string name = "";
        string section = "";
        for (uint i = 0; i < this.choices.length; i++) {
            if (this.choices[i].key == this.calendar_key) {
                name = this.choices[i].calendar_name;
                section = this.choices[i].section;
            }
        }
        if (name.length == 0)
            name = _("Calendar");
        this.calendar_name.label = name;
        this.calendar_section.label = section;
        this.calendar_section.visible = section.length > 0;
        this.calendar_dot.queue_draw ();
        /* Invitations go through Outlook or Google: server calendars only. */
        if (this.people_section != null)
            this.people_section.visible = remote_key (this.calendar_key)
                && (this.is_organizer || this.attendees.length > 0);
        /* Google keeps event files in Drive, out of Letter's reach. */
        if (this.attach_button != null)
            this.attach_button.visible = !this.calendar_key.has_prefix ("google|");
        sync_save_label ();
    }

    /* ---------- invitees ---------- */

    private const string[] ANSWERS = { "accepted", "tentativelyAccepted", "declined" };

    private Gtk.Widget build_people () {
        var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 8);
        this.people_summary = new Gtk.Label ("") {
            xalign = 0,
            wrap = true,
        };
        this.people_summary.add_css_class ("dim-label");
        this.people_summary.add_css_class ("caption");
        if (this.is_organizer) {
            this.invite_row = new RecipientEditor (_("Invite"), null);
            var app = GLib.Application.get_default () as Application;
            if (app != null)
                this.invite_row.bind_contacts (app.contacts);
            this.invite_row.chip_states = attendee_states (this.original_attendees);
            this.invite_row.removable_chips = !this.read_only;
            this.invite_row.confirm_removal = true;
            this.invite_row.set_recipients (recipients_of (this.attendees));
            this.invite_row.removal_requested.connect (confirm_uninvite);
            this.invite_row.recipients_changed.connect (() => {
                sync_save_label ();
                /* Inviting someone makes it a meeting, unless a kind was picked. */
                if (this.invite_row.recipients ().length > 0 && (this.kind.length == 0 || !this.kind_chosen))
                    set_kind ("meeting", true);
            });
            var list = new Gtk.ListBox () {
                selection_mode = Gtk.SelectionMode.NONE,
            };
            list.add_css_class ("boxed-list");
            list.append (this.invite_row);
            box.append (list);
        } else {
            var organizer = new Gtk.Label (_("Organized by %s").printf (this.organizer)) {
                xalign = 0,
                wrap = true,
                selectable = true,
            };
            box.append (organizer);
            this.answer_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
            this.answer_box.add_css_class ("linked");
            string[] labels = { _("Accept"), _("Maybe"), _("Decline") };
            for (int i = 0; i < ANSWERS.length; i++) {
                var answer = ANSWERS[i];
                var button = new Gtk.ToggleButton.with_label (labels[i]) {
                    active = this.my_response == answer,
                };
                button.clicked.connect (() => answer_invitation (answer));
                this.answer_buttons += button;
                this.answer_box.append (button);
            }
            box.append (this.answer_box);
            var people = guests ();
            var states = attendee_states (this.original_attendees);
            var pills = new Adw.WrapBox () {
                child_spacing = 6,
                line_spacing = 6,
            };
            for (uint i = 0; i < people.length; i++)
                pills.append (attendee_pill (people[i], states.lookup (people[i].email.down ())));
            pills.visible = people.length > 0;
            box.append (pills);
        }
        box.append (this.people_summary);
        if (this.is_organizer) {
            this.proposals_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 6);
            var people = parse_attendees (this.original_attendees);
            for (uint i = 0; i < people.length; i++) {
                if (people[i].proposed_start > 0)
                    add_proposal (people[i].name.length > 0 ? people[i].name : people[i].email,
                        people[i].proposed_start, people[i].proposed_end);
            }
            box.append (this.proposals_box);
        }
        sync_people_summary ();
        return titled (_("Participants"), box);
    }

    private void answer_invitation (string answer) {
        if (this.syncing)
            return;
        this.syncing = true;
        for (int i = 0; i < ANSWERS.length; i++)
            this.answer_buttons[i].active = ANSWERS[i] == answer;
        this.syncing = false;
        if (answer == this.my_response)
            return;
        this.my_response = answer;
        this.owner.respond_editor (this, answer);
    }

    /* "2 accepted · 1 declined · 1 no reply", from Outlook's last word. */
    /* The invitees, without the organiser (already named above them). */
    private GenericArray<Attendee> guests () {
        var people = parse_attendees (this.original_attendees);
        var host = (Utils.email_from_header (this.organizer) ?? "").strip ().down ();
        if (host.length == 0)
            return people;
        var list = new GenericArray<Attendee> ();
        for (uint i = 0; i < people.length; i++) {
            if (people[i].email.strip ().down () != host)
                list.add (people[i]);
        }
        return list;
    }

    /* A guest suggested another time: show it, one click puts it in the
     * editor; Send then tells everyone. */
    public void add_proposal (string who, int64 start_unix, int64 end_unix) {
        if (this.proposals_box == null || this.read_only || end_unix <= start_unix)
            return;
        var key = "%lld|%lld".printf (start_unix, end_unix);
        var from = new DateTime.from_unix_local (start_unix);
        var to = new DateTime.from_unix_local (end_unix);
        var when = same_day (from, to)
            ? "%s, %s–%s".printf (date_text (from), from.format ("%H:%M"), to.format ("%H:%M"))
            : "%s %s – %s %s".printf (date_text (from), from.format ("%H:%M"), date_text (to), to.format ("%H:%M"));
        var shown = this.proposal_rows.lookup (key);
        if (shown != null) {
            shown.label = _("%s proposes %s").printf (who, when);
            return;
        }
        var row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
        row.add_css_class ("event-proposal");
        row.append (new Gtk.Image.from_icon_name ("letter-attendee-tentative-symbolic") { valign = Gtk.Align.CENTER });
        var text = new Gtk.Label (_("%s proposes %s").printf (who, when)) {
            xalign = 0,
            wrap = true,
            hexpand = true,
        };
        row.append (text);
        this.proposal_rows.set (key, text);
        var use = new Gtk.Button.with_label (_("Use this time")) { valign = Gtk.Align.CENTER };
        use.add_css_class ("pill");
        use.clicked.connect (() => {
            this.all_day = false;
            shift_start_to (from);
            set_end_to (to);
            use.sensitive = false;
            use.label = _("Chosen");
        });
        row.append (use);
        this.proposals_box.append (row);
    }

    private void sync_people_summary () {
        int yes = 0, maybe = 0, no = 0, waiting = 0;
        var people = guests ();
        for (uint p = 0; p < people.length; p++) {
            var a = people[p];
            switch (a.response) {
            case "accepted":
            case "organizer":
                yes++;
                break;
            case "tentativelyAccepted":
                maybe++;
                break;
            case "declined":
                no++;
                break;
            default:
                waiting++;
                break;
            }
        }
        if (people.length == 0) {
            this.people_summary.label = this.is_organizer
                ? (this.calendar_key.has_prefix ("google|")
                    ? _("Google emails the invitation to everyone you add here.")
                    : _("Outlook emails the invitation to everyone you add here."))
                : "";
            this.people_summary.visible = this.people_summary.label.length > 0;
            return;
        }
        string[] parts = {};
        if (yes > 0)
            parts += ngettext ("%d accepted", "%d accepted", yes).printf (yes);
        if (maybe > 0)
            parts += ngettext ("%d maybe", "%d maybe", maybe).printf (maybe);
        if (no > 0)
            parts += ngettext ("%d declined", "%d declined", no).printf (no);
        if (waiting > 0)
            parts += ngettext ("%d no reply", "%d no reply", waiting).printf (waiting);
        this.people_summary.label = string.joinv (" · ", parts);
        this.people_summary.visible = true;
    }

    /* Outlook's answer per address, as chip states. */
    private static HashTable<string, string> attendee_states (string text) {
        var states = new HashTable<string, string> (str_hash, str_equal);
        var people = parse_attendees (text);
        for (uint i = 0; i < people.length; i++) {
            string state;
            switch (people[i].response) {
            case "accepted":
            case "organizer":
                state = "accepted";
                break;
            case "declined":
                state = "declined";
                break;
            case "tentativelyAccepted":
                state = "tentative";
                break;
            default:
                state = "pending";
                break;
            }
            states.set (people[i].email.down (), state);
        }
        return states;
    }

    /* Read-only chip for an invitation's guest list. */
    private static Gtk.Widget attendee_pill (Attendee person, string? state) {
        var pill = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4) {
            valign = Gtk.Align.CENTER,
            tooltip_text = person.email,
        };
        pill.add_css_class ("recipient-chip");
        if (state != null) {
            pill.add_css_class ("state-" + state);
            pill.append (new Gtk.Image.from_icon_name ("letter-attendee-%s-symbolic".printf (state)) { pixel_size = 12 });
            pill.tooltip_text = "%s — %s".printf (person.email, RecipientEditor.chip_state_label (state));
        }
        pill.append (new Gtk.Label (person.name.length > 0 ? person.name : person.email) {
            ellipsize = Pango.EllipsizeMode.END,
            max_width_chars = 28,
        });
        return pill;
    }

    /* Someone already invited gets Outlook's cancellation: ask first.
     * A chip added in this session just goes. */
    private void confirm_uninvite (Recipient person) {
        var invited = false;
        var people = parse_attendees (this.original_attendees);
        for (uint i = 0; i < people.length; i++)
            invited = invited || people[i].email.down () == person.email.strip ().down ();
        if (!invited || this.is_new) {
            this.invite_row.remove_recipient (person);
            return;
        }
        var dialog = new Adw.AlertDialog (_("Remove this person from the event?"),
            _("If the event was already created, they will get a notice that it was cancelled."));
        dialog.add_response ("cancel", _("Cancel"));
        dialog.add_response ("remove", _("Remove"));
        dialog.set_response_appearance ("remove", Adw.ResponseAppearance.DESTRUCTIVE);
        dialog.default_response = "cancel";
        dialog.close_response = "cancel";
        dialog.response.connect ((id) => {
            if (id == "remove")
                this.invite_row.remove_recipient (person);
        });
        dialog.present (this);
    }

    private class Attendee : Object {
        public string name = "";
        public string email = "";
        public string kind = "required";
        public string response = "";
        public int64 proposed_start;
        public int64 proposed_end;
    }

    /* Plain copies: json-glib nodes do not outlive their parser. */
    private static GenericArray<Attendee> parse_attendees (string text) {
        var list = new GenericArray<Attendee> ();
        if (text.length == 0)
            return list;
        try {
            var parser = new Json.Parser ();
            parser.load_from_data (text);
            var root = parser.get_root ();
            if (root == null || root.get_node_type () != Json.NodeType.ARRAY)
                return list;
            foreach (var node in root.get_array ().get_elements ()) {
                if (node.get_node_type () != Json.NodeType.OBJECT)
                    continue;
                var o = node.get_object ();
                list.add (new Attendee () {
                    name = o.has_member ("name") ? o.get_string_member ("name") : "",
                    email = o.has_member ("email") ? o.get_string_member ("email") : "",
                    kind = o.has_member ("type") ? o.get_string_member ("type") : "required",
                    response = o.has_member ("response") ? o.get_string_member ("response") : "",
                    proposed_start = o.has_member ("proposed_start") ? o.get_int_member ("proposed_start") : 0,
                    proposed_end = o.has_member ("proposed_end") ? o.get_int_member ("proposed_end") : 0,
                });
            }
        } catch (Error e) {
        }
        return list;
    }

    private static GenericArray<Recipient> recipients_of (string text) {
        var list = new GenericArray<Recipient> ();
        var people = parse_attendees (text);
        for (uint i = 0; i < people.length; i++)
            list.add (new Recipient () { name = people[i].name, email = people[i].email });
        return list;
    }

    /* The invitees as typed, keeping each one's type and last answer; the
     * stored text stays untouched when nobody was added or removed. */
    private string collect_attendees () {
        if (this.invite_row == null)
            return this.attendees;
        this.invite_row.commit_pending ();
        var before = parse_attendees (this.original_attendees);
        var known = new HashTable<string, Attendee> (str_hash, str_equal);
        for (uint i = 0; i < before.length; i++)
            known.set (before[i].email.down (), before[i]);
        var chosen = this.invite_row.recipients ();
        var same = chosen.length == before.length;
        var list = new Json.Array ();
        for (uint i = 0; i < chosen.length; i++) {
            var email = chosen[i].email.strip ();
            if (email.length == 0)
                continue;
            var prior = known.get (email.down ());
            same = same && prior != null;
            var entry = new Json.Object ();
            entry.set_string_member ("name", chosen[i].name);
            entry.set_string_member ("email", email);
            entry.set_string_member ("type", prior != null ? prior.kind : "required");
            entry.set_string_member ("response", prior != null ? prior.response : "none");
            list.add_object_element (entry);
        }
        if (same)
            return this.original_attendees;
        if (list.get_length () == 0)
            return "";
        var node = new Json.Node (Json.NodeType.ARRAY);
        node.set_array (list);
        return Json.to_string (node, false);
    }

    /* Everything the user can change, as one string: an opened event
     * with nothing changed just closes (OK). */
    private string state_signature () {
        var people = new StringBuilder ();
        if (this.invite_row != null) {
            var list = this.invite_row.recipients ();
            for (uint i = 0; i < list.length; i++)
                people.append (list[i].email.strip ().down ()).append (",");
            people.append (this.invite_row.text.strip ());
        }
        return string.join ("\x1f",
            this.title_entry.text.strip (),
            this.calendar_key,
            this.start.to_unix ().to_string (),
            this.end.to_unix ().to_string (),
            this.all_day ? "1" : "0",
            this.place_entry.text.strip (),
            this.notes_changed ? "notes" : "",
            "%u|%s".printf (this.files.length, string.joinv (",", this.removed_file_ids)),
            this.kind,
            this.reminder.to_string (),
            this.show_as,
            this.recurrence != null ? this.recurrence.choice_id () + "/" + this.recurrence.until : "",
            people.str);
    }

    private bool is_dirty () {
        return this.is_new || (this.clean_state != null && state_signature () != this.clean_state);
    }

    /* A meeting goes out to people: the button says so. Nothing changed:
     * just OK. */
    private void sync_save_label () {
        if (this.save_button == null || this.invited || this.notes_editor == null || this.place_entry == null)
            return;
        if (!is_dirty ()) {
            this.save_button.label = _("OK");
            return;
        }
        var inviting = this.invite_row != null && remote_key (this.calendar_key)
            && this.invite_row.recipients ().length > 0;
        this.save_button.label = inviting ? _("Send") : _("Save");
    }

    private void sync_conflicts () {
        var clashes = new GenericArray<CalendarView.EventItem> ();
        if (!this.all_day) {
            var day = day_of (this.start);
            while (day.compare (this.end) < 0) {
                var events = this.owner.events_on (day);
                for (uint i = 0; i < events.length; i++) {
                    var other = events[i];
                    if (other.all_day || is_self (other) || !this.owner.is_own_calendar (other.calendar_key))
                        continue;
                    if (other.start.to_unix () < this.end.to_unix () && other.end.to_unix () > this.start.to_unix ()) {
                        var seen = false;
                        for (uint j = 0; j < clashes.length; j++)
                            seen = seen || clashes[j] == other;
                        if (!seen)
                            clashes.add (other);
                    }
                }
                day = day.add_days (1);
            }
        }
        this.conflict_box.visible = clashes.length > 0 && !this.read_only;
        if (clashes.length == 1) {
            var other = clashes[0];
            this.conflict_label.label = _("Overlaps “%s” (%s – %s)").printf (
                other.title, other.start.format ("%H:%M"), other.end.format ("%H:%M"));
        } else if (clashes.length > 1) {
            this.conflict_label.label = ngettext (
                "Overlaps %d event", "Overlaps %d events", clashes.length).printf (clashes.length);
        }
    }

    private void sync_validity () {
        var ok = this.title_entry.text.strip ().length > 0 && this.end.compare (this.start) > 0;
        this.save_button.sensitive = this.invited || (ok && !this.read_only);
        sync_save_label ();
    }

    private void apply_read_only () {
        /* A series stays in its calendar: moving one means a new series. */
        if (this.series_id.length > 0) {
            this.calendar_button.sensitive = false;
            this.calendar_button.tooltip_text = _("A repeating event stays in its calendar");
        }
        /* Moving a meeting would invite everyone again to a new event. */
        if (!this.is_new && remote_key (this.original_key) && this.original_attendees.length > 0) {
            this.calendar_button.sensitive = false;
            this.calendar_button.tooltip_text = _("A meeting stays in its calendar");
        }
        if (!this.read_only)
            return;
        this.title_entry.editable = false;
        this.calendar_button.sensitive = false;
        this.kind_button.sensitive = false;
        this.reminder_drop.sensitive = false;
        this.show_as_drop.sensitive = false;
        this.repeat_button.sensitive = false;
        this.until_button.sensitive = false;
        if (this.invite_row != null)
            this.invite_row.sensitive = false;
        if (this.answer_box != null && !this.invited)
            this.answer_box.sensitive = false;
        this.start_date_button.sensitive = false;
        this.end_date_button.sensitive = false;
        this.start_field.sensitive = false;
        this.end_field.sensitive = false;
        this.all_day_switch.sensitive = false;
        this.strip.sensitive = false;
        this.place_entry.editable = false;
        this.notes_toolbar.visible = false;
        this.notes_editor.height_request = 100;
        this.place_entry.placeholder_text = "";
    }

    private void save () {
        var text = this.title_entry.text.strip ();
        if (text.length == 0 || this.end.compare (this.start) <= 0)
            return;
        this.save_button.sensitive = false;
        finish_save.begin (text);
    }

    private async void finish_save (string text) {
        if (this.notes_settled)
            yield collect_notes ();
        this.save_button.sensitive = true;
        this.event_title = text;
        this.attendees = remote_key (this.calendar_key) ? collect_attendees () : "";
        this.place = this.place_entry.text.strip ();
        if (this.all_day) {
            /* Stored convention: first day 00:00 to last day 23:59. */
            this.starts = day_of (this.start);
            this.ends = day_of (this.end.add_seconds (-1)).add_minutes (23 * 60 + 59);
        } else {
            this.starts = this.start;
            this.ends = this.end;
        }
        this.scope = "";
        if (this.series_id.length > 0) {
            /* A new rule is about the series; else ask. */
            if (!Recurrence.equal (this.recurrence, this.original_recurrence)) {
                this.scope = "series";
            } else {
                ask_scope (false, (scope) => {
                    this.scope = scope;
                    commit_save ();
                });
                return;
            }
        }
        commit_save ();
    }

    private delegate void ScopePicked (string scope);

    /* Microsoft or Google: a calendar on a server, with guests. */
    private static bool remote_key (string key) {
        return key.has_prefix ("graph|") || key.has_prefix ("google|");
    }

    /* Occurrence of a series: this one, or all of them? */
    /* Deleting a meeting you organise: Outlook writes to everyone invited. */
    private string cancel_notice () {
        if (!this.is_organizer || !remote_key (this.original_key) || parse_attendees (this.original_attendees).length == 0)
            return "";
        return "\n\n" + _("Everyone invited will get an email saying the event was cancelled.");
    }

    private void ask_scope (bool deleting, owned ScopePicked picked) {
        var alert = new Adw.AlertDialog (
            deleting ? _("Delete a repeating event") : _("Change a repeating event"),
            deleting ? _("Delete only this occurrence, or this one and all the following?") + cancel_notice ()
                     : _("Apply the changes to this occurrence only, or to this one and all the following? Earlier events stay as they are.")
        );
        alert.add_response ("cancel", _("Cancel"));
        alert.add_response ("series", deleting ? _("Delete all future events") : _("All future events"));
        alert.add_response ("single", deleting ? _("Delete this one") : _("This event"));
        alert.set_response_appearance ("cancel", Adw.ResponseAppearance.DESTRUCTIVE);
        alert.set_response_appearance ("single", Adw.ResponseAppearance.SUGGESTED);
        alert.default_response = "single";
        alert.close_response = "cancel";
        alert.response.connect ((response) => {
            if (response == "single" || response == "series")
                picked (response);
        });
        alert.present (this);
    }

    private void commit_save () {
        this.save_button.sensitive = false;
        this.owner.save_editor.begin (this, (obj, res) => {
            try {
                this.owner.save_editor.end (res);
                this.close ();
            } catch (Error e) {
                this.save_button.sensitive = true;
                this.owner.report_remote_error (e, true);
            }
        });
    }

    /* ---------- helpers used by the strip ---------- */

    internal DateTime current_start () {
        return this.start;
    }

    internal DateTime current_end () {
        return this.end;
    }

    internal string current_color () {
        return this.owner.color_for (this.calendar_key);
    }

    internal GenericArray<CalendarView.EventItem> busy_on (DateTime day) {
        var list = new GenericArray<CalendarView.EventItem> ();
        var events = this.owner.events_on (day);
        for (uint i = 0; i < events.length; i++) {
            if (!events[i].all_day && !is_self (events[i]) && this.owner.is_own_calendar (events[i].calendar_key))
                list.add (events[i]);
        }
        return list;
    }

    internal string color_of (CalendarView.EventItem event) {
        return this.owner.color_for (event.calendar_key);
    }

    private bool is_self (CalendarView.EventItem other) {
        return this.event_id.length > 0 && other.id == this.event_id && other.calendar_key == this.original_key;
    }

    /* New events land on the first free hour: the next one today, 9:00 on
     * other days, skipping past anything already booked. */
    private DateTime suggested_start () {
        var day = day_of (this.owner.shown_day);
        var now = new DateTime.now_local ();
        DateTime from;
        if (same_day (day, now)) {
            from = new DateTime.local (now.get_year (), now.get_month (), now.get_day_of_month (), now.get_hour (), 0, 0).add_hours (1);
            if (!same_day (from, day))
                from = now;
        } else {
            from = day.add_hours (9);
        }
        var events = this.owner.events_on (day);
        int64[] busy_start = {};
        int64[] busy_end = {};
        for (uint i = 0; i < events.length; i++) {
            if (events[i].all_day || !this.owner.is_own_calendar (events[i].calendar_key))
                continue;
            busy_start += events[i].start.to_unix ();
            busy_end += events[i].end.to_unix ();
        }
        return CalendarTime.first_free (from, 60, busy_start, busy_end, day.add_days (1));
    }

    private static DateTime day_of (DateTime t) {
        return new DateTime.local (t.get_year (), t.get_month (), t.get_day_of_month (), 0, 0, 0);
    }

    private static bool same_day (DateTime a, DateTime b) {
        return a.get_year () == b.get_year () && a.get_day_of_year () == b.get_day_of_year ();
    }

    private static string date_text (DateTime t) {
        var now = new DateTime.now_local ();
        var text = t.get_year () == now.get_year () ? t.format ("%a %e %b") : t.format ("%a %e %b %Y");
        return text.replace ("  ", " ");
    }

    private static void select_day (Gtk.Calendar calendar, DateTime t) {
        calendar.select_day (t);
    }
}

/* Time entry: type anything sensible, or pick from a 15-minute list that
 * shows the resulting duration when a reference start is set. */
private class Mail.EventTimeField : Gtk.Box {
    public signal void picked (int hour, int minute);
    public DateTime? reference;

    private Gtk.Entry entry;
    private Gtk.Popover popover;
    private Gtk.ListBox list;
    private int hour;
    private int minute;

    public EventTimeField () {
        Object (orientation: Gtk.Orientation.HORIZONTAL, spacing: 0);
        add_css_class ("linked");
        this.entry = new Gtk.Entry () {
            width_chars = 5,
            max_width_chars = 6,
            xalign = 0.5f,
            input_purpose = Gtk.InputPurpose.DIGITS,
        };
        this.entry.add_css_class ("numeric");
        this.entry.activate.connect (commit);
        var focus = new Gtk.EventControllerFocus ();
        focus.leave.connect (commit);
        this.entry.add_controller (focus);

        this.list = new Gtk.ListBox () { selection_mode = Gtk.SelectionMode.SINGLE };
        this.list.add_css_class ("navigation-sidebar");
        for (int slot = 0; slot < 24 * 60; slot += CalendarTime.STEP_MINUTES) {
            var label = new Gtk.Label ("") { xalign = 0, use_markup = true };
            var row = new Gtk.ListBoxRow () { child = label };
            row.set_data ("minutes", slot);
            this.list.append (row);
        }
        this.list.row_activated.connect ((row) => {
            var minutes = row.get_data<int> ("minutes");
            this.popover.popdown ();
            set_hm (minutes / 60, minutes % 60);
            picked (minutes / 60, minutes % 60);
        });
        var scroller = new Gtk.ScrolledWindow () {
            child = this.list,
            min_content_height = 260,
            min_content_width = 170,
            hscrollbar_policy = Gtk.PolicyType.NEVER,
        };
        this.popover = new Gtk.Popover () { child = scroller };
        this.popover.show.connect (refresh_list);
        var more = new Gtk.MenuButton () {
            icon_name = Utils.icon ("pan-down-symbolic"),
            popover = this.popover,
            tooltip_text = _("Choose a time"),
        };
        append (this.entry);
        append (more);
    }

    public void set_time (DateTime t) {
        set_hm (t.get_hour (), t.get_minute ());
    }

    private void set_hm (int h, int m) {
        this.hour = h;
        this.minute = m;
        this.entry.text = "%02d:%02d".printf (h, m);
        this.entry.remove_css_class ("error");
    }

    private void commit () {
        int h, m;
        if (CalendarTime.parse_time (this.entry.text, out h, out m)) {
            var changed = h != this.hour || m != this.minute;
            set_hm (h, m);
            if (changed)
                picked (h, m);
            return;
        }
        /* Unreadable: show it briefly, then restore the last good time. */
        this.entry.add_css_class ("error");
        Timeout.add (900, () => {
            set_hm (this.hour, this.minute);
            return Source.REMOVE;
        });
    }

    private void refresh_list () {
        Gtk.ListBoxRow? current = null;
        for (var row = this.list.get_first_child (); row != null; row = row.get_next_sibling ()) {
            var list_row = row as Gtk.ListBoxRow;
            if (list_row == null)
                continue;
            var minutes = list_row.get_data<int> ("minutes");
            var text = "%02d:%02d".printf (minutes / 60, minutes % 60);
            if (this.reference != null) {
                var length = minutes - (this.reference.get_hour () * 60 + this.reference.get_minute ());
                if (length > 0)
                    text += "  <span alpha=\"55%\">%s</span>".printf (
                        Markup.escape_text (CalendarTime.format_duration (length)));
            }
            ((Gtk.Label) list_row.child).label = text;
            if (minutes <= this.hour * 60 + this.minute)
                current = list_row;
        }
        if (current != null) {
            this.list.select_row (current);
            var target = current;
            Idle.add (() => {
                target.grab_focus ();
                return Source.REMOVE;
            });
        }
    }
}

/* The day at a glance: hour ticks, other bookings in their calendar colour,
 * and this event as a solid block that can be dragged in 15-minute steps.
 * Pressing on an empty spot moves the event there. */
private class Mail.EventDayStrip : Gtk.DrawingArea {
    private unowned EventEditor editor;
    private DateTime? drag_origin;
    private int from_hour = 7;
    private int to_hour = 21;

    public EventDayStrip (EventEditor editor) {
        this.editor = editor;
        content_height = 64;
        hexpand = true;
        add_css_class ("event-day-strip");
        set_draw_func (draw);
        var drag = new Gtk.GestureDrag ();
        drag.drag_begin.connect ((x, y) => {
            var start = this.editor.current_start ();
            var end = this.editor.current_end ();
            var press = time_at (x);
            if (press.compare (start) >= 0 && press.compare (end) < 0) {
                this.drag_origin = start;
            } else {
                /* Jump: centre-ish on the pressed slot, then keep dragging. */
                var length = (end.to_unix () - start.to_unix ()) / 60;
                var target = snap (press.add_minutes (-(int) (length / 2)));
                this.editor.move_to (clamp_start (target, (int) length));
                this.drag_origin = this.editor.current_start ();
            }
            set_cursor_from_name ("grabbing");
        });
        drag.drag_update.connect ((dx, dy) => {
            if (this.drag_origin == null)
                return;
            var start = this.editor.current_start ();
            var length = (int) ((this.editor.current_end ().to_unix () - start.to_unix ()) / 60);
            var minutes = (int) (dx / px_per_minute ());
            var target = snap (this.drag_origin.add_minutes (minutes));
            target = clamp_start (target, length);
            if (target.compare (start) != 0)
                this.editor.move_to (target);
        });
        drag.drag_end.connect (() => {
            this.drag_origin = null;
            set_cursor_from_name ("grab");
        });
        add_controller (drag);
        set_cursor_from_name ("grab");
    }

    private void fit_window () {
        var start = this.editor.current_start ();
        var end = this.editor.current_end ();
        this.from_hour = int.min (7, int.max (start.get_hour () - 1, 0));
        var end_hour = same_day (start, end) ? end.get_hour () + (end.get_minute () > 0 ? 1 : 0) : 24;
        this.to_hour = int.max (21, int.min (end_hour + 1, 24));
    }

    private double px_per_minute () {
        var span = (this.to_hour - this.from_hour) * 60;
        return span > 0 ? (double) get_width () / span : 1;
    }

    private DateTime day () {
        var s = this.editor.current_start ();
        return new DateTime.local (s.get_year (), s.get_month (), s.get_day_of_month (), 0, 0, 0);
    }

    private DateTime time_at (double x) {
        var minutes = this.from_hour * 60 + (int) (x / px_per_minute ());
        return day ().add_minutes (minutes);
    }

    private static DateTime snap (DateTime t) {
        var m = t.get_hour () * 60 + t.get_minute ();
        var snapped = ((m + CalendarTime.STEP_MINUTES / 2) / CalendarTime.STEP_MINUTES) * CalendarTime.STEP_MINUTES;
        return new DateTime.local (t.get_year (), t.get_month (), t.get_day_of_month (), 0, 0, 0).add_minutes (snapped);
    }

    private DateTime clamp_start (DateTime t, int length) {
        var first = day ();
        var latest = first.add_minutes (24 * 60 - length);
        if (t.compare (first) < 0)
            return first;
        if (t.compare (latest) > 0)
            return latest;
        return t;
    }

    private double x_of (DateTime t) {
        var minutes = (t.to_unix () - day ().to_unix ()) / 60.0 - this.from_hour * 60;
        return minutes * px_per_minute ();
    }

    private void draw (Gtk.DrawingArea area, Cairo.Context cr, int width, int height) {
        fit_window ();
        var fg = get_color ();
        var bar_top = 18.0;
        var bar_h = height - bar_top - 4;

        /* Track and hour ticks. */
        cr.set_source_rgba (fg.red, fg.green, fg.blue, 0.06);
        rounded (cr, 0, bar_top, width, bar_h, 8);
        cr.fill ();
        var layout = Pango.cairo_create_layout (cr);
        var font = get_pango_context ().get_font_description ().copy ();
        font.set_size ((int) (font.get_size () * 0.78));
        layout.set_font_description (font);
        for (int h = this.from_hour; h <= this.to_hour; h++) {
            var x = (h - this.from_hour) * 60 * px_per_minute ();
            cr.set_source_rgba (fg.red, fg.green, fg.blue, 0.14);
            cr.rectangle ((int) (x + 0.5), bar_top, 1, bar_h);
            cr.fill ();
            var every = width / (this.to_hour - this.from_hour) < 28 ? 3 : 1;
            if ((h - this.from_hour) % every != 0 || h == this.to_hour)
                continue;
            layout.set_text ("%02d".printf (h), -1);
            int lw, lh;
            layout.get_pixel_size (out lw, out lh);
            cr.set_source_rgba (fg.red, fg.green, fg.blue, 0.55);
            cr.move_to (x + 2, 0);
            Pango.cairo_show_layout (cr, layout);
        }

        /* Other bookings. */
        var busy = this.editor.busy_on (day ());
        for (uint i = 0; i < busy.length; i++) {
            var other = busy[i];
            var x0 = double.max (x_of (other.start), 0);
            var x1 = double.min (x_of (other.end), width);
            if (x1 <= x0)
                continue;
            var rgba = Gdk.RGBA ();
            if (!rgba.parse (this.editor.color_of (other)))
                rgba.parse ("#888888");
            cr.set_source_rgba (rgba.red, rgba.green, rgba.blue, 0.28);
            rounded (cr, x0 + 1, bar_top + 4, x1 - x0 - 2, bar_h - 8, 5);
            cr.fill ();
        }

        /* This event. */
        var start = this.editor.current_start ();
        var end = this.editor.current_end ();
        var ex0 = double.max (x_of (start), 0);
        var ex1 = double.min (x_of (end), width);
        var accent = Gdk.RGBA ();
        if (!accent.parse (this.editor.current_color ()))
            accent.parse ("#3584e4");
        cr.set_source_rgba (accent.red, accent.green, accent.blue, 0.92);
        rounded (cr, ex0, bar_top + 1, double.max (ex1 - ex0, 6), bar_h - 2, 6);
        cr.fill ();
        layout.set_text ("%s – %s".printf (start.format ("%H:%M"), end.format ("%H:%M")), -1);
        int tw, th;
        layout.get_pixel_size (out tw, out th);
        if (tw + 12 < ex1 - ex0) {
            cr.set_source_rgba (1, 1, 1, 0.95);
            cr.move_to (ex0 + 6, bar_top + (bar_h - th) / 2);
            Pango.cairo_show_layout (cr, layout);
        }
    }

    private static void rounded (Cairo.Context cr, double x, double y, double w, double h, double r) {
        r = double.min (r, double.min (w, h) / 2);
        cr.new_sub_path ();
        cr.arc (x + w - r, y + r, r, -Math.PI / 2, 0);
        cr.arc (x + w - r, y + h - r, r, 0, Math.PI / 2);
        cr.arc (x + r, y + h - r, r, Math.PI / 2, Math.PI);
        cr.arc (x + r, y + r, r, Math.PI, 3 * Math.PI / 2);
        cr.close_path ();
    }

    private static bool same_day (DateTime a, DateTime b) {
        return a.get_year () == b.get_year () && a.get_day_of_year () == b.get_day_of_year ();
    }
}
