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
    private Adw.EntryRow notes_row;
    private Gtk.Button save_button;
    private Adw.PreferencesGroup reach;
    private Adw.PreferencesGroup other;
    private Gtk.FlowBox tag_flow;
    private GenericArray<DetailRow> extra_rows = new GenericArray<DetailRow> ();
    private GenericArray<string> tags = new GenericArray<string> ();
    private GenericArray<string> known_tags = new GenericArray<string> ();
    private GenericArray<ContactDestination> destinations;
    private Gtk.DropDown? book_menu;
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
        content_width = 980;
        content_height = 650;

        this.avatar = new Adw.Avatar (96, "", true);
        var avatar_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 6) {
            margin_top = 10,
            margin_bottom = 10,
            halign = Gtk.Align.CENTER,
            hexpand = true,
        };
        if (this.read_only) {
            this.avatar.halign = Gtk.Align.CENTER;
            avatar_box.append (this.avatar);
        } else {
            var avatar_button = new Gtk.Button () {
                child = this.avatar,
                halign = Gtk.Align.CENTER,
                hexpand = false,
                vexpand = false,
                width_request = 96,
                height_request = 96,
                tooltip_text = _("Choose picture"),
            };
            avatar_button.add_css_class ("flat");
            avatar_button.add_css_class ("contact-avatar-button");
            avatar_button.clicked.connect (choose_picture);
            var avatar_hint = new Gtk.Label (_("Choose picture")) {
                halign = Gtk.Align.CENTER,
            };
            avatar_hint.add_css_class ("dim-label");
            avatar_hint.add_css_class ("caption");
            var pencil = new Gtk.Image.from_icon_name (Utils.icon ("document-edit-symbolic")) {
                pixel_size = 14,
                valign = Gtk.Align.CENTER,
            };
            pencil.add_css_class ("contact-picture-edit");
            var hint_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4) {
                halign = Gtk.Align.CENTER,
            };
            hint_row.append (avatar_hint);
            hint_row.append (pencil);
            var hint_click = new Gtk.GestureClick ();
            hint_click.pressed.connect (() => choose_picture ());
            hint_row.add_controller (hint_click);
            avatar_box.append (avatar_button);
            avatar_box.append (hint_row);
        }
        var picture = section (_("Contact picture"));
        picture.add (avatar_box);

        this.given_row = new Adw.EntryRow () { title = _("Name") };
        this.surname_row = new Adw.EntryRow () { title = _("Surname") };
        this.company_row = new Adw.EntryRow () { title = _("Company") };
        this.title_row = new Adw.EntryRow () { title = _("Job title") };
        this.email_row = new Adw.EntryRow () { title = _("Email") };
        this.phone_row = new Adw.EntryRow () { title = _("Mobile") };
        this.department_row = new Adw.EntryRow () { title = _("Department") };
        this.address_row = new Adw.EntryRow () { title = _("Address") };
        this.notes_row = new Adw.EntryRow () { title = _("Notes") };
        this.given_row.text = this.source.given_name;
        this.surname_row.text = this.source.surname;
        this.company_row.text = this.source.company;
        this.title_row.text = this.source.job_title;
        this.email_row.text = this.source.email;
        this.phone_row.text = this.source.phone;
        this.department_row.text = this.source.department;
        this.address_row.text = this.source.address;
        this.notes_row.text = this.source.notes;
        if (this.read_only) {
            lock_row (this.given_row);
            lock_row (this.surname_row);
            lock_row (this.company_row);
            lock_row (this.title_row);
            lock_row (this.email_row);
            lock_row (this.phone_row);
            lock_row (this.department_row);
            lock_row (this.address_row);
            lock_row (this.notes_row);
        }
        this.given_row.notify["text"].connect (refresh_avatar);
        this.surname_row.notify["text"].connect (refresh_avatar);
        refresh_avatar ();

        var identity = section (_("Personal details"));
        identity.add (this.given_row);
        identity.add (this.surname_row);
        identity.add (this.company_row);
        identity.add (this.title_row);
        identity.add (this.notes_row);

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

        this.tag_flow = new Gtk.FlowBox () {
            selection_mode = Gtk.SelectionMode.NONE,
            homogeneous = false,
            min_children_per_line = 1,
            max_children_per_line = 6,
            column_spacing = 6,
            row_spacing = 6,
            margin_top = 8,
            margin_bottom = 8,
            margin_start = 8,
            margin_end = 8,
            hexpand = true,
            valign = Gtk.Align.START,
        };
        var categories = section (_("Categories"));
        categories.add (this.tag_flow);
        if (!this.read_only)
            attach_tag_plus (categories);
        rebuild_tags ();

        picture.margin_end = 8;
        identity.margin_end = 8;
        this.reach.margin_start = 8;
        this.other.margin_start = 8;
        categories.margin_start = 8;

        var left = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
            hexpand = true,
            valign = Gtk.Align.START,
        };
        left.append (picture);
        left.append (identity);
        var right = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
            hexpand = true,
            valign = Gtk.Align.START,
        };
        right.append (this.reach);
        right.append (this.other);
        right.append (categories);
        var columns = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) {
            hexpand = true,
            vexpand = true,
            homogeneous = true,
            valign = Gtk.Align.FILL,
        };
        columns.append (left);
        columns.append (right);

        var page = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
            vexpand = true,
        };
        if (this.read_only)
            page.append (directory_notice ());
        else if (this.destinations.length > 0)
            page.append (book_section ());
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

        var toolbar = new Adw.ToolbarView () {
            content = new Gtk.ScrolledWindow () {
                child = page,
                hscrollbar_policy = Gtk.PolicyType.NEVER,
                vexpand = true,
            },
        };
        toolbar.add_top_bar (header);
        child = toolbar;

        Adw.EntryRow[] rows = {
            this.given_row, this.surname_row, this.company_row, this.title_row, this.email_row,
            this.phone_row, this.department_row, this.address_row, this.notes_row,
        };
        foreach (var row in rows)
            row.notify["text"].connect (sync_save_label);
        if (this.book_menu != null)
            this.book_menu.notify["selected"].connect (sync_save_label);
        this.clean_state = state_signature ();
        sync_save_label ();
    }

    private string state_signature () {
        var parts = new StringBuilder ();
        Adw.EntryRow[] rows = {
            this.given_row, this.surname_row, this.company_row, this.title_row, this.email_row,
            this.phone_row, this.department_row, this.address_row, this.notes_row,
        };
        foreach (var row in rows)
            parts.append (row.text.strip ()).append_c ('\x1f');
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

    private Gtk.Widget book_section () {
        var names = new Gtk.StringList (null);
        uint selected = 0;
        for (uint i = 0; i < this.destinations.length; i++) {
            names.append (this.destinations[i].title);
            if (this.destinations[i].key == this.destination_key)
                selected = i;
        }
        this.book_menu = new Gtk.DropDown (names, null) {
            selected = selected,
            hexpand = true,
            valign = Gtk.Align.CENTER,
        };
        var factory = new Gtk.SignalListItemFactory ();
        factory.setup.connect ((obj) => {
            var item = obj as Gtk.ListItem;
            if (item == null)
                return;
            item.child = new Gtk.Label ("") {
                xalign = 0,
                ellipsize = Pango.EllipsizeMode.END,
                hexpand = true,
            };
        });
        factory.bind.connect ((obj) => {
            var item = obj as Gtk.ListItem;
            if (item == null)
                return;
            var label = item.child as Gtk.Label;
            var text = item.item as Gtk.StringObject;
            if (label != null && text != null)
                label.label = text.string;
        });
        this.book_menu.factory = factory;
        this.book_menu.notify["selected"].connect (() => {
            var index = this.book_menu.selected;
            if (index < this.destinations.length)
                this.destination_key = this.destinations[index].key;
        });
        if (selected < this.destinations.length)
            this.destination_key = this.destinations[selected].key;
        var row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) {
            margin_top = 4,
            margin_bottom = 4,
            margin_start = 12,
            margin_end = 6,
            hexpand = true,
        };
        row.append (this.book_menu);
        var list = new Gtk.ListBox () {
            selection_mode = Gtk.SelectionMode.NONE,
            hexpand = true,
        };
        list.add_css_class ("boxed-list");
        list.append (new Gtk.ListBoxRow () {
            selectable = false,
            activatable = false,
            child = row,
        });
        var title = new Gtk.Label (_("Address book")) {
            xalign = 0,
            margin_bottom = 6,
        };
        title.add_css_class ("heading");
        var wrap = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
            margin_top = 12,
            margin_bottom = 4,
            margin_start = 16,
            margin_end = 16,
        };
        wrap.append (title);
        wrap.append (list);
        return wrap;
    }

    private void attach_plus (Adw.PreferencesGroup group) {
        var button = plus_button (_("Add field"));
        var popover = field_popover (group);
        popover.set_parent (button);
        button.clicked.connect (() => popover.popup ());
        group.header_suffix = button;
    }

    private void attach_tag_plus (Adw.PreferencesGroup group) {
        var button = plus_button (_("Add category"));
        var popover = tag_popover ();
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
                add_tag (tag_name, true);
                var host = entry.get_ancestor (typeof (Gtk.Popover)) as Gtk.Popover;
                if (host != null)
                    host.popdown ();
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
        add_tag (entry.text, true);
        entry.text = "";
        popover.popdown ();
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
        sync_save_label ();
    }

    private void choose_picture () {
        var picker = new AvatarChooser (display_name ());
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
            notes = this.notes_row.text.strip (),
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
