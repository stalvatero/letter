/**
 * Full contact sheet. Save is reported to the caller, which talks to Graph
 * or the local book.
 */
public class Mail.ContactDestination : Object {
    public string key { get; set; default = ""; }
    public string title { get; set; default = ""; }
}

public class Mail.ContactCard : Adw.Dialog {
    public signal void submitted (LetterGraph.BookContact contact);
    /* The trash button in the header: the address book asks and deletes. */
    public signal void delete_requested ();
    /* What the card held when opened: "OK" until something differs. */
    private string clean_state = "";
    private bool creating;

    private LetterGraph.BookContact source;
    private string photo = "";
    private Adw.Avatar avatar;
    private Adw.EntryRow given_row;
    private Adw.EntryRow surname_row;
    private Adw.EntryRow company_row;
    private Adw.EntryRow title_row;
    private Adw.EntryRow email_row;
    private Adw.EntryRow phone_row;
    private Adw.EntryRow department_row;
    private Adw.EntryRow address_row;
    private Gtk.TextView notes_view;
    private Gtk.Label hero_name;
    private Gtk.Label hero_role;
    private Gtk.Button? tag_add;
    private Gtk.Popover? tag_popup;
    private Gtk.Button save_button;
    private Adw.PreferencesGroup reach;
    private Adw.PreferencesGroup other;
    private Adw.WrapBox tag_flow;
    private GenericArray<DetailRow> extra_rows = new GenericArray<DetailRow> ();
    private GenericArray<string> tags = new GenericArray<string> ();
    private GenericArray<string> known_tags = new GenericArray<string> ();
    private GenericArray<ContactDestination> destinations;
    private bool read_only;
    public string destination_key { get; private set; default = ""; }

    private class DetailRow : Object {
        public string label = "";
        public string section = "reach";
        public Adw.PreferencesGroup group;
        public Adw.EntryRow row;
    }

    public ContactCard (
        LetterGraph.BookContact? existing,
        GenericArray<ContactDestination> destinations,
        string selected_key,
        GenericArray<string>? known_tags = null,
        bool read_only = false
    ) {
        this.read_only = read_only;
        this.source = existing ?? new LetterGraph.BookContact ();
        this.source.split_name_if_needed ();
        this.photo = this.source.photo;
        this.destinations = destinations;
        this.destination_key = selected_key;
        if (known_tags != null) {
            for (uint i = 0; i < known_tags.length; i++)
                remember_known_tag (known_tags[i]);
        }
        for (uint i = 0; i < this.source.categories.length; i++)
            add_tag (this.source.categories[i], false);
        var creating = this.source.id.length == 0 && this.source.name.length == 0
            && this.source.given_name.length == 0;
        this.creating = creating;
        var heading = creating ? _("New contact") : _("Contact card");
        title = heading;
        content_width = 820;

        this.avatar = new Adw.Avatar (88, "", true);
        Gtk.Widget avatar_widget = this.avatar;
        if (!this.read_only) {
            var avatar_button = new Gtk.Button () {
                child = this.avatar,
                tooltip_text = _("Choose picture"),
            };
            avatar_button.add_css_class ("flat");
            avatar_button.add_css_class ("contact-avatar-button");
            avatar_button.clicked.connect (choose_picture);
            /* A small badge on the edge says the picture can change. */
            var badge = new Gtk.Image.from_icon_name (Utils.icon ("image-x-generic-symbolic")) {
                pixel_size = 14,
                halign = Gtk.Align.END,
                valign = Gtk.Align.END,
                can_target = false,
            };
            badge.add_css_class ("contact-avatar-badge");
            var overlay = new Gtk.Overlay () {
                child = avatar_button,
            };
            overlay.add_overlay (badge);
            avatar_widget = overlay;
        }
        avatar_widget.valign = Gtk.Align.START;

        this.given_row = new Adw.EntryRow () { title = _("Name") };
        this.surname_row = new Adw.EntryRow () { title = _("Surname") };
        this.company_row = new Adw.EntryRow () { title = _("Company") };
        this.title_row = new Adw.EntryRow () { title = _("Job title") };
        this.email_row = new Adw.EntryRow () { title = _("Email") };
        this.phone_row = new Adw.EntryRow () { title = _("Mobile") };
        this.department_row = new Adw.EntryRow () { title = _("Department") };
        this.address_row = new Adw.EntryRow () { title = _("Address") };
        this.given_row.text = this.source.given_name;
        this.surname_row.text = this.source.surname;
        this.company_row.text = this.source.company;
        this.title_row.text = this.source.job_title;
        this.email_row.text = this.source.email;
        this.phone_row.text = this.source.phone;
        this.department_row.text = this.source.department;
        this.address_row.text = this.source.address;
        foreach (var row in entry_rows ()) {
            if (this.read_only)
                lock_row (row);
        }

        /* Notes run over lines: a text area, not a one-line entry. */
        this.notes_view = new Gtk.TextView () {
            wrap_mode = Gtk.WrapMode.WORD_CHAR,
            accepts_tab = false,
            top_margin = 12,
            bottom_margin = 12,
            left_margin = 12,
            right_margin = 12,
            editable = !this.read_only,
            cursor_visible = !this.read_only,
            height_request = 84,
        };
        this.notes_view.buffer.text = this.source.notes;
        this.notes_view.add_css_class ("contact-notes");
        var notes_card = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
            overflow = Gtk.Overflow.HIDDEN,
        };
        notes_card.add_css_class ("card");
        notes_card.append (this.notes_view);

        /* Top: who it is, as the event editor opens on its title. */
        this.hero_name = new Gtk.Label ("") {
            xalign = 0,
            ellipsize = Pango.EllipsizeMode.END,
        };
        this.hero_name.add_css_class ("contact-hero-name");
        this.hero_role = new Gtk.Label ("") {
            xalign = 0,
            ellipsize = Pango.EllipsizeMode.END,
        };
        this.hero_role.add_css_class ("dim-label");
        var info = new Gtk.Box (Gtk.Orientation.VERTICAL, 4) {
            hexpand = true,
            valign = Gtk.Align.CENTER,
        };
        info.append (this.hero_name);
        info.append (this.hero_role);
        if (this.read_only)
            info.append (directory_notice ());
        else if (this.destinations.length > 0)
            info.append (book_chip ());

        this.tag_flow = new Adw.WrapBox () {
            child_spacing = 6,
            line_spacing = 6,
            margin_top = 6,
            hexpand = true,
        };
        if (!this.read_only) {
            var add_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4);
            add_box.append (new Gtk.Image.from_icon_name (Utils.icon ("list-add-symbolic")) {
                pixel_size = 12,
            });
            add_box.append (new Gtk.Label (_("Category")));
            this.tag_add = new Gtk.Button () {
                child = add_box,
                tooltip_text = _("Add category"),
                valign = Gtk.Align.CENTER,
            };
            this.tag_add.add_css_class ("contact-tag-add");
            this.tag_add.clicked.connect (() => {
                /* Built on each open: the suggestions follow the categories. */
                if (this.tag_popup != null)
                    this.tag_popup.unparent ();
                this.tag_popup = tag_popover ();
                this.tag_popup.set_parent (this.tag_add);
                this.tag_popup.popup ();
            });
        }
        info.append (this.tag_flow);
        rebuild_tags ();

        var hero = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 20) {
            margin_top = 20,
            margin_bottom = 4,
            margin_start = 16,
            margin_end = 16,
        };
        hero.add_css_class ("contact-hero");
        hero.append (avatar_widget);
        hero.append (info);

        this.given_row.notify["text"].connect (refresh_avatar);
        this.surname_row.notify["text"].connect (refresh_avatar);
        this.company_row.notify["text"].connect (refresh_hero);
        this.title_row.notify["text"].connect (refresh_hero);
        refresh_avatar ();

        var identity = section (_("Personal details"));
        identity.add (this.given_row);
        identity.add (this.surname_row);
        identity.add (this.company_row);
        identity.add (this.title_row);

        this.reach = section (_("Contact details"));
        this.reach.add (this.email_row);
        this.reach.add (this.phone_row);
        this.other = section (_("Other information"));
        this.other.add (this.department_row);
        this.other.add (this.address_row);
        if (this.source.details != null) {
            for (uint i = 0; i < this.source.details.length; i++) {
                var detail = this.source.details[i];
                var where = detail.section == "reach" || detail.section == "other"
                    ? detail.section
                    : (detail.label == "email" || detail.label == "phone" ? "reach" : "other");
                add_detail_row (where == "reach" ? this.reach : this.other, where, detail.label, detail.value);
            }
        }
        if (!this.read_only) {
            attach_plus (this.reach);
            attach_plus (this.other);
        }
        var notes = section (_("Notes"));
        notes.add (notes_card);
        notes.margin_top = 10;
        notes.margin_end = 8;

        identity.margin_end = 8;
        this.reach.margin_start = 8;
        this.other.margin_start = 8;

        var left = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
            hexpand = true,
            valign = Gtk.Align.START,
        };
        left.append (identity);
        left.append (notes);
        var right = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
            hexpand = true,
            valign = Gtk.Align.START,
        };
        right.append (this.reach);
        right.append (this.other);
        var columns = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) {
            hexpand = true,
            homogeneous = true,
            margin_top = 12,
        };
        columns.append (left);
        columns.append (right);

        var page = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
            margin_bottom = 12,
        };
        page.append (hero);
        page.append (columns);

        var cancel = new Gtk.Button.with_label (this.read_only ? _("Close") : _("Cancel")) {
            valign = Gtk.Align.CENTER,
        };
        cancel.clicked.connect (() => close ());
        this.save_button = new Gtk.Button.with_label (_("Save")) {
            valign = Gtk.Align.CENTER,
        };
        this.save_button.add_css_class ("suggested-action");
        this.save_button.clicked.connect (() => {
            if (!this.creating && state_signature () == this.clean_state)
                close ();
            else
                on_save ();
        });

        var header = new Adw.HeaderBar () {
            show_start_title_buttons = false,
            show_end_title_buttons = false,
            title_widget = new Adw.WindowTitle (heading, ""),
        };
        header.pack_start (cancel);
        if (!this.read_only)
            header.pack_end (this.save_button);
        /* As in the event editor: delete from the card itself. */
        if (!this.read_only && !creating) {
            var remove = new Gtk.Button.from_icon_name (Utils.icon ("user-trash-symbolic")) {
                valign = Gtk.Align.CENTER,
                tooltip_text = _("Delete contact"),
            };
            remove.add_css_class ("flat");
            remove.add_css_class ("event-delete");
            remove.clicked.connect (() => delete_requested ());
            header.pack_end (remove);
        }

        /* As tall as the contact needs: no empty band, a scroll only when
         * the window is shorter than the card. */
        var toolbar = new Adw.ToolbarView () {
            content = new Gtk.ScrolledWindow () {
                child = page,
                hscrollbar_policy = Gtk.PolicyType.NEVER,
                propagate_natural_height = true,
            },
        };
        toolbar.add_top_bar (header);
        child = toolbar;
        add_css_class ("contact-card");

        foreach (var row in entry_rows ())
            row.notify["text"].connect (sync_save_label);
        this.notes_view.buffer.changed.connect (sync_save_label);
        this.clean_state = state_signature ();
        sync_save_label ();
    }

    private Adw.EntryRow[] entry_rows () {
        return {
            this.given_row, this.surname_row, this.company_row, this.title_row, this.email_row,
            this.phone_row, this.department_row, this.address_row,
        };
    }

    private string notes_text () {
        return this.notes_view.buffer.text.strip ();
    }

    private void refresh_hero () {
        if (this.hero_name == null)
            return;
        var name = display_name ();
        if (name.length == 0)
            name = this.email_row.text.strip ();
        this.hero_name.label = name.length > 0 ? name : _("New contact");
        if (name.length > 0)
            this.hero_name.remove_css_class ("dim-label");
        else
            this.hero_name.add_css_class ("dim-label");
        var job = this.title_row.text.strip ();
        var company = this.company_row.text.strip ();
        var role = job.length > 0 && company.length > 0
            ? "%s · %s".printf (job, company)
            : (job.length > 0 ? job : company);
        this.hero_role.label = role;
        this.hero_role.visible = role.length > 0;
    }

    /* Where the contact is kept: a chip as the event editor's calendar. */
    private Gtk.Widget book_chip () {
        int chosen = -1;
        for (int i = 0; i < this.destinations.length; i++) {
            if (this.destinations[i].key == this.destination_key)
                chosen = i;
        }
        if (chosen < 0) {
            chosen = 0;
            this.destination_key = this.destinations[0].key;
        }
        var label = new Gtk.Label (this.destinations[chosen].title) {
            xalign = 0,
            ellipsize = Pango.EllipsizeMode.END,
        };
        var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
        box.append (new Gtk.Image.from_icon_name (Utils.icon ("x-office-address-book-symbolic")));
        box.append (label);
        var button = new Gtk.MenuButton () {
            child = box,
            halign = Gtk.Align.START,
            tooltip_text = _("Address book"),
        };
        button.add_css_class ("flat");
        button.add_css_class ("event-calendar-chip");
        button.add_css_class ("contact-book-chip");
        if (this.destinations.length < 2) {
            button.sensitive = false;
            return button;
        }
        var list = new Gtk.ListBox () {
            selection_mode = Gtk.SelectionMode.NONE,
        };
        list.add_css_class ("navigation-sidebar");
        var checks = new GenericArray<Gtk.Image> ();
        for (int i = 0; i < this.destinations.length; i++) {
            var row_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8) {
                margin_start = 4,
                margin_end = 4,
            };
            row_box.append (new Gtk.Label (this.destinations[i].title) {
                xalign = 0,
                hexpand = true,
                ellipsize = Pango.EllipsizeMode.END,
                max_width_chars = 40,
            });
            var check = new Gtk.Image.from_icon_name (Utils.icon ("object-select-symbolic")) {
                opacity = i == chosen ? 1 : 0,
            };
            checks.add (check);
            row_box.append (check);
            list.append (row_box);
        }
        var popover = new Gtk.Popover () {
            child = new Gtk.ScrolledWindow () {
                child = list,
                hscrollbar_policy = Gtk.PolicyType.NEVER,
                propagate_natural_height = true,
                propagate_natural_width = true,
                max_content_height = 360,
            },
        };
        button.popover = popover;
        list.row_activated.connect ((row) => {
            var index = row.get_index ();
            if (index < 0 || index >= this.destinations.length)
                return;
            this.destination_key = this.destinations[index].key;
            label.label = this.destinations[index].title;
            for (int c = 0; c < checks.length; c++)
                checks[c].opacity = c == index ? 1 : 0;
            popover.popdown ();
            sync_save_label ();
        });
        return button;
    }

    private string state_signature () {
        var parts = new StringBuilder ();
        foreach (var row in entry_rows ())
            parts.append (row.text.strip ()).append_c ('\x1f');
        parts.append (notes_text ()).append_c ('\x1f');
        foreach (var extra in this.extra_rows)
            parts.append (extra.label).append_c ('=').append (extra.row.text.strip ()).append_c ('\x1f');
        foreach (var tag in this.tags)
            parts.append (tag).append_c (',');
        parts.append_c ('\x1f').append (this.photo).append_c ('\x1f').append (this.destination_key);
        return parts.str;
    }

    private void sync_save_label () {
        if (this.save_button == null || this.clean_state.length == 0 && !this.creating)
            return;
        this.save_button.label = (!this.creating && state_signature () == this.clean_state) ? _("OK") : _("Save");
    }

    public void set_busy (bool busy) {
        if (this.save_button != null)
            this.save_button.sensitive = !busy;
    }

    private static void lock_row (Adw.EntryRow row) {
        row.editable = false;
        row.can_focus = false;
    }

    private Gtk.Widget directory_notice () {
        var label = new Gtk.Label (
            _("This contact belongs to your organization and cannot be edited.")
        ) {
            xalign = 0,
            wrap = true,
            wrap_mode = Pango.WrapMode.WORD,
            margin_top = 12,
            margin_bottom = 8,
            margin_start = 16,
            margin_end = 16,
        };
        label.add_css_class ("dim-label");
        return label;
    }

    private void attach_plus (Adw.PreferencesGroup group) {
        var button = plus_button (_("Add field"));
        var popover = field_popover (group);
        popover.set_parent (button);
        button.clicked.connect (() => popover.popup ());
        group.header_suffix = button;
    }

    private static Gtk.Button plus_button (string tooltip) {
        var button = new Gtk.Button.from_icon_name (Utils.icon ("list-add-symbolic")) {
            valign = Gtk.Align.CENTER,
            tooltip_text = tooltip,
        };
        button.add_css_class ("flat");
        button.add_css_class ("circular");
        button.add_css_class ("contact-add-field");
        return button;
    }

    private Gtk.Popover field_popover (Adw.PreferencesGroup group) {
        var entry = new Gtk.Entry () {
            placeholder_text = _("Field label"),
            width_chars = 18,
        };
        var add = new Gtk.Button.with_label (_("Add")) {
            halign = Gtk.Align.END,
        };
        add.add_css_class ("suggested-action");
        var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 8) {
            margin_top = 12,
            margin_bottom = 12,
            margin_start = 12,
            margin_end = 12,
        };
        box.append (entry);
        box.append (add);
        var popover = new Gtk.Popover () {
            child = box,
            position = Gtk.PositionType.BOTTOM,
        };
        add.clicked.connect (() => commit_field (group, entry, popover));
        entry.activate.connect (() => commit_field (group, entry, popover));
        return popover;
    }

    private Gtk.Popover tag_popover () {
        var entry = new Gtk.Entry () {
            placeholder_text = _("Category"),
            width_chars = 18,
        };
        var add = new Gtk.Button.with_label (_("Add")) {
            halign = Gtk.Align.END,
        };
        add.add_css_class ("suggested-action");
        var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 8) {
            margin_top = 12,
            margin_bottom = 12,
            margin_start = 12,
            margin_end = 12,
        };
        var suggestions = new Gtk.FlowBox () {
            selection_mode = Gtk.SelectionMode.NONE,
            column_spacing = 6,
            row_spacing = 6,
            max_children_per_line = 3,
        };
        var any = false;
        for (uint i = 0; i < this.known_tags.length; i++) {
            var known = this.known_tags[i];
            if (has_tag (known))
                continue;
            var pick = new Gtk.Button.with_label (known) {
                hexpand = false,
            };
            pick.add_css_class ("pill");
            pick.add_css_class ("contact-tag-suggestion");
            var tag_name = known;
            pick.clicked.connect (() => {
                var host = entry.get_ancestor (typeof (Gtk.Popover)) as Gtk.Popover;
                if (host != null)
                    host.popdown ();
                add_tag (tag_name, true);
            });
            suggestions.append (pick);
            any = true;
        }
        if (any)
            box.append (suggestions);
        box.append (entry);
        box.append (add);
        var popover = new Gtk.Popover () {
            child = box,
            position = Gtk.PositionType.BOTTOM,
        };
        add.clicked.connect (() => commit_tag (entry, popover));
        entry.activate.connect (() => commit_tag (entry, popover));
        return popover;
    }

    private void commit_field (Adw.PreferencesGroup group, Gtk.Entry entry, Gtk.Popover popover) {
        var label = canonical_label (entry.text);
        if (label.length == 0)
            return;
        var where = group == this.reach ? "reach" : "other";
        add_detail_row (group, where, label, "");
        entry.text = "";
        popover.popdown ();
        if (this.extra_rows.length > 0)
            this.extra_rows[this.extra_rows.length - 1].row.grab_focus ();
    }

    private void commit_tag (Gtk.Entry entry, Gtk.Popover popover) {
        var text = entry.text;
        entry.text = "";
        popover.popdown ();
        add_tag (text, true);
    }

    private void add_detail_row (Adw.PreferencesGroup group, string section, string label, string value) {
        var row = new Adw.EntryRow () {
            title = display_label (label),
            text = value,
        };
        if (this.read_only) {
            lock_row (row);
            this.extra_rows.add (new DetailRow () {
                label = label,
                section = section,
                group = group,
                row = row,
            });
            group.add (row);
            return;
        }
        var remove = new Gtk.Button.from_icon_name ("window-close-symbolic") {
            valign = Gtk.Align.CENTER,
            tooltip_text = _("Remove"),
        };
        remove.add_css_class ("flat");
        var detail = new DetailRow () {
            label = label,
            section = section,
            group = group,
            row = row,
        };
        remove.clicked.connect (() => {
            group.remove (row);
            for (uint i = 0; i < this.extra_rows.length; i++) {
                if (this.extra_rows[i] == detail) {
                    this.extra_rows.remove_index (i);
                    break;
                }
            }
        });
        row.add_suffix (remove);
        this.extra_rows.add (detail);
        group.add (row);
        row.notify["text"].connect (sync_save_label);
        remove.clicked.connect (sync_save_label);
        sync_save_label ();
    }

    private void remember_known_tag (string raw) {
        var tag = raw.strip ();
        if (tag.length == 0)
            return;
        var key = tag.casefold ();
        for (uint i = 0; i < this.known_tags.length; i++) {
            if (this.known_tags[i].casefold () == key)
                return;
        }
        this.known_tags.add (tag);
    }

    private bool has_tag (string raw) {
        var key = raw.strip ().casefold ();
        for (uint i = 0; i < this.tags.length; i++) {
            if (this.tags[i].casefold () == key)
                return true;
        }
        return false;
    }

    private void add_tag (string raw, bool refresh) {
        var tag = raw.strip ();
        if (tag.length == 0 || has_tag (tag))
            return;
        this.tags.add (tag);
        remember_known_tag (tag);
        if (refresh)
            rebuild_tags ();
    }

    private void rebuild_tags () {
        if (this.tag_flow == null)
            return;
        while (this.tag_flow.get_first_child () != null)
            this.tag_flow.remove (this.tag_flow.get_first_child ());
        for (uint i = 0; i < this.tags.length; i++)
            this.tag_flow.append (tag_chip (this.tags[i]));
        if (this.tag_add != null)
            this.tag_flow.append (this.tag_add);
        this.tag_flow.visible = this.tag_flow.get_first_child () != null;
        sync_save_label ();
    }

    private Gtk.Widget tag_chip (string name) {
        var label = new Gtk.Label (name) {
            ellipsize = Pango.EllipsizeMode.END,
            max_width_chars = 22,
        };
        var remove = new Gtk.Button.from_icon_name (Utils.icon ("window-close-symbolic")) {
            valign = Gtk.Align.CENTER,
            tooltip_text = _("Remove"),
        };
        remove.add_css_class ("flat");
        remove.add_css_class ("circular");
        remove.add_css_class ("contact-tag-remove");
        remove.clicked.connect (() => {
            var key = name.casefold ();
            for (uint i = 0; i < this.tags.length; i++) {
                if (this.tags[i].casefold () == key) {
                    this.tags.remove_index (i);
                    break;
                }
            }
            rebuild_tags ();
        });
        var chip = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 2) {
            hexpand = false,
        };
        chip.add_css_class ("contact-tag");
        chip.append (label);
        if (!this.read_only)
            chip.append (remove);
        return chip;
    }

    private static string canonical_label (string raw) {
        var key = raw.strip ().casefold ();
        if (key.length == 0)
            return "";
        if (key == "email" || key == "e-mail" || key == "mail")
            return "email";
        if (key == "phone" || key == "tel" || key == "telefono"
            || key == "cellulare" || key == "mobile" || key == "cell")
            return "phone";
        return raw.strip ();
    }

    private static string display_label (string stored) {
        if (stored == "email")
            return _("Email");
        if (stored == "phone")
            return _("Phone");
        return stored;
    }

    private static Adw.PreferencesGroup section (string title) {
        return new Adw.PreferencesGroup () {
            title = title,
            margin_start = 16,
            margin_end = 16,
            margin_bottom = 8,
        };
    }

    private string display_name () {
        var given = this.given_row.text.strip ();
        var family = this.surname_row.text.strip ();
        if (given.length > 0 && family.length > 0)
            return "%s %s".printf (given, family);
        if (given.length > 0)
            return given;
        return family;
    }

    private void refresh_avatar () {
        ContactPhotos.paint (this.avatar, display_name (), this.photo);
        refresh_hero ();
        sync_save_label ();
    }

    private void choose_picture () {
        var picker = new AvatarChooser (display_name (), this.photo);
        picker.selected.connect ((name) => {
            this.photo = name;
            refresh_avatar ();
        });
        var host = get_root () as Gtk.Widget;
        if (host != null)
            picker.present (host);
    }

    private void on_save () {
        var given = this.given_row.text.strip ();
        var family = this.surname_row.text.strip ();
        var email = this.email_row.text.strip ();
        if (given.length == 0 && family.length == 0 && email.length == 0) {
            this.given_row.grab_focus ();
            return;
        }
        var contact = new LetterGraph.BookContact () {
            id = this.source.id,
            given_name = given,
            surname = family,
            email = email,
            phone = this.phone_row.text.strip (),
            company = this.company_row.text.strip (),
            job_title = this.title_row.text.strip (),
            department = this.department_row.text.strip (),
            address = this.address_row.text.strip (),
            notes = notes_text (),
            photo = this.photo,
        };
        for (uint i = 0; i < this.tags.length; i++)
            contact.add_category (this.tags[i]);
        contact.join_name ();
        if (contact.name.length == 0)
            contact.name = email;
        for (uint i = 0; i < this.extra_rows.length; i++) {
            var extra = this.extra_rows[i];
            contact.add_detail (extra.label, extra.row.text, extra.section);
        }
        submitted (contact);
    }
}
