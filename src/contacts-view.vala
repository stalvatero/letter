/**
 * Contacts workspace. The account rail stays; this replaces the mail panes.
 * Microsoft 365 books come from Graph (Contacts.Read). A local book lives on disk.
 */
/* The search field of the mail list, for Contacts and Calendar. */
public class Mail.ContactsSearchField : Gtk.Box {
    public signal void changed ();
    public signal void stopped ();

    private Gtk.Text input;
    private Gtk.Button clear_button;

    public string text {
        get { return this.input.text; }
    }

    public string placeholder {
        get { return this.input.placeholder_text; }
        set { this.input.placeholder_text = value; }
    }

    construct {
        orientation = Gtk.Orientation.HORIZONTAL;
        spacing = 4;
        hexpand = true;
        valign = Gtk.Align.CENTER;
        add_css_class ("mail-search-field");

        var icon = new Gtk.Image.from_icon_name (Utils.icon ("system-search-symbolic")) {
            valign = Gtk.Align.CENTER,
            can_target = false,
        };
        icon.add_css_class ("dim-label");

        this.input = new Gtk.Text () {
            hexpand = true,
            valign = Gtk.Align.CENTER,
            placeholder_text = _("Search contacts"),
            propagate_text_width = false,
        };
        this.input.add_css_class ("mail-search-input");
        this.input.notify["text"].connect (() => {
            this.clear_button.visible = this.input.text.length > 0;
            changed ();
        });
        var keys = new Gtk.EventControllerKey ();
        keys.propagation_phase = Gtk.PropagationPhase.CAPTURE;
        keys.key_pressed.connect ((keyval, keycode, state) => {
            if (keyval != Gdk.Key.Escape)
                return false;
            if (this.input.text.length > 0)
                this.input.text = "";
            else
                stopped ();
            return true;
        });
        this.input.add_controller (keys);

        this.clear_button = new Gtk.Button.from_icon_name (Utils.icon ("edit-clear-symbolic")) {
            valign = Gtk.Align.CENTER,
            tooltip_text = _("Clear search"),
            can_focus = false,
            focusable = false,
            visible = false,
        };
        this.clear_button.add_css_class ("flat");
        this.clear_button.add_css_class ("mail-search-clear");
        this.clear_button.clicked.connect (() => {
            this.input.text = "";
            this.input.grab_focus ();
        });

        append (icon);
        append (this.input);
        append (this.clear_button);
    }

    /* For Gtk.SearchBar.connect_entry: typed keys land in the field. */
    public Gtk.Editable editable {
        get { return this.input; }
    }

    public new void grab_focus () {
        this.input.grab_focus ();
    }

    public void clear () {
        this.input.text = "";
    }
}

public class Mail.ContactsView : Adw.Bin {
    public signal void compose_to (string name, string email);

    private class BookRef : Object {
        public Account? account;
        public string folder_id = "";
        public string name = "";
        public bool favorites;
        public bool category;
        public string tag = "";
        public bool local;
        public bool gal;
        /* A Google address book (CardDAV); folder_id is its server path. */
        public bool google;
        /* Pictures the last Google read carried (contact id → image). */
        public HashTable<string, Bytes>? google_photos;
        /* A server read is under way. */
        public bool refreshing;
        /* Pictures are being read from Outlook. */
        public bool photo_sync;
        public string local_id = "";
        public string color = "";
        public GenericArray<LetterGraph.BookContact>? people;
        public Gtk.Image? icon;
        public Gtk.Label? label;
        public Gtk.Button? star;
    }

    private class LocalBook : Object {
        public string id = "";
        public string name = "";
        public string color = "";
        public GenericArray<LetterGraph.BookContact> people = new GenericArray<LetterGraph.BookContact> ();
    }

    private class AccountSection : Object {
        public Account account;
        public Gtk.Image arrow;
        public Gtk.ListBoxRow header;
        public Gtk.ListBoxRow tail;
        public bool expanded = true;
    }

    private class FavItem : Object {
        public string account_id = "";
        public LetterGraph.BookContact person;
    }

    private class ContactLine : Object {
        public Account? account;
        public string account_id = "";
        public BookRef? book;
        public LetterGraph.BookContact person;
        public Gtk.ListBoxRow row;
        public Gtk.Button card_button;
        public Gtk.Button heart_button;
        public Gtk.Button send_button;
    }

    private const string LOCAL_ACCOUNT_PREFIX = "local:";
    private const int ACCOUNT_MARK = 24;
    /* The PC stroke fills its canvas. Brand marks keep padding, so a
     * smaller glyph in the same 24px slot lines the two up. */
    private const int LOCAL_MARK = 18;
    private const string[] BOOK_COLORS = {
        "#1c1c1c", "#5e5c64", "#c01c28", "#e66100", "#e5a50a",
        "#26a269", "#1c71d8", "#813d9c", "#ffffff"
    };
    private const string[] BOOK_COLOR_NAMES = {
        N_("Black"), N_("Gray"), N_("Red"), N_("Orange"), N_("Gold"),
        N_("Green"), N_("Blue"), N_("Purple"), N_("White")
    };

    private Gtk.Stack pages;
    private Gtk.ListBox books_list;
    private Gtk.SizeGroup header_sizes;
    private Adw.HeaderBar books_header;
    private Adw.OverlaySplitView books_split;
    private Gtk.Button books_toggle;
    private Gtk.Button new_button;
    private Gtk.Label new_label;
    /* Address-book panel width range (Adw: fraction × width inside it). */
    private const int BOOKS_MIN_PX = 220;
    private const int BOOKS_MAX_PX = 300;
    /* Width right of the account rail where the panel floats over the list.
     * Measured: panel 220 + people bar 350 px min = 570; the window minimum
     * leaves 752, so this only acts with large text scales. */
    private const double BOOKS_COLLAPSE_SP = 640;
    /* "New" keeps only its icon below this (bar 390 → 356 px). */
    private const double COMPACT_BAR_SP = 480;
    private Adw.HeaderBar people_header;
    private Adw.WindowTitle heading;
    private ContactsSearchField search_field;
    private Gtk.SearchBar search_bar;
    private Gtk.ToggleButton search_toggle;
    private Adw.HeaderBar empty_header;
    private Gtk.Widget? main_menu;
    private Gtk.Box column_header;
    private Gtk.Stack list_stack;
    private Gtk.ListBox people_list;
    private Adw.StatusPage empty_page;
    private Adw.StatusPage error_page;
    private Gtk.ListBoxRow? favorites_row;
    private GenericArray<Gtk.ListBoxRow> category_rows = new GenericArray<Gtk.ListBoxRow> ();
    private Gtk.ListBoxRow? local_header;
    private Gtk.ListBoxRow? local_tail;
    private Gtk.Image? local_arrow;
    private BookRef favorites_book;
    private GenericArray<Account> accounts = new GenericArray<Account> ();
    private GenericArray<AccountSection> sections = new GenericArray<AccountSection> ();
    private GenericArray<BookRef> books = new GenericArray<BookRef> ();
    private GenericArray<LocalBook> local_books = new GenericArray<LocalBook> ();
    private GenericArray<FavItem> fav_items = new GenericArray<FavItem> ();
    private GenericArray<ContactLine> lines = new GenericArray<ContactLine> ();
    private BookRef? active_book;
    private bool showing_favorites;
    private bool local_expanded = true;
    private bool local_hidden;
    private bool network_listed;
    private bool network_loading;
    private bool rebuilding;
    private bool opened;
    private bool alive = true;
    /* Contact changes waiting for Microsoft (see PimJournal). */
    private PimJournal? pending;
    private Json.Object? people_cache;
    private bool told_no_gal;
    private uint flush_timer;
    private bool flushing;
    private uint books_generation;
    private uint people_generation;
    private Cancellable? people_cancellable;
    private string selected_contact_id = "";
    private string preferred_key = "";
    private bool opening_preferred;
    private bool selecting_book;
    private HashTable<string, string> photos = new HashTable<string, string> (str_hash, str_equal);
    /* Outlook's pictures: contact id → when last asked and the file it gave. */
    private HashTable<string, RemotePhoto>? remote_photos;
    /* Pictures are asked again after a week, to follow changes in Outlook. */
    private const int64 PHOTO_RECHECK_S = 7 * 24 * 3600;

    private class RemotePhoto : Object {
        public int64 at;
        public string name = "";
        /* Google sends pictures inside the vCard: their checksum. */
        public string hash = "";
    }
    private HashTable<string, FieldBag> custom_fields = new HashTable<string, FieldBag> (str_hash, str_equal);

    private class FieldBag : Object {
        public GenericArray<LetterGraph.ContactDetail> details = new GenericArray<LetterGraph.ContactDetail> ();
    }
    private Gtk.CssProvider book_color_css;
    private bool book_colors_ready;

    construct {
        hexpand = true;
        vexpand = true;
        this.book_color_css = new Gtk.CssProvider ();
        this.favorites_book = new BookRef () {
            favorites = true,
            name = _("Favorite contacts"),
        };
        load_favorites ();
        load_photos ();
        load_custom_fields ();
        load_local_books ();
        load_preferred ();

        var empty_status = new Adw.StatusPage () {
            title = _("No address books yet"),
            description = _("Microsoft 365 and Gmail accounts show their contacts here."),
            icon_name = Utils.icon ("x-office-address-book-symbolic"),
        };
        /* The empty page keeps a bar so window buttons and the main menu
         * stay reachable before any address book loads. */
        this.empty_header = new Adw.HeaderBar () {
            title_widget = new Adw.WindowTitle (_("Contacts"), ""),
        };
        this.empty_header.add_css_class ("letter-toolbar");
        var empty = new Adw.ToolbarView () {
            content = empty_status,
        };
        empty.add_top_bar (this.empty_header);

        this.books_list = new Gtk.ListBox () {
            selection_mode = Gtk.SelectionMode.SINGLE,
            vexpand = true,
        };
        this.books_list.add_css_class ("navigation-sidebar");
        this.books_list.row_selected.connect (on_book_selected);
        this.books_list.row_activated.connect (on_account_header_activated);

        this.books_header = new Adw.HeaderBar () {
            show_start_title_buttons = false,
            show_end_title_buttons = false,
            title_widget = new Adw.WindowTitle (_("Address books"), ""),
        };
        this.books_header.add_css_class ("letter-toolbar");
        this.books_toggle = new Gtk.Button.from_icon_name (Utils.icon ("sidebar-show-symbolic")) {
            valign = Gtk.Align.CENTER,
            tooltip_text = _("Hide the panel"),
        };
        this.books_toggle.add_css_class ("flat");
        this.books_toggle.clicked.connect (() => {
            this.books_split.show_sidebar = !this.books_split.show_sidebar;
        });

        var books_view = new Adw.ToolbarView () {
            content = new Gtk.ScrolledWindow () {
                child = this.books_list,
                hscrollbar_policy = Gtk.PolicyType.NEVER,
                vexpand = true,
            },
        };
        books_view.add_top_bar (this.books_header);

        this.heading = new Adw.WindowTitle (_("Contacts"), "");
        this.search_field = new ContactsSearchField ();
        this.search_field.hexpand = true;
        this.search_field.changed.connect (on_search_changed);
        this.search_bar = new Gtk.SearchBar () {
            child = this.search_field,
            key_capture_widget = this,
        };
        this.search_bar.connect_entry (this.search_field.editable);
        /* Typing anywhere opens the bar: the toggle follows. */
        this.search_bar.notify["search-mode-enabled"].connect (() => {
            if (this.search_toggle.active != this.search_bar.search_mode_enabled)
                this.search_toggle.active = this.search_bar.search_mode_enabled;
        });
        this.search_toggle = new Gtk.ToggleButton () {
            icon_name = Utils.icon ("system-search-symbolic"),
            tooltip_text = _("Search contacts"),
            valign = Gtk.Align.CENTER,
        };
        this.search_toggle.add_css_class ("flat");
        this.search_toggle.toggled.connect (() => {
            this.search_bar.search_mode_enabled = this.search_toggle.active;
            this.search_toggle.tooltip_text = this.search_toggle.active
                ? _("Close Search")
                : _("Search contacts");
            if (this.search_toggle.active)
                this.search_field.grab_focus ();
            else if (this.search_field.text.length > 0)
                this.search_field.clear ();
        });
        this.search_field.stopped.connect (() => {
            this.search_toggle.active = false;
        });

        var new_icon = new Gtk.Image.from_icon_name (contacts_icon ("user-circle-plus", "contact-new-symbolic"));
        var new_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4) {
            valign = Gtk.Align.CENTER,
        };
        new_box.append (new_icon);
        /* As "New event" in the calendar. */
        this.new_label = new Gtk.Label (_("New contact"));
        new_box.append (this.new_label);
        this.new_button = new Gtk.Button () {
            child = new_box,
            tooltip_text = _("New contact"),
            valign = Gtk.Align.CENTER,
        };
        this.new_button.add_css_class ("suggested-action");
        this.new_button.add_css_class ("pill");
        this.new_button.add_css_class ("compose-button");
        this.new_button.clicked.connect (() => open_card (null, null));

        this.people_header = new Adw.HeaderBar () {
            show_start_title_buttons = false,
            show_end_title_buttons = false,
            title_widget = this.heading,
        };
        this.people_header.add_css_class ("letter-toolbar");
        /* Mail headers share one height. Match that here so "Address books"
         * sits on the same line as the window controls, not on the top edge. */
        this.header_sizes = new Gtk.SizeGroup (Gtk.SizeGroupMode.VERTICAL);
        this.header_sizes.add_widget (this.books_header);
        this.header_sizes.add_widget (this.people_header);
        this.people_header.show_end_title_buttons = true;
        this.people_header.pack_end (this.search_toggle);

        this.column_header = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 12) {
            margin_top = 6,
            margin_bottom = 6,
            margin_start = 12,
            margin_end = 16,
        };
        this.column_header.add_css_class ("contacts-column-header");

        this.people_list = new Gtk.ListBox () {
            selection_mode = Gtk.SelectionMode.MULTIPLE,
            activate_on_single_click = false,
            vexpand = true,
        };
        this.people_list.add_css_class ("contacts-list");
        this.people_list.row_selected.connect (on_person_selected);
        /* Double click or Enter opens the card. */
        this.people_list.row_activated.connect ((row) => {
            var line = row.get_data<ContactLine> ("line");
            if (line != null)
                open_card (line.person, line);
        });
        /* Initials apart: a letter heads each run of names. */
        this.people_list.set_header_func ((row, before) => {
            var letter = initial_of (row);
            if (letter.length == 0 || (before != null && initial_of (before) == letter)) {
                row.set_header (null);
                return;
            }
            var heading = new Gtk.Label (letter) {
                xalign = 0,
                margin_start = 18,
                margin_top = before == null ? 4 : 12,
                margin_bottom = 2,
            };
            heading.add_css_class ("contacts-letter");
            row.set_header (heading);
        });

        var list_page = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
            vexpand = true,
        };
        list_page.append (this.column_header);
        list_page.append (new Gtk.ScrolledWindow () {
            child = this.people_list,
            hscrollbar_policy = Gtk.PolicyType.NEVER,
            overlay_scrolling = true,
            vexpand = true,
        });

        var loading = new Gtk.Box (Gtk.Orientation.VERTICAL, 12) {
            valign = Gtk.Align.CENTER,
            halign = Gtk.Align.CENTER,
            vexpand = true,
        };
        loading.append (new Adw.Spinner ());
        loading.append (new Gtk.Label (_("Loading contacts…")));

        this.empty_page = new Adw.StatusPage () {
            title = _("No contacts in this address book"),
            icon_name = contacts_icon ("user-circle", "avatar-default-symbolic"),
            vexpand = true,
        };
        this.error_page = new Adw.StatusPage () {
            title = _("Could not load contacts"),
            icon_name = "dialog-warning-symbolic",
            vexpand = true,
        };

        this.list_stack = new Gtk.Stack () {
            vexpand = true,
            transition_type = Gtk.StackTransitionType.NONE,
        };
        this.list_stack.add_named (loading, "loading");
        this.list_stack.add_named (list_page, "list");
        this.list_stack.add_named (this.empty_page, "empty");
        this.list_stack.add_named (this.error_page, "error");

        var people_body = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
            vexpand = true,
        };
        people_body.append (this.search_bar);
        people_body.append (this.list_stack);
        var people_view = new Adw.ToolbarView () {
            content = people_body,
        };
        people_view.add_top_bar (this.people_header);

        this.books_split = new Adw.OverlaySplitView () {
            sidebar = books_view,
            content = people_view,
            show_sidebar = true,
            min_sidebar_width = BOOKS_MIN_PX,
            max_sidebar_width = BOOKS_MAX_PX,
            sidebar_width_fraction = 0.24,
            hexpand = true,
            vexpand = true,
        };

        this.pages = new Gtk.Stack () {
            hexpand = true,
            vexpand = true,
            transition_type = Gtk.StackTransitionType.NONE,
        };
        this.pages.add_named (empty, "empty");
        this.pages.add_named (this.books_split, "books");
        this.books_split.notify["collapsed"].connect (() => place_books_toggle ());
        this.books_split.notify["show-sidebar"].connect (() => place_books_toggle ());
        place_books_toggle ();
        this.pages.visible_child_name = "empty";
        this.pages.notify["visible-child-name"].connect (() => place_main_menu ());

        /* Measured on the area right of the account rail, so the panel docks
         * or floats from the space it really gets — at startup too. */
        var bin = new Adw.BreakpointBin () {
            child = this.pages,
            width_request = 360,
            height_request = 300,
        };
        var collapse = new Adw.Breakpoint (new Adw.BreakpointCondition.length (
            Adw.BreakpointConditionLengthType.MAX_WIDTH,
            BOOKS_COLLAPSE_SP,
            Adw.LengthUnit.SP
        ));
        collapse.add_setter (this.books_split, "collapsed", true);
        bin.add_breakpoint (collapse);
        var compact = new Adw.Breakpoint (new Adw.BreakpointCondition.length (
            Adw.BreakpointConditionLengthType.MAX_WIDTH,
            COMPACT_BAR_SP,
            Adw.LengthUnit.SP
        ));
        compact.add_setter (this.new_label, "visible", false);
        bin.add_breakpoint (compact);
        child = bin;
    }

    public void attach_main_menu (Gtk.Widget menu) {
        this.main_menu = menu;
        place_main_menu ();
    }

    /* The menu follows the visible page: the people bar, or the empty one. */
    private void place_main_menu () {
        if (this.main_menu == null)
            return;
        if (this.search_toggle.parent != null)
            this.search_toggle.unparent ();
        if (this.main_menu.parent != null)
            this.main_menu.unparent ();
        if (this.pages.visible_child_name == "empty") {
            this.empty_header.pack_end (this.main_menu);
        } else {
            this.people_header.pack_end (this.main_menu);
        }
        this.people_header.pack_end (this.search_toggle);
    }

    /* Docked: the address books sit beside the list. A floating or hidden
     * panel leaves the people bar as the leftmost chrome. */
    private bool books_docked () {
        return this.books_split.show_sidebar && !this.books_split.collapsed;
    }

    /* Start-side window buttons (left decoration layouts) belong to the
     * leftmost bar: the address books' while docked, the people bar's
     * otherwise. */
    private void apply_start_controls () {
        var docked = books_docked ();
        this.books_header.show_start_title_buttons = docked;
        this.people_header.show_start_title_buttons = !docked;
    }

    private void place_books_toggle () {
        if (this.books_toggle.parent != null)
            this.books_toggle.unparent ();
        if (this.new_button.parent != null)
            this.new_button.unparent ();
        if (books_docked ()) {
            this.books_header.pack_start (this.books_toggle);
            this.people_header.pack_start (this.new_button);
        } else {
            this.people_header.pack_start (this.books_toggle);
            this.people_header.pack_start (this.new_button);
        }
        this.books_toggle.tooltip_text = this.books_split.show_sidebar
            ? _("Hide the panel")
            : _("Show the panel");
        apply_start_controls ();
    }

    public override void dispose () {
        this.alive = false;
        this.books_generation++;
        this.people_cancellable?.cancel ();
        base.dispose ();
    }

    public void set_accounts (GenericArray<Account> next) {
        this.accounts = new GenericArray<Account> ();
        for (uint i = 0; i < next.length; i++) {
            var account = next[i];
            if (account.enabled && account.has_contacts
                && (account.backend_name == "letter-graph" || google_account (account)))
                this.accounts.add (account);
        }
        rebuild_sidebar ();
        if (this.opened)
            load_books.begin ();
    }

    /* Compose, the address picker and sender trust read Letter's copy of
     * the address books (contacts-cache.json): keep every book in it, not
     * only the ones opened here. Runs with the sync timer, at most every
     * few hours. The organisation directory is left out (compose asks it
     * directly). */
    private const int64 BOOKS_REFRESH_US = 4 * 3600 * (int64) 1000000;
    private int64 books_read_at;
    private bool books_reading;

    public void keep_books_fresh () {
        if (!this.alive || this.books_reading || this.accounts.length == 0)
            return;
        var now = get_monotonic_time ();
        if (this.books_read_at != 0 && now - this.books_read_at < BOOKS_REFRESH_US)
            return;
        read_all_books.begin ();
    }

    private async void read_all_books () {
        this.books_reading = true;
        while (this.alive && this.network_loading) {
            Timeout.add (300, read_all_books.callback);
            yield;
        }
        if (this.alive)
            yield load_books ();
        var generation = this.books_generation;
        var snapshot = this.books.copy ((b) => b);
        var read = false;
        for (uint i = 0; i < snapshot.length; i++) {
            if (!this.alive || generation != this.books_generation)
                break;
            var book = snapshot[i];
            if (book.local || book.account == null || book.favorites || book.category || book.gal)
                continue;
            /* Loaded here already: its own refresh saves what changed. */
            if (book.people != null) {
                yield refresh_book (book);
                continue;
            }
            var fresh = yield read_book (book);
            if (!this.alive || generation != this.books_generation)
                break;
            if (fresh == null || book.people != null)
                continue;
            book.people = fresh;
            settle_people (book, book.people);
            read = true;
        }
        if (read && this.alive && generation == this.books_generation)
            save_people_cache ();
        this.books_read_at = get_monotonic_time ();
        this.books_reading = false;
    }

    public void ensure_open () {
        this.opened = true;
        if (this.local_hidden && this.accounts.length == 0) {
            this.pages.visible_child_name = "empty";
            return;
        }
        this.pages.visible_child_name = "books";
        this.opening_preferred = true;
        if (this.books.length == 0)
            rebuild_sidebar ();
        else
            select_opening_book ();
        if (!this.network_listed && !this.network_loading)
            load_books.begin ();
    }

    private void on_search_changed () {
        if (this.active_book != null && (this.showing_favorites || this.active_book.people != null))
            present_people ();
    }

    private void rebuild_sidebar () {
        this.people_cancellable?.cancel ();
        this.books_generation++;
        this.network_listed = false;
        this.network_loading = false;
        this.active_book = null;
        this.showing_favorites = false;
        this.books = new GenericArray<BookRef> ();
        this.sections = new GenericArray<AccountSection> ();
        this.local_header = null;
        this.local_tail = null;
        this.local_arrow = null;
        this.favorites_row = null;
        this.category_rows = new GenericArray<Gtk.ListBoxRow> ();
        while (this.books_list.get_row_at_index (0) != null)
            this.books_list.remove (this.books_list.get_row_at_index (0));

        var show = !this.local_hidden || this.accounts.length > 0;
        this.pages.visible_child_name = show ? "books" : "empty";
        if (!show)
            return;
        if (!this.local_hidden)
            append_local_section ();
        for (uint i = 0; i < this.accounts.length; i++)
            append_account_header (this.accounts[i]);
        append_favorites_row ();
        refresh_category_rows ();
        if (this.books.length > 0)
            select_opening_book ();
        else
            show_waiting_people ();
    }

    private void show_waiting_people () {
        this.heading.title = _("Contacts");
        this.heading.subtitle = "";
        this.column_header.visible = false;
        this.list_stack.visible_child_name = "empty";
    }

    private void append_local_section () {
        this.local_arrow = new Gtk.Image.from_icon_name (Utils.icon (
            this.local_expanded ? "pan-down-symbolic" : "pan-end-symbolic"
        ));
        var title = new Gtk.Label (_("Local address book")) {
            xalign = 0,
            ellipsize = Pango.EllipsizeMode.END,
            hexpand = true,
        };
        title.add_css_class ("heading");
        var brand = account_mark (contacts_icon ("all-in-one-pc", "computer-symbolic"), LOCAL_MARK);
        var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8) {
            margin_top = 6,
            margin_bottom = 6,
            margin_start = 8,
            margin_end = 8,
        };
        box.append (this.local_arrow);
        box.append (brand);
        box.append (title);

        var header = new Gtk.ListBoxRow () {
            child = box,
            activatable = true,
            selectable = false,
        };
        var click = new Gtk.GestureClick ();
        click.button = 3;
        click.pressed.connect ((n_press, x, y) => popup_local_menu (header, x, y));
        header.add_controller (click);
        this.local_header = header;
        this.local_tail = header;
        this.books_list.append (header);
        for (uint i = 0; i < this.local_books.length; i++)
            add_book_row (book_from_local (this.local_books[i]));
    }

    private void append_favorites_row () {
        var icon = new Gtk.Image.from_icon_name (contacts_icon ("heart", "starred-symbolic")) {
            pixel_size = 18,
        };
        icon.add_css_class ("contact-heart-on");
        var label = new Gtk.Label (_("Favorite contacts")) {
            xalign = 0,
            ellipsize = Pango.EllipsizeMode.END,
            hexpand = true,
        };
        var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8) {
            margin_top = 12,
            margin_bottom = 8,
            margin_start = 12,
            margin_end = 12,
        };
        box.append (icon);
        box.append (label);
        var row = new Gtk.ListBoxRow () {
            child = box,
            activatable = false,
            selectable = true,
            visible = this.fav_items.length > 0,
        };
        row.set_data ("book", this.favorites_book);
        this.favorites_row = row;
        this.books_list.append (row);
    }

    private void refresh_category_rows () {
        string selected_tag = "";
        var selected = this.books_list.get_selected_row ();
        if (selected != null) {
            var current = selected.get_data<BookRef> ("book");
            if (current != null && current.category)
                selected_tag = current.tag;
        }
        for (uint i = 0; i < this.category_rows.length; i++)
            this.books_list.remove (this.category_rows[i]);
        this.category_rows = new GenericArray<Gtk.ListBoxRow> ();
        var tags = gather_tags ();
        Gtk.ListBoxRow? after = this.favorites_row;
        Gtk.ListBoxRow? reselect = null;
        /* Categories under their own heading, as the calendars' sections. */
        if (tags.length > 0) {
            var title = new Gtk.Label (_("Categories")) {
                xalign = 0,
                margin_top = 14,
                margin_bottom = 4,
                margin_start = 14,
            };
            title.add_css_class ("heading");
            var heading = new Gtk.ListBoxRow () {
                child = title,
                selectable = false,
                activatable = false,
            };
            if (after != null)
                insert_row_after (heading, after);
            else
                this.books_list.append (heading);
            after = heading;
            this.category_rows.add (heading);
        }
        for (uint i = 0; i < tags.length; i++) {
            var row = category_row (tags[i]);
            if (after != null)
                insert_row_after (row, after);
            else
                this.books_list.append (row);
            after = row;
            this.category_rows.add (row);
            if (selected_tag.length > 0 && tags[i].casefold () == selected_tag.casefold ())
                reselect = row;
        }
        if (reselect != null)
            this.books_list.select_row (reselect);
    }

    private Gtk.ListBoxRow category_row (string tag) {
        var icon = new Gtk.Image.from_icon_name ("letter-tag-symbolic") {
            pixel_size = 16,
        };
        icon.add_css_class ("contact-tag-icon");
        var label = new Gtk.Label (tag) {
            xalign = 0,
            ellipsize = Pango.EllipsizeMode.END,
            hexpand = true,
        };
        var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8) {
            margin_top = 6,
            margin_bottom = 6,
            margin_start = 12,
            margin_end = 12,
        };
        box.append (icon);
        box.append (label);
        var row = new Gtk.ListBoxRow () {
            child = box,
            activatable = false,
            selectable = true,
        };
        row.set_data ("book", new BookRef () {
            category = true,
            tag = tag,
            name = tag,
        });
        return row;
    }

    private GenericArray<string> gather_tags () {
        var tags = new GenericArray<string> ();
        for (uint i = 0; i < this.books.length; i++) {
            var people = this.books[i].people;
            if (people == null)
                continue;
            for (uint p = 0; p < people.length; p++)
                collect_tags (tags, people[p]);
        }
        tags.sort_with_data ((a, b) => a.casefold ().collate (b.casefold ()));
        return tags;
    }

    private static void collect_tags (GenericArray<string> into, LetterGraph.BookContact person) {
        for (uint i = 0; i < person.categories.length; i++) {
            var tag = person.categories[i].strip ();
            if (tag.length == 0)
                continue;
            var key = tag.casefold ();
            var known = false;
            for (uint n = 0; n < into.length; n++) {
                if (into[n].casefold () == key) {
                    known = true;
                    break;
                }
            }
            if (!known)
                into.add (tag);
        }
    }

    private static bool person_has_tag (LetterGraph.BookContact person, string tag) {
        var key = tag.casefold ();
        for (uint i = 0; i < person.categories.length; i++) {
            if (person.categories[i].casefold () == key)
                return true;
        }
        return false;
    }

    private void refresh_favorites_row () {
        if (this.favorites_row != null)
            this.favorites_row.visible = this.fav_items.length > 0;
        if (this.fav_items.length == 0 && this.showing_favorites && this.books.length > 0)
            this.books_list.select_row (book_row (this.books[0]));
    }

    private void append_account_header (Account account) {
        var arrow = new Gtk.Image.from_icon_name (Utils.icon ("pan-down-symbolic"));
        var text = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
            hexpand = true,
        };
        var title = account.display_name.strip ().length > 0
            ? account.display_name.strip ()
            : (account.email ?? "");
        var name = new Gtk.Label (title) {
            xalign = 0,
            ellipsize = Pango.EllipsizeMode.END,
        };
        name.add_css_class ("heading");
        text.append (name);
        var email = account.email ?? "";
        if (email.length > 0 && email != title) {
            var mail = new Gtk.Label (email) {
                xalign = 0,
                ellipsize = Pango.EllipsizeMode.END,
            };
            mail.add_css_class ("dim-label");
            mail.add_css_class ("caption");
            text.append (mail);
        }
        var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8) {
            margin_top = 6,
            margin_bottom = 6,
            margin_start = 8,
            margin_end = 8,
        };
        box.append (arrow);
        box.append (account_mark_image (Utils.account_brand_image (account, ACCOUNT_MARK)));
        box.append (text);

        var header = new Gtk.ListBoxRow () {
            child = box,
            activatable = true,
            selectable = false,
        };
        var section = new AccountSection () {
            account = account,
            arrow = arrow,
            header = header,
            tail = header,
        };
        header.set_data ("section", section);
        this.sections.add (section);
        this.books_list.append (header);
    }

    private void on_account_header_activated (Gtk.ListBoxRow row) {
        if (row == this.local_header) {
            set_local_expanded (!this.local_expanded);
            return;
        }
        var section = row.get_data<AccountSection> ("section");
        if (section == null)
            return;
        section.expanded = !section.expanded;
        section.arrow.icon_name = Utils.icon (
            section.expanded ? "pan-down-symbolic" : "pan-end-symbolic"
        );
        set_account_books_visible (section.account, section.expanded);
    }

    private void set_local_expanded (bool expanded) {
        this.local_expanded = expanded;
        if (this.local_arrow != null) {
            this.local_arrow.icon_name = Utils.icon (
                expanded ? "pan-down-symbolic" : "pan-end-symbolic"
            );
        }
        for (uint i = 0; i < this.books.length; i++) {
            if (!this.books[i].local)
                continue;
            var row = book_row (this.books[i]);
            if (row != null)
                row.visible = expanded;
        }
    }

    private void set_account_books_visible (Account account, bool visible) {
        for (uint i = 0; i < this.books.length; i++) {
            if (this.books[i].account == null || !accounts_same (this.books[i].account, account))
                continue;
            var row = book_row (this.books[i]);
            if (row != null)
                row.visible = visible;
        }
    }

    private async void load_books () {
        if (this.network_loading || this.network_listed)
            return;
        if (this.accounts.length == 0) {
            this.network_listed = true;
            return;
        }
        this.network_loading = true;
        var generation = this.books_generation;
        var snapshot = this.accounts;
        for (uint i = 0; i < snapshot.length; i++) {
            if (!this.alive || generation != this.books_generation)
                return;
            yield load_account_books (snapshot[i], generation);
        }
        if (!this.alive || generation != this.books_generation)
            return;
        this.network_loading = false;
        this.network_listed = true;
        if (this.opening_preferred)
            select_opening_book ();
        else if (this.active_book == null && this.books.length > 0)
            select_book (this.books[0]);
    }

    private async void load_account_books (Account account, uint generation) {
        var ident = identity_for (account);
        if (ident == null)
            return;
        if (google_account (account)) {
            yield load_google_books (account, ident, generation);
            return;
        }

        GenericArray<LetterGraph.ContactFolder>? folders = null;
        Error? err = null;
        SourceFunc resume = load_account_books.callback;
        new Thread<void*> ("letter-contact-folders", () => {
            try {
                var token = IdentityOAuth.ensure_microsoft_graph_access_sync (ident);
                var client = new LetterGraph.Client (token);
                folders = client.list_contact_folders_sync (null);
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
        if (!this.alive || generation != this.books_generation)
            return;
        if (err != null)
            warning ("Contact folders “%s”: %s", account.email ?? account.display_name, err.message);

        add_book_row (new BookRef () {
            account = account,
            folder_id = "",
            name = _("Contacts"),
        });
        if (folders != null) {
            for (uint i = 0; i < folders.length; i++) {
                add_book_row (new BookRef () {
                    account = account,
                    folder_id = folders[i].id,
                    name = folders[i].display_name,
                });
            }
        }
        if (!IdentityOAuth.microsoft_personal (ident))
            add_book_row (new BookRef () {
                account = account,
                folder_id = "gal",
                gal = true,
                name = _("Global Address List"),
            });
    }

    /* Google: the account's CardDAV books, My Contacts first. Read only
     * for now. When the list cannot be read, My Contacts is still offered
     * so a cached copy shows. */
    private async void load_google_books (Account account, IdentityAccount ident, uint generation) {
        var email = (ident.email ?? "").length > 0 ? ident.email : (account.email ?? "");
        GenericArray<LetterGoogle.ContactBook>? found = null;
        Error? err = null;
        SourceFunc resume = load_google_books.callback;
        new Thread<void*> ("letter-google-books", () => {
            try {
                var token = IdentityOAuth.ensure_access_token_sync (ident);
                found = new LetterGoogle.Contacts (token).list_books_sync (email, null);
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
        if (!this.alive || generation != this.books_generation)
            return;
        if (err != null)
            warning ("Google address books “%s”: %s", email, err.message);
        if (found == null || found.length == 0) {
            found = new GenericArray<LetterGoogle.ContactBook> ();
            found.add (new LetterGoogle.ContactBook () {
                href = "/carddav/v1/principals/%s/lists/default/".printf (Uri.escape_string (email, "@", false)),
                is_default = true,
            });
        }
        for (uint i = 0; i < found.length; i++) {
            var name = found[i].name;
            if (found[i].is_default || name.length == 0)
                name = _("Contacts");
            add_book_row (new BookRef () {
                account = account,
                folder_id = found[i].href,
                google = true,
                name = name,
            });
        }
    }

    private BookRef book_from_local (LocalBook local) {
        return new BookRef () {
            local = true,
            local_id = local.id,
            name = local.name,
            color = local.color,
            folder_id = local.id,
            people = local.people,
        };
    }

    private void add_book_row (BookRef book) {
        this.books.add (book);
        var icon_name = book.gal
            ? Utils.icon ("office-building-symbolic")
            : contacts_icon ("contact-book", "x-office-address-book-symbolic");
        var icon = new Gtk.Image.from_icon_name (icon_name) {
            pixel_size = 16,
        };
        book.icon = icon;
        var label = new Gtk.Label (book.name) {
            xalign = 0,
            ellipsize = Pango.EllipsizeMode.END,
            hexpand = true,
        };
        book.label = label;
        var star = new Gtk.Button.from_icon_name (Utils.icon ("starred-symbolic")) {
            valign = Gtk.Align.CENTER,
            tooltip_text = _("Set as preferred"),
            can_focus = false,
        };
        star.add_css_class ("flat");
        star.add_css_class ("contact-book-star");
        var star_icon = star.child as Gtk.Image;
        if (star_icon != null)
            star_icon.pixel_size = 14;
        star.clicked.connect (() => set_preferred (book));
        book.star = read_only (book) ? null : star;
        paint_star (book);
        var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8) {
            margin_top = 4,
            margin_bottom = 4,
            margin_start = 28,
            margin_end = 6,
        };
        box.append (icon);
        box.append (label);
        if (!read_only (book))
            box.append (star);
        var row = new Gtk.ListBoxRow () {
            child = box,
            activatable = false,
            selectable = true,
            visible = book.local ? this.local_expanded : section_expanded (book.account),
        };
        row.add_css_class ("contact-book-row");
        row.set_data ("book", book);
        var click = new Gtk.GestureClick ();
        click.button = 3;
        click.pressed.connect ((n_press, x, y) => popup_book_menu (book, row, x, y));
        row.add_controller (click);

        if (book.local) {
            insert_row_after (row, this.local_tail ?? this.local_header);
            this.local_tail = row;
        } else {
            var section = section_for (book.account);
            if (section != null) {
                insert_row_after (row, section.tail);
                section.tail = row;
            } else
                insert_row_after (row, this.favorites_row);
        }
        paint_book_colors ();
    }

    private void insert_row_after (Gtk.Widget row, Gtk.Widget? after) {
        if (after == null) {
            this.books_list.append (row);
            return;
        }
        int index = 0;
        for (var child = this.books_list.get_first_child (); child != null; child = child.get_next_sibling ()) {
            if (child == after) {
                this.books_list.insert (row, index + 1);
                return;
            }
            index++;
        }
        this.books_list.append (row);
    }

    private bool section_expanded (Account? account) {
        if (account == null)
            return true;
        var section = section_for (account);
        return section == null || section.expanded;
    }

    private AccountSection? section_for (Account? account) {
        if (account == null)
            return null;
        for (uint i = 0; i < this.sections.length; i++) {
            if (accounts_same (this.sections[i].account, account))
                return this.sections[i];
        }
        return null;
    }

    private void on_book_selected (Gtk.ListBoxRow? row) {
        if (!this.selecting_book)
            this.opening_preferred = false;
        if (row == null)
            return;
        var book = row.get_data<BookRef> ("book");
        if (book == null)
            return;
        this.active_book = book;
        this.showing_favorites = book.favorites;
        if (book.favorites || book.category) {
            this.heading.title = book.name;
            present_people ();
            return;
        }
        open_book.begin (book);
    }

    private async void open_book (BookRef book) {
        var generation = ++this.people_generation;
        this.people_cancellable?.cancel ();
        this.active_book = book;
        this.showing_favorites = false;
        this.heading.title = book.name;
        if (book.people != null) {
            present_people ();
            return;
        }
        this.column_header.visible = false;
        this.list_stack.visible_child_name = "loading";
        var ok = yield fetch_people (book);
        if (!this.alive || generation != this.people_generation)
            return;
        if (!ok) {
            show_error ();
            return;
        }
        present_people ();
    }

    /* Cache first: a book read before shows at once from disk (offline
     * too) and is refreshed from Microsoft behind it. */
    private async bool fetch_people (BookRef book) {
        if (book.people != null)
            return true;
        if (book.local || book.account == null)
            return false;
        var cached = cached_people (book);
        if (cached != null) {
            book.people = cached;
            settle_people (book, book.people);
            refresh_category_rows ();
            refresh_book.begin (book);
            return true;
        }
        var parsed = yield read_book (book);
        if (!this.alive || parsed == null)
            return false;
        book.people = parsed;
        settle_people (book, book.people);
        save_people_cache ();
        refresh_category_rows ();
        sync_photos.begin (book);
        return true;
    }

    /* One read of a book from Microsoft; null when it failed. */
    private async GenericArray<LetterGraph.BookContact>? read_book (BookRef book) {
        var ident = identity_for (book.account);
        if (ident == null)
            return null;
        var folder_id = book.folder_id;
        var gal = book.gal;
        var google = book.google;
        var photos = new HashTable<string, Bytes> (str_hash, str_equal);
        GenericArray<LetterGraph.BookContact>? parsed = null;
        Error? err = null;
        SourceFunc resume = read_book.callback;
        new Thread<void*> ("letter-contacts", () => {
            try {
                if (google) {
                    var google_token = IdentityOAuth.ensure_access_token_sync (ident);
                    parsed = new LetterGoogle.Contacts (google_token).list_contacts_sync (folder_id, photos, null);
                    Idle.add (() => {
                        resume ();
                        return Source.REMOVE;
                    });
                    return null;
                }
                var token = IdentityOAuth.ensure_microsoft_graph_access_sync (ident);
                var client = new LetterGraph.Client (token);
                parsed = gal
                    ? client.list_gal_contacts_sync (null)
                    : client.list_book_contacts_sync (folder_id, null);
            } catch (Error e) {
                if (!(e is IOError.CANCELLED))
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
            return null;
        if (err != null) {
            warning ("Contacts “%s”: %s", book.name, err.message);
            if (gal && err.message.contains ("403")) {
                if (!this.told_no_gal) {
                    this.told_no_gal = true;
                    toast (_("This account has no organization directory."));
                }
                return new GenericArray<LetterGraph.BookContact> ();
            }
            return null;
        }
        if (google && parsed != null)
            book.google_photos = photos;
        return parsed ?? new GenericArray<LetterGraph.BookContact> ();
    }

    /* Waiting changes on top, then what only Letter keeps (photos, extra
     * fields). */
    private void settle_people (BookRef book, GenericArray<LetterGraph.BookContact> people) {
        overlay_pending (book, people);
        for (uint i = 0; i < people.length && book.google; i++)
            apply_kept_tags (people[i]);
        for (uint i = 0; i < people.length; i++) {
            apply_known_photo (people[i]);
            apply_known_fields (people[i]);
        }
    }

    /* Read a loaded book again; apply what changed on the server. */
    private async void refresh_book (BookRef book) {
        if (book.local || book.account == null || book.refreshing)
            return;
        book.refreshing = true;
        var fresh = yield read_book (book);
        book.refreshing = false;
        if (!this.alive || fresh == null || book.people == null)
            return;
        settle_people (book, fresh);
        if (people_signature (fresh) == people_signature (book.people)) {
            sync_photos.begin (book);
            return;
        }
        var account_id = book.account.source_uid ?? book.account.uid;
        /* Favorites keep their own copy: follow the server, and let go of
         * contacts deleted there. */
        var known = new HashTable<string, LetterGraph.BookContact> (str_hash, str_equal);
        for (uint i = 0; i < fresh.length; i++)
            known.set (fresh[i].id, fresh[i]);
        for (uint i = 0; i < book.people.length; i++) {
            var old = book.people[i];
            var fav = find_fav (account_id, old.id);
            if (fav == null)
                continue;
            var now = known.get (old.id);
            if (now != null)
                copy_into (fav.person, now);
            else if (!book.gal)
                drop_favorite (account_id, old.id);
        }
        book.people = fresh;
        save_favorites ();
        save_people_cache ();
        refresh_favorites_row ();
        refresh_category_rows ();
        if (this.active_book == book || this.showing_favorites
            || (this.active_book != null && this.active_book.category))
            present_people ();
        sync_photos.begin (book);
    }

    /* ---------- Outlook pictures ---------- */

    private static string remote_photos_path () {
        return Path.build_filename (Environment.get_user_data_dir (), "letter", "contact-photos-remote.json");
    }

    private void load_remote_photos () {
        if (this.remote_photos != null)
            return;
        this.remote_photos = new HashTable<string, RemotePhoto> (str_hash, str_equal);
        try {
            var parser = new Json.Parser ();
            parser.load_from_file (remote_photos_path ());
            var root = parser.get_root ();
            if (root == null || root.get_node_type () != Json.NodeType.OBJECT)
                return;
            var o = root.get_object ();
            foreach (var id in o.get_members ()) {
                var item = o.get_object_member (id);
                this.remote_photos.set (id, new RemotePhoto () {
                    at = item.has_member ("at") ? item.get_int_member ("at") : 0,
                    name = json_string (item, "name"),
                    hash = json_string (item, "hash"),
                });
            }
        } catch (Error e) {
            /* Never asked yet. */
        }
    }

    private void save_remote_photos () {
        var root = new Json.Object ();
        this.remote_photos.foreach ((id, item) => {
            var o = new Json.Object ();
            o.set_int_member ("at", item.at);
            o.set_string_member ("name", item.name);
            if (item.hash.length > 0)
                o.set_string_member ("hash", item.hash);
            root.set_object_member (id, o);
        });
        write_json (remote_photos_path (), root);
    }

    /* Outlook's contact pictures, kept on disk as the ones chosen here. A
     * picture chosen in Letter wins: Outlook's never replaces it. */
    private async void sync_photos (BookRef book) {
        if (book.gal || book.local || book.account == null || book.people == null || book.photo_sync)
            return;
        if (book.google) {
            apply_google_photos (book);
            return;
        }
        var ident = identity_for (book.account);
        if (ident == null)
            return;
        load_remote_photos ();
        var now = get_real_time () / 1000000;
        string[] ids = {};
        for (uint i = 0; i < book.people.length; i++) {
            var person = book.people[i];
            if (person.id.length == 0 || PimJournal.is_pending_id (person.id))
                continue;
            var known = this.remote_photos.get (person.id);
            if (person.photo.length > 0 && (known == null || known.name != person.photo))
                continue;
            if (known != null && now - known.at < PHOTO_RECHECK_S)
                continue;
            ids += person.id;
        }
        if (ids.length == 0)
            return;
        book.photo_sync = true;
        var folder_id = book.folder_id;
        HashTable<string, Bytes>? got = null;
        Error? err = null;
        SourceFunc resume = sync_photos.callback;
        new Thread<void*> ("letter-contact-photos", () => {
            try {
                var token = IdentityOAuth.ensure_microsoft_graph_access_sync (ident);
                var client = new LetterGraph.Client (token);
                got = client.fetch_contact_photos_sync (folder_id, ids, null);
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
        book.photo_sync = false;
        if (!this.alive)
            return;
        if (err != null) {
            debug ("Contact pictures: %s", err.message);
            return;
        }
        var changed = false;
        got.foreach ((id, bytes) => {
            var known = this.remote_photos.get (id);
            var old_name = known != null ? known.name : "";
            var name = "";
            if (bytes.get_size () > 0)
                name = store_remote_photo (bytes) ?? "";
            if (old_name.length > 0 && old_name != name) {
                var path = ContactPhotos.file_for (old_name);
                if (path != null)
                    FileUtils.unlink (path);
            }
            this.remote_photos.set (id, new RemotePhoto () { at = now, name = name });
            if (name != old_name && set_photo_everywhere (id, old_name, name))
                changed = true;
        });
        save_remote_photos ();
        if (!changed)
            return;
        save_photos ();
        save_favorites ();
        present_people ();
    }

    /* Google's pictures came with the vCards: store the new or changed
     * ones, forget the ones taken away. A picture chosen in Letter wins. */
    private void apply_google_photos (BookRef book) {
        var got = book.google_photos;
        if (got == null)
            return;
        book.google_photos = null;
        load_remote_photos ();
        var now = get_real_time () / 1000000;
        var changed = false;
        for (uint i = 0; i < book.people.length; i++) {
            var id = book.people[i].id;
            if (id.length == 0)
                continue;
            var known = this.remote_photos.get (id);
            var bytes = got.get (id);
            var hash = bytes != null ? Checksum.compute_for_bytes (ChecksumType.SHA1, bytes) : "";
            if (known == null && bytes == null)
                continue;
            if (known != null && known.hash == hash && (bytes == null || known.name.length > 0))
                continue;
            var old_name = known != null ? known.name : "";
            var name = bytes != null ? (store_remote_photo (bytes) ?? "") : "";
            if (old_name.length > 0 && old_name != name) {
                var path = ContactPhotos.file_for (old_name);
                if (path != null)
                    FileUtils.unlink (path);
            }
            this.remote_photos.set (id, new RemotePhoto () { at = now, name = name, hash = hash });
            if (name != old_name && set_photo_everywhere (id, old_name, name))
                changed = true;
        }
        save_remote_photos ();
        if (!changed)
            return;
        save_photos ();
        save_favorites ();
        present_people ();
    }

    /* Square, at most 256 px: what an avatar needs. */
    private static string? store_remote_photo (Bytes bytes) {
        try {
            var pixbuf = new Gdk.Pixbuf.from_stream (new MemoryInputStream.from_bytes (bytes));
            var side = int.min (pixbuf.width, pixbuf.height);
            if (side <= 0)
                return null;
            var square = new Gdk.Pixbuf.subpixbuf (
                pixbuf, (pixbuf.width - side) / 2, (pixbuf.height - side) / 2, side, side);
            var size = int.min (side, 256);
            var scaled = square.scale_simple (size, size, Gdk.InterpType.BILINEAR);
            return scaled != null ? ContactPhotos.store (scaled) : null;
        } catch (Error e) {
            debug ("Contact picture: %s", e.message);
            return null;
        }
    }

    /* Only where the picture still is Outlook's (or none). */
    private bool set_photo_everywhere (string id, string old_name, string name) {
        var changed = false;
        for (uint b = 0; b < this.books.length; b++) {
            var people = this.books[b].people;
            if (people == null || this.books[b].local)
                continue;
            for (uint i = 0; i < people.length; i++) {
                var person = people[i];
                if (person.id != id || (person.photo.length > 0 && person.photo != old_name))
                    continue;
                person.photo = name;
                remember_photo (person);
                changed = true;
            }
        }
        for (uint i = 0; i < this.fav_items.length; i++) {
            var person = this.fav_items[i].person;
            if (person.id == id && (person.photo.length == 0 || person.photo == old_name)) {
                person.photo = name;
                changed = true;
            }
        }
        return changed;
    }

    private static string people_signature (GenericArray<LetterGraph.BookContact> people) {
        var all = new Json.Array ();
        for (uint i = 0; i < people.length; i++)
            all.add_object_element (contact_to_json (people[i]));
        var node = new Json.Node (Json.NodeType.ARRAY);
        node.set_array (all);
        var generator = new Json.Generator ();
        generator.set_root (node);
        return Checksum.compute_for_string (ChecksumType.SHA1, generator.to_data (null));
    }

    /* ---------- people cache ---------- */

    private static string cache_key (BookRef book) {
        if (book.local || book.account == null || book.favorites || book.category)
            return "";
        var account_id = book.account.source_uid ?? book.account.uid;
        if (book.google)
            return "google:" + account_id + ":" + book.folder_id;
        return book.gal ? "gal:" + account_id : "graph:" + account_id + ":" + book.folder_id;
    }

    private static string people_cache_path () {
        return Path.build_filename (Environment.get_user_data_dir (), "letter", "contacts-cache.json");
    }

    private GenericArray<LetterGraph.BookContact>? cached_people (BookRef book) {
        if (this.people_cache == null) {
            this.people_cache = new Json.Object ();
            try {
                var parser = new Json.Parser ();
                parser.load_from_file (people_cache_path ());
                var root = parser.get_root ();
                if (root != null && root.get_node_type () == Json.NodeType.OBJECT)
                    this.people_cache = root.get_object ();
            } catch (Error e) {
                /* No cache yet. */
            }
        }
        var key = cache_key (book);
        if (key.length == 0 || !this.people_cache.has_member (key))
            return null;
        var node = this.people_cache.get_member (key);
        if (node.get_node_type () != Json.NodeType.ARRAY)
            return null;
        var people = new GenericArray<LetterGraph.BookContact> ();
        foreach (var item in node.get_array ().get_elements ()) {
            if (item.get_node_type () == Json.NodeType.OBJECT)
                people.add (contact_from_json (item.get_object ()));
        }
        return people;
    }

    /* Every Microsoft book read this session, as Letter shows it now
     * (photos live in their own file). */
    private void save_people_cache () {
        if (this.people_cache == null)
            this.people_cache = new Json.Object ();
        var still = new HashTable<string, bool> (str_hash, str_equal);
        for (uint i = 0; i < this.accounts.length; i++)
            still.set (this.accounts[i].source_uid ?? this.accounts[i].uid, true);
        for (uint i = 0; i < this.books.length; i++) {
            var book = this.books[i];
            var key = cache_key (book);
            if (key.length == 0 || book.people == null)
                continue;
            var list = new Json.Array ();
            for (uint p = 0; p < book.people.length; p++) {
                var o = contact_to_json (book.people[p]);
                o.remove_member ("photo");
                list.add_object_element (o);
            }
            this.people_cache.set_array_member (key, list);
        }
        /* Accounts removed from Letter take their contacts with them. */
        foreach (var key in this.people_cache.get_members ()) {
            var parts = key.split (":");
            if (parts.length < 2 || !still.contains (parts[1]))
                this.people_cache.remove_member (key);
        }
        write_json (people_cache_path (), this.people_cache);
    }

    /**
     * Contacts turned off for this account in Letter: its address books
     * leave Letter's copy, with the changes still waiting for its server.
     * Call after set_accounts no longer lists it.
     */
    public void forget_account (string account_id) {
        if (this.people_cache == null) {
            this.people_cache = new Json.Object ();
            try {
                var parser = new Json.Parser ();
                parser.load_from_file (people_cache_path ());
                var root = parser.get_root ();
                if (root != null && root.get_node_type () == Json.NodeType.OBJECT)
                    this.people_cache = root.get_object ();
            } catch (Error e) {
                /* No cache yet. */
            }
        }
        foreach (var key in this.people_cache.get_members ()) {
            var parts = key.split (":");
            if (parts.length >= 2 && parts[1] == account_id)
                this.people_cache.remove_member (key);
        }
        write_json (people_cache_path (), this.people_cache);
        journal ().drop_account (account_id);
    }

    private void present_people () {
        var source = current_people ();
        if (source == null)
            return;

        var query = this.search_field.text.strip ().down ();
        this.rebuilding = true;
        this.lines = new GenericArray<ContactLine> ();
        while (this.people_list.get_row_at_index (0) != null)
            this.people_list.remove (this.people_list.get_row_at_index (0));
        rebuild_column_header ();

        /* Alphabetical, as names are read. */
        source.sort_with_data ((a, b) => sort_name (a.person).collate (sort_name (b.person)));
        uint shown = 0;
        Gtk.ListBoxRow? restore = null;
        for (uint i = 0; i < source.length; i++) {
            var item = source[i];
            if (!person_matches (item.person, query))
                continue;
            var line = person_row (item);
            this.lines.add (line);
            this.people_list.append (line.row);
            if (item.person.id.length > 0 && item.person.id == this.selected_contact_id)
                restore = line.row;
            shown++;
        }
        this.rebuilding = false;

        this.heading.subtitle = ngettext ("%u contact", "%u contacts", shown).printf (shown);
        if (shown == 0) {
            this.column_header.visible = false;
            this.empty_page.title = query.length > 0
                ? _("No matching contacts")
                : (this.active_book != null && this.active_book.category
                    ? _("No contacts with this category")
                    : (this.showing_favorites
                        ? _("No favorite contacts yet")
                        : _("No contacts in this address book")));
            this.list_stack.visible_child_name = "empty";
            return;
        }
        this.column_header.visible = true;
        this.list_stack.visible_child_name = "list";
        if (restore != null)
            this.people_list.select_row (restore);
        else
            paint_all_actions ();
    }

    private GenericArray<ContactLine>? current_people () {
        var list = new GenericArray<ContactLine> ();
        if (this.showing_favorites) {
            for (uint i = 0; i < this.fav_items.length; i++) {
                var item = this.fav_items[i];
                BookRef? book = null;
                if (item.account_id.has_prefix (LOCAL_ACCOUNT_PREFIX))
                    book = book_by_local_id (item.account_id.substring (LOCAL_ACCOUNT_PREFIX.length));
                list.add (new ContactLine () {
                    account = account_by_id (item.account_id),
                    account_id = item.account_id,
                    book = book,
                    person = item.person,
                });
            }
            return list;
        }
        if (this.active_book != null && this.active_book.category) {
            var tag = this.active_book.tag;
            for (uint i = 0; i < this.books.length; i++) {
                var book = this.books[i];
                if (book.people == null)
                    continue;
                var account_id = book.local
                    ? LOCAL_ACCOUNT_PREFIX + book.local_id
                    : (book.account != null
                        ? (book.account.source_uid ?? book.account.uid)
                        : "");
                for (uint p = 0; p < book.people.length; p++) {
                    if (!person_has_tag (book.people[p], tag))
                        continue;
                    list.add (new ContactLine () {
                        account = book.account,
                        account_id = account_id,
                        book = book,
                        person = book.people[p],
                    });
                }
            }
            return list;
        }
        if (this.active_book == null || this.active_book.people == null)
            return null;
        if (this.active_book.local) {
            var account_id = LOCAL_ACCOUNT_PREFIX + this.active_book.local_id;
            for (uint i = 0; i < this.active_book.people.length; i++) {
                list.add (new ContactLine () {
                    account_id = account_id,
                    book = this.active_book,
                    person = this.active_book.people[i],
                });
            }
            return list;
        }
        if (this.active_book.account == null)
            return null;
        var graph_id = this.active_book.account.source_uid ?? this.active_book.account.uid;
        for (uint i = 0; i < this.active_book.people.length; i++) {
            list.add (new ContactLine () {
                account = this.active_book.account,
                account_id = graph_id,
                book = this.active_book,
                person = this.active_book.people[i],
            });
        }
        return list;
    }

    private void show_error () {
        this.heading.subtitle = "";
        this.column_header.visible = false;
        this.list_stack.visible_child_name = "error";
    }

    private void rebuild_column_header () {
        while (this.column_header.get_first_child () != null)
            this.column_header.remove (this.column_header.get_first_child ());
        var glyph = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) {
            width_request = 32,
        };
        var columns = people_columns ();
        attach_people_columns (
            columns,
            column_label (_("Name")),
            column_label (_("Details")),
            column_label (_("Company")),
            column_label (_("Categories"))
        );
        this.column_header.append (glyph);
        this.column_header.append (columns);
    }

    private static Gtk.Grid people_columns () {
        return new Gtk.Grid () {
            column_homogeneous = true,
            column_spacing = 12,
            hexpand = true,
        };
    }

    /* 20 equal tracks: 7/20 name, 6/20 details, 4/20 company, 3/20 categories. */
    private static void attach_people_columns (
        Gtk.Grid grid,
        Gtk.Widget name,
        Gtk.Widget details,
        Gtk.Widget company,
        Gtk.Widget categories
    ) {
        name.hexpand = true;
        details.hexpand = true;
        company.hexpand = true;
        categories.hexpand = true;
        name.valign = Gtk.Align.CENTER;
        details.valign = Gtk.Align.CENTER;
        company.valign = Gtk.Align.CENTER;
        categories.valign = Gtk.Align.CENTER;
        grid.attach (name, 0, 0, 7, 1);
        grid.attach (details, 7, 0, 6, 1);
        grid.attach (company, 13, 0, 4, 1);
        grid.attach (categories, 17, 0, 3, 1);
    }

    private static Gtk.Label column_label (string text) {
        var label = new Gtk.Label (text.up ()) {
            xalign = 0,
            hexpand = true,
            ellipsize = Pango.EllipsizeMode.END,
        };
        label.add_css_class ("contacts-column");
        return label;
    }

    private ContactLine person_row (ContactLine seed) {
        var person = seed.person;
        var name_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
            hexpand = true,
            valign = Gtk.Align.CENTER,
        };
        var name = new Gtk.Label (person.name) {
            xalign = 0,
            hexpand = true,
            ellipsize = Pango.EllipsizeMode.END,
        };
        name.add_css_class ("contacts-person-name");
        name_box.append (name);
        if (person.job_title.length > 0) {
            var job = new Gtk.Label (person.job_title) {
                xalign = 0,
                ellipsize = Pango.EllipsizeMode.END,
            };
            job.add_css_class ("dim-label");
            job.add_css_class ("caption");
            name_box.append (job);
        }

        var card_button = icon_button (contacts_icon ("id-card", "user-info-symbolic"), _("Contact card"));
        var heart_button = icon_button (contacts_icon ("heart", "starred-symbolic"), _("Favorite contacts"));
        var name_cell = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4) {
            hexpand = true,
            valign = Gtk.Align.CENTER,
        };
        name_cell.append (name_box);
        name_cell.append (card_button);
        name_cell.append (heart_button);

        var detail = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
            hexpand = true,
            valign = Gtk.Align.CENTER,
        };
        if (person.email.length > 0)
            detail.append (channel_line (person, "email", person.email, false));
        if (person.phone.length > 0)
            detail.append (channel_line (person, "phone", person.phone, true));
        var send_button = icon_button (Utils.icon ("mail-send-symbolic"), _("New Message"));
        var detail_cell = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4) {
            hexpand = true,
            valign = Gtk.Align.CENTER,
        };
        detail_cell.append (detail);
        detail_cell.append (send_button);

        var company = new Gtk.Label (person.company) {
            xalign = 0,
            ellipsize = Pango.EllipsizeMode.END,
            hexpand = true,
            valign = Gtk.Align.CENTER,
        };
        var columns = people_columns ();
        attach_people_columns (columns, name_cell, detail_cell, company, category_badges (person));

        var glyph = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0) {
            width_request = 32,
            valign = Gtk.Align.CENTER,
        };
        var avatar = new Adw.Avatar (32, "", true);
        ContactPhotos.paint (avatar, person.name.length > 0 ? person.name : person.email, person.photo);
        glyph.append (avatar);

        var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 12) {
            margin_top = 6,
            margin_bottom = 6,
            margin_start = 12,
            margin_end = 16,
        };
        box.append (glyph);
        box.append (columns);

        var row = new Gtk.ListBoxRow () {
            child = box,
            activatable = true,
        };
        var line = new ContactLine () {
            account = seed.account,
            account_id = seed.account_id,
            book = seed.book,
            person = person,
            row = row,
            card_button = card_button,
            heart_button = heart_button,
            send_button = send_button,
        };
        row.set_data ("line", line);
        var menu_click = new Gtk.GestureClick ();
        menu_click.button = 3;
        menu_click.pressed.connect ((n_press, x, y) => {
            if (!row_is_selected (row)) {
                this.people_list.unselect_all ();
                this.people_list.select_row (row);
            }
            popup_person_menu (row, x, y);
        });
        row.add_controller (menu_click);
        card_button.clicked.connect (() => open_card (line.person, line));
        heart_button.clicked.connect (() => toggle_favorite (line));
        send_button.clicked.connect (() => {
            if (usable_email (line.person.email))
                compose_to (line.person.name, line.person.email);
        });
        paint_actions (line, false);
        if (seed.account != null && is_unsynced (seed.account, person)) {
            name_box.add_css_class ("calendar-unsynced");
            name_box.tooltip_text = google_account (seed.account)
                ? _("Not sent to Google yet") : _("Not sent to Microsoft yet");
        }
        return line;
    }

    private static string sort_name (LetterGraph.BookContact person) {
        var name = person.name.strip ();
        return (name.length > 0 ? name : person.email.strip ()).casefold ();
    }

    private static string initial_of (Gtk.ListBoxRow row) {
        var line = row.get_data<ContactLine> ("line");
        if (line == null)
            return "";
        var name = sort_name (line.person);
        if (name.length == 0)
            return "#";
        var first = name.get_char (0);
        /* Accents fold into their letter: É with E. */
        var plain = first.to_string ().normalize (-1, NormalizeMode.NFD).get_char (0);
        return plain.isalpha () ? plain.toupper ().to_string () : "#";
    }

    /* The main address or number, and "+N more" when Outlook keeps others:
     * a link opening them all, as the calendar's "+N" opens a day. */
    private Gtk.Widget channel_line (LetterGraph.BookContact person, string kind, string main, bool dim) {
        var label = new Gtk.Label (main) {
            xalign = 0,
            ellipsize = Pango.EllipsizeMode.END,
        };
        if (dim)
            label.add_css_class ("dim-label");
        var all = new GenericArray<string> ();
        all.add (main);
        for (uint i = 0; i < person.details.length; i++) {
            var detail = person.details[i];
            if (detail.label == kind && detail.value.strip ().length > 0)
                all.add (detail.value.strip ());
        }
        if (all.length < 2) {
            label.hexpand = true;
            return label;
        }
        var line = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 2) {
            hexpand = true,
        };
        line.append (label);
        var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
            margin_top = 4,
            margin_bottom = 4,
        };
        var list = new Gtk.Popover () { child = box };
        var email = kind == "email";
        for (uint i = 0; i < all.length; i++) {
            var value = all[i];
            var item = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            item.append (new Gtk.Image.from_icon_name (Utils.icon (email ? "mail-send-symbolic" : "edit-copy-symbolic")));
            item.append (new Gtk.Label (value) { xalign = 0, hexpand = true });
            var button = new Gtk.Button () {
                child = item,
                tooltip_text = email ? _("New Message") : _("Copy"),
            };
            button.add_css_class ("flat");
            button.add_css_class ("contacts-channel-item");
            button.clicked.connect (() => {
                list.popdown ();
                if (email) {
                    if (usable_email (value))
                        compose_to (person.name, value);
                } else {
                    get_clipboard ().set_text (value);
                    toast (_("Number copied"));
                }
            });
            box.append (button);
        }
        var rest = all.length - 1;
        var more = new Gtk.MenuButton () {
            child = new Gtk.Label (ngettext ("%u more", "%u more", rest).printf (rest)),
            popover = list,
            valign = Gtk.Align.CENTER,
            tooltip_text = email ? _("All email addresses") : _("All phone numbers"),
        };
        more.add_css_class ("calendar-month-more");
        more.cursor = new Gdk.Cursor.from_name ("pointer", null);
        line.append (more);
        return line;
    }

    private void on_person_selected (Gtk.ListBoxRow? row) {
        if (this.rebuilding)
            return;
        ContactLine? line = null;
        if (row != null)
            line = row.get_data<ContactLine> ("line");
        this.selected_contact_id = line != null ? line.person.id : "";
        paint_all_actions ();
    }

    private void paint_all_actions () {
        var chosen = selected_lines ();
        var only = chosen.length == 1 ? chosen[0] : null;
        for (uint i = 0; i < this.lines.length; i++)
            paint_actions (this.lines[i], this.lines[i] == only);
    }

    private void paint_actions (ContactLine line, bool selected) {
        var fav = find_fav (line.account_id, line.person.id) != null;
        line.card_button.opacity = selected ? 1 : 0;
        line.card_button.sensitive = selected;
        line.heart_button.opacity = (selected || fav) ? 1 : 0;
        line.heart_button.sensitive = selected || fav;
        if (fav)
            line.heart_button.add_css_class ("contact-heart-on");
        else
            line.heart_button.remove_css_class ("contact-heart-on");
        var send = selected && usable_email (line.person.email);
        line.send_button.opacity = send ? 1 : 0;
        line.send_button.sensitive = send;
    }

    private void toggle_favorite (ContactLine line) {
        if (line.person.id.length == 0 || line.account_id.length == 0)
            return;
        var existing = find_fav (line.account_id, line.person.id);
        if (existing != null) {
            for (uint i = 0; i < this.fav_items.length; i++) {
                if (this.fav_items[i] == existing) {
                    this.fav_items.remove_index (i);
                    break;
                }
            }
        } else {
            this.fav_items.add (new FavItem () {
                account_id = line.account_id,
                person = copy_contact (line.person),
            });
            this.fav_items.sort_with_data ((a, b) => a.person.name.collate (b.person.name));
        }
        save_favorites ();
        refresh_favorites_row ();
        if (this.showing_favorites)
            present_people ();
        else
            paint_all_actions ();
    }

    /* A new contact goes to `into` when given (a book's menu), else to the
     * preferred book. */
    private void open_card (LetterGraph.BookContact? person, ContactLine? line, BookRef? into = null) {
        BookRef? book = null;
        if (person != null && line != null && (line.book != null || stored_book (line) != null))
            book = stored_book (line) ?? line.book;
        else if (person == null && into != null && is_stored_book (into)) {
            book = into;
            select_book (book);
        } else if (person == null) {
            book = find_preferred ();
            if (book == null || !is_stored_book (book)) {
                if (this.active_book != null && is_stored_book (this.active_book))
                    book = this.active_book;
                else
                    book = first_stored_book ();
            }
            if (book != null)
                select_book (book);
        } else if (this.active_book != null && is_stored_book (this.active_book))
            book = this.active_book;
        if (book != null && read_only (book) && person != null) {
            var directory = new ContactCard (
                person,
                new GenericArray<ContactDestination> (),
                "",
                gather_tags (),
                true
            );
            var root = get_root () as Gtk.Widget;
            if (root != null)
                directory.present (root);
            return;
        }
        if (book == null || !is_stored_book (book)) {
            toast (_("Choose an address book first"));
            return;
        }
        var choices = new GenericArray<ContactDestination> ();
        for (uint i = 0; i < this.books.length; i++) {
            var candidate = this.books[i];
            if (!is_stored_book (candidate))
                continue;
            var key = book_key (candidate);
            if (key.length == 0)
                continue;
            choices.add (new ContactDestination () {
                key = key,
                title = destination_title (candidate),
            });
        }
        var card = new ContactCard (person, choices, book_key (book), gather_tags ());
        card.delete_requested.connect (() => {
            if (line == null)
                return;
            var lines = new GenericArray<ContactLine> ();
            lines.add (line);
            delete_people.begin (lines, (obj, res) => {
                if (delete_people.end (res))
                    card.close ();
            });
        });
        card.submitted.connect ((draft) => {
            var dest = book_for_key (card.destination_key) ?? book;
            var same = book_key (dest) == book_key (book);
            BookRef? drop_book = null;
            string drop_id = "";
            if (!same && book.local && person != null && person.id.length > 0) {
                drop_book = book;
                drop_id = person.id;
            }
            if (!same)
                draft.id = "";
            card.set_busy (true);
            if (dest.local) {
                save_local_contact (dest, draft, same ? person : null, card);
                if (drop_book != null) {
                    remove_local_person (drop_book, drop_id);
                    if (this.active_book == drop_book)
                        present_people ();
                }
            } else if (dest.account != null) {
                save_contact.begin (
                    dest.account, dest.folder_id, draft, same ? person : null, card,
                    drop_book, drop_id
                );
            } else {
                card.set_busy (false);
                toast (_("Choose an address book first"));
            }
        });
        var root = get_root () as Gtk.Widget;
        if (root != null)
            card.present (root);
    }

    private string destination_title (BookRef book) {
        if (book.local)
            return "%s — %s".printf (_("Local address book"), book.name);
        var account = book.account;
        var who = "";
        if (account != null) {
            who = (account.display_name != null && account.display_name.length > 0)
                ? account.display_name
                : (account.email ?? "");
        }
        if (who.length == 0)
            return book.name;
        return "%s — %s".printf (who, book.name);
    }

    private BookRef? book_for_key (string key) {
        if (key.length == 0)
            return null;
        for (uint i = 0; i < this.books.length; i++) {
            if (book_key (this.books[i]) == key)
                return this.books[i];
        }
        return null;
    }

    private void remove_local_person (BookRef book, string id) {
        var local = find_local (book.local_id);
        if (local == null || id.length == 0)
            return;
        for (uint i = 0; i < local.people.length; i++) {
            if (local.people[i].id != id)
                continue;
            local.people.remove_index (i);
            break;
        }
        book.people = local.people;
        save_local_books ();
    }

    private void save_local_contact (
        BookRef book,
        LetterGraph.BookContact draft,
        LetterGraph.BookContact? original,
        ContactCard card
    ) {
        if (book.people == null)
            book.people = new GenericArray<LetterGraph.BookContact> ();
        var local = find_local (book.local_id);
        if (local != null)
            book.people = local.people;
        if (original == null || original.id.length == 0) {
            var created = copy_contact (draft);
            if (created.id.length == 0)
                created.id = Uuid.string_random ();
            book.people.add (created);
            book.people.sort_with_data ((a, b) => a.name.collate (b.name));
            this.selected_contact_id = created.id;
            remember_photo (created);
        } else {
            LetterGraph.BookContact? stored = null;
            for (uint i = 0; i < book.people.length; i++) {
                if (book.people[i].id == original.id) {
                    stored = book.people[i];
                    break;
                }
            }
            if (stored != null)
                copy_into (stored, draft);
            copy_into (original, draft);
            var fav = find_fav (LOCAL_ACCOUNT_PREFIX + book.local_id, original.id);
            if (fav != null)
                copy_into (fav.person, draft);
            this.selected_contact_id = original.id;
            remember_photo (original);
        }
        save_local_books ();
        save_photos ();
        save_favorites ();
        refresh_category_rows ();
        card.set_busy (false);
        card.close ();
        if (this.active_book == book || this.showing_favorites
            || (this.active_book != null && this.active_book.category))
            present_people ();
    }

    /* Saving never waits for the network: the contact changes in Letter
     * now and reaches Microsoft from the journal. */
    private async void save_contact (
        Account account,
        string folder_id,
        LetterGraph.BookContact draft,
        LetterGraph.BookContact? original,
        ContactCard card,
        BookRef? drop_book = null,
        string drop_id = ""
    ) {
        var account_id = account.source_uid ?? account.uid;
        var saved = copy_contact (draft);
        if (original != null && original.id.length > 0)
            saved.id = original.id;
        else
            saved.id = PimJournal.new_pending_id ();
        queue_contact_upsert (account_id, folder_id, saved, photo_to_send (saved, original));
        if (google_account (account))
            remember_tags (saved);
        apply_saved (account, folder_id, saved, original);
        remember_photo (saved);
        remember_custom_fields (saved);
        save_photos ();
        refresh_category_rows ();
        if (drop_book != null && drop_id.length > 0) {
            remove_local_person (drop_book, drop_id);
            if (this.active_book == drop_book)
                present_people ();
        }
        save_people_cache ();
        card.set_busy (false);
        card.close ();
        present_people ();
        schedule_flush ();
    }

    private void queue_contact_upsert (string account_id, string folder_id, LetterGraph.BookContact person,
                                       string upload = "") {
        var body = contact_to_json (person);
        /* The picture travels apart, and only when it is a new photo. */
        body.remove_member ("photo");
        var fields = new Json.Object ();
        fields.set_object_member ("contact", body);
        if (upload.length > 0)
            fields.set_string_member (PHOTO_UPLOAD, upload);
        journal ().enqueue_upsert ("contact", account_id, folder_id, person.id, fields);
    }

    /* ---------- pending changes ---------- */

    private PimJournal journal () {
        if (this.pending == null) {
            this.pending = new PimJournal (
                Path.build_filename (Environment.get_user_data_dir (), "letter", "contacts-pending.json"));
            this.pending.load ();
        }
        return this.pending;
    }

    /* Timer, F5, startup: send what waits, then read back every book
     * already shown this session, so server-side edits arrive. */
    public void flush_pending_changes () {
        sync_now.begin ();
    }

    private async void sync_now () {
        journal ().wake ();
        yield flush_pending ();
        for (uint i = 0; i < this.books.length && this.alive; i++) {
            var book = this.books[i];
            if (book.people != null && !book.local && !book.favorites && !book.category && !book.gal)
                yield refresh_book (book);
        }
    }

    private void schedule_flush () {
        if (this.flush_timer != 0)
            Source.remove (this.flush_timer);
        this.flush_timer = Timeout.add_seconds (3, () => {
            this.flush_timer = 0;
            flush_pending.begin ();
            return Source.REMOVE;
        });
    }

    private async void flush_pending () {
        if (this.flushing)
            return;
        this.flushing = true;
        var pending = journal ();
        var refused = 0;
        var refused_google = false;
        var changed = false;
        while (this.alive) {
            var op = pending.next_due (get_monotonic_time ());
            if (op == null)
                break;
            var account = account_by_id (op.account_id);
            var ident = account != null ? identity_for (account) : null;
            if (ident == null) {
                pending.defer (op, "no account", get_monotonic_time ());
                continue;
            }
            pending.begin (op);
            LetterGraph.BookContact? created = null;
            Error? err = null;
            var google = google_account (account);
            SourceFunc resume = flush_pending.callback;
            new Thread<void*> ("letter-contact-push", () => {
                try {
                    if (google) {
                        created = push_google_contact (ident, op);
                        Idle.add (() => {
                            resume ();
                            return Source.REMOVE;
                        });
                        return null;
                    }
                    var token = IdentityOAuth.ensure_microsoft_graph_access_sync (ident);
                    var client = new LetterGraph.Client (token);
                    if (op.action == "delete") {
                        client.delete_book_contact_sync (op.item_id, null);
                    } else {
                        var person = contact_from_json (op.fields.get_object_member ("contact"));
                        person.id = op.is_create ? "" : op.item_id;
                        created = client.save_book_contact_sync (op.container_id, person, null);
                        /* The picture goes after the card. Best effort: a
                         * refused picture never sends the contact twice. */
                        var upload = upload_jpeg (op);
                        var target = op.is_create ? (created != null ? created.id : "") : op.item_id;
                        if (upload != null && target.length > 0) {
                            try {
                                client.set_contact_photo_sync (target, upload, "image/jpeg", null);
                            } catch (Error e) {
                                warning ("Contact picture to Outlook: %s", e.message);
                            }
                        }
                    }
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
            if (err == null) {
                if (op.is_create && created != null && created.id.length > 0) {
                    var old_id = op.item_id;
                    pending.rekey ("contact", op.account_id, old_id, created.id);
                    rekey_person (op.account_id, old_id, created.id);
                }
                /* Sent: the row loses its "not sent yet" grey. */
                changed = true;
                pending.done (op);
                continue;
            }
            var status = http_status (err.message);
            if (op.action == "delete" && status == 404) {
                pending.done (op);
                changed = true;
                continue;
            }
            if (status >= 400 && status < 500 && status != 401 && status != 408 && status != 429) {
                warning ("Contact change refused (%u): %s", status, err.message);
                refused++;
                refused_google = refused_google || google;
                if (op.is_create)
                    drop_person_everywhere (op.account_id, op.item_id);
                pending.done (op);
                changed = true;
                continue;
            }
            debug ("Contact change waits: %s", err.message);
            pending.defer (op, err.message, get_monotonic_time ());
        }
        this.flushing = false;
        if (!this.alive)
            return;
        if (refused > 0)
            toast (refused_google
                ? _("Google refused some contact changes; reopen the address book to see its copy.")
                : _("Microsoft refused some contact changes; reopen the address book to see its copy."));
        if (changed) {
            save_people_cache ();
            present_people ();
        }
    }

    /* Op member naming a picture (in contact-avatars) to send. */
    private const string PHOTO_UPLOAD = "photo_upload";

    /* A photo the user chose (a picture file, not drawn initials or one
     * of Letter's avatars) that the server does not have yet. */
    private static string photo_to_send (LetterGraph.BookContact saved, LetterGraph.BookContact? original) {
        var photo = saved.photo;
        if (photo.length == 0 || photo.has_prefix (ContactPhotos.INITIALS_PREFIX)
            || photo.has_prefix (ContactPhotos.STOCK_PREFIX))
            return "";
        if (original != null && original.photo == photo)
            return "";
        return ContactPhotos.file_for (photo) != null ? photo : "";
    }

    /* The op's picture as a JPEG of at most 512 px (worker thread); null
     * when there is none or it cannot be read. */
    private static Bytes? upload_jpeg (PimOp op) {
        if (!op.fields.has_member (PHOTO_UPLOAD))
            return null;
        var path = ContactPhotos.file_for (op.fields.get_string_member (PHOTO_UPLOAD));
        if (path == null)
            return null;
        try {
            var pixbuf = new Gdk.Pixbuf.from_file (path);
            var side = int.max (pixbuf.width, pixbuf.height);
            if (side > 512)
                pixbuf = pixbuf.scale_simple (pixbuf.width * 512 / side, pixbuf.height * 512 / side,
                    Gdk.InterpType.BILINEAR);
            /* JPEG has no transparency: flatten on white. */
            if (pixbuf.has_alpha)
                pixbuf = pixbuf.composite_color_simple (pixbuf.width, pixbuf.height,
                    Gdk.InterpType.BILINEAR, 255, 256, 0xffffff, 0xffffff);
            uint8[] data;
            pixbuf.save_to_buffer (out data, "jpeg", "quality", "90");
            return new Bytes.take ((owned) data);
        } catch (Error e) {
            warning ("Contact picture: %s", e.message);
            return null;
        }
    }

    /* Runs on a worker thread. A Google change names its book (the
     * CardDAV collection); a new contact comes back with its id. */
    private static LetterGraph.BookContact? push_google_contact (IdentityAccount ident, PimOp op) throws Error {
        if (op.container_id.length == 0)
            throw new IOError.INVALID_ARGUMENT ("Google contact without its address book: HTTP 400 ");
        var client = new LetterGoogle.Contacts (IdentityOAuth.ensure_access_token_sync (ident));
        if (op.action == "delete") {
            client.delete_contact_sync (op.container_id, op.item_id, null);
            return null;
        }
        var person = contact_from_json (op.fields.get_object_member ("contact"));
        if (!op.is_create) {
            client.update_contact_sync (op.container_id, op.item_id, person, upload_jpeg (op), null);
            return null;
        }
        person.id = client.create_contact_sync (op.container_id, person, upload_jpeg (op), null);
        return person;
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

    private bool book_of_account (BookRef book, string account_id) {
        return !book.local && !book.favorites && !book.category && book.account != null
            && (book.account.source_uid ?? book.account.uid) == account_id;
    }

    /* The server gave a contact made in Letter its real id. */
    private void rekey_person (string account_id, string old_id, string new_id) {
        var tags = kept_tags ().get (old_id);
        if (tags != null) {
            kept_tags ().remove (old_id);
            kept_tags ().set (new_id, tags);
            save_kept_tags ();
        }
        for (uint i = 0; i < this.books.length; i++) {
            var book = this.books[i];
            if (!book_of_account (book, account_id) || book.people == null)
                continue;
            for (uint p = 0; p < book.people.length; p++) {
                var person = book.people[p];
                if (person.id != old_id)
                    continue;
                person.id = new_id;
                remember_photo (person);
                remember_custom_fields (person);
                this.photos.remove (old_id);
                if (this.selected_contact_id == old_id)
                    this.selected_contact_id = new_id;
            }
        }
        var fav = find_fav (account_id, old_id);
        if (fav != null) {
            fav.person.id = new_id;
            save_favorites ();
        }
        save_photos ();
    }

    private void drop_person_everywhere (string account_id, string id) {
        for (uint i = 0; i < this.books.length; i++) {
            if (book_of_account (this.books[i], account_id))
                drop_person_from_memory (this.books[i], id);
        }
        drop_favorite (account_id, id);
        save_favorites ();
    }

    /* Contacts just read from Microsoft: lay the changes still waiting on
     * top, so a reload never undoes (or resurrects) what the user did. */
    private void overlay_pending (BookRef book, GenericArray<LetterGraph.BookContact> people) {
        if (book.account == null || book.gal)
            return;
        var account_id = book.account.source_uid ?? book.account.uid;
        var pending = journal ();
        for (uint i = 0; i < pending.length; i++) {
            var op = pending.get_op (i);
            if (op.domain != "contact" || op.account_id != account_id)
                continue;
            int at = -1;
            for (uint p = 0; p < people.length; p++) {
                if (people[p].id == op.item_id) {
                    at = (int) p;
                    break;
                }
            }
            if (op.action == "delete") {
                if (at >= 0)
                    people.remove_index (at);
                continue;
            }
            if (op.container_id != book.folder_id) {
                if (at >= 0)
                    people.remove_index (at);
                continue;
            }
            var person = contact_from_json (op.fields.get_object_member ("contact"));
            person.id = op.item_id;
            if (at >= 0)
                people[at] = person;
            else
                people.add (person);
        }
        people.sort_with_data ((a, b) => a.name.collate (b.name));
    }

    internal bool is_unsynced (Account? account, LetterGraph.BookContact person) {
        if (PimJournal.is_pending_id (person.id))
            return true;
        if (account == null)
            return false;
        return journal ().has_item ("contact", account.source_uid ?? account.uid, person.id);
    }

    private void apply_saved (
        Account account,
        string folder_id,
        LetterGraph.BookContact saved,
        LetterGraph.BookContact? original
    ) {
        BookRef? book = null;
        for (uint i = 0; i < this.books.length; i++) {
            if (this.books[i].favorites || this.books[i].local || this.books[i].account == null)
                continue;
            if (accounts_same (this.books[i].account, account) && this.books[i].folder_id == folder_id) {
                book = this.books[i];
                break;
            }
        }
        if (book == null || book.people == null)
            return;
        if (original != null) {
            copy_into (original, saved);
            var account_id = account.source_uid ?? account.uid;
            var fav = find_fav (account_id, original.id);
            if (fav != null)
                copy_into (fav.person, saved);
        } else {
            book.people.add (saved);
            book.people.sort_with_data ((a, b) => a.name.collate (b.name));
        }
        this.selected_contact_id = saved.id;
        save_favorites ();
    }

    private void popup_local_menu (Gtk.Widget parent, double x, double y) {
        var box = menu_box ();
        var pop = new Gtk.Popover () {
            child = box,
            has_arrow = false,
        };
        var add = menu_button (_("New address book"));
        add.clicked.connect (() => {
            pop.popdown ();
            add_local_book.begin ();
        });
        box.append (add);
        var export = menu_button (_("Export"));
        export.clicked.connect (() => {
            pop.popdown ();
            export_local_account.begin ();
        });
        box.append (export);
        var hide = menu_button (_("Hide"));
        hide.clicked.connect (() => {
            pop.popdown ();
            hide_local_account ();
        });
        box.append (hide);
        place_popover (pop, parent, x, y);
    }

    private void popup_book_menu (BookRef book, Gtk.Widget parent, double x, double y) {
        var box = menu_box ();
        var pop = new Gtk.Popover () {
            child = box,
            has_arrow = false,
        };
        if (!read_only (book)) {
            var prefer = menu_button (_("Set as preferred"));
            prefer.clicked.connect (() => {
                pop.popdown ();
                set_preferred (book);
            });
            box.append (prefer);
        }
        if (is_stored_book (book) && (book.local || book.account != null)) {
            var add = menu_button (_("New contact"));
            add.clicked.connect (() => {
                pop.popdown ();
                open_card (null, null, book);
            });
            box.append (add);
            var import = menu_button (_("Import…"));
            import.clicked.connect (() => {
                pop.popdown ();
                import_into.begin (book);
            });
            box.append (import);
        }
        if (book.local) {
            var rename = menu_button (_("Rename"));
            rename.clicked.connect (() => {
                pop.popdown ();
                rename_local_book.begin (book);
            });
            box.append (rename);
        }
        var export = menu_button (_("Export"));
        export.clicked.connect (() => {
            pop.popdown ();
            export_book.begin (book);
        });
        box.append (export);
        if (book.local) {
            var remove = menu_button (_("Delete"));
            remove.add_css_class ("destructive-action");
            remove.clicked.connect (() => {
                pop.popdown ();
                delete_local_book.begin (book);
            });
            box.append (remove);
            var color = menu_button (_("Color"));
            color.clicked.connect (() => {
                pop.popdown ();
                show_color_palette (book, parent, x, y);
            });
            box.append (color);
        }
        place_popover (pop, parent, x, y);
    }

    private void popup_person_menu (Gtk.ListBoxRow row, double x, double y) {
        var lines = selected_lines ();
        if (lines.length == 0)
            return;
        var stack = new Gtk.Stack () {
            transition_type = Gtk.StackTransitionType.SLIDE_LEFT_RIGHT,
            hhomogeneous = false,
            vhomogeneous = false,
            interpolate_size = true,
            halign = Gtk.Align.START,
            valign = Gtk.Align.START,
        };
        var main_box = menu_box ();
        var pop = new Gtk.Popover () {
            child = stack,
            has_arrow = false,
        };
        var export = menu_button (_("Export vCard"));
        export.clicked.connect (() => {
            pop.popdown ();
            export_vcards.begin (lines);
        });
        main_box.append (export);
        if (editable_lines (lines)) {
            var assign = menu_button (_("Assign category"));
            assign.clicked.connect (() => stack.visible_child_name = "categories");
            main_box.append (assign);
            var remove = menu_button (_("Delete"));
            remove.add_css_class ("destructive-action");
            remove.clicked.connect (() => {
                pop.popdown ();
                delete_people.begin (lines);
            });
            main_box.append (remove);
        }

        var cat_box = menu_box ();
        var back = menu_icon_button (_("Back"), Utils.icon ("go-previous-symbolic"), null);
        back.clicked.connect (() => stack.visible_child_name = "main");
        cat_box.append (back);
        var tags = gather_tags ();
        for (uint i = 0; i < tags.length; i++) {
            var tag_name = tags[i];
            var pick = menu_icon_button (tag_name, "letter-tag-symbolic", "contact-tag-icon");
            pick.clicked.connect (() => {
                pop.popdown ();
                assign_category.begin (lines, tag_name);
            });
            cat_box.append (pick);
        }
        var fresh = new Gtk.Entry () {
            placeholder_text = _("+ New"),
            margin_start = 8,
            margin_end = 8,
            margin_top = 6,
            margin_bottom = 6,
        };
        fresh.activate.connect (() => {
            var name = fresh.text.strip ();
            if (name.length == 0)
                return;
            pop.popdown ();
            assign_category.begin (lines, name);
        });
        cat_box.append (fresh);
        stack.add_named (main_box, "main");
        stack.add_named (cat_box, "categories");
        stack.visible_child_name = "main";
        place_popover (pop, row, x, y);
    }

    private bool editable_lines (GenericArray<ContactLine> lines) {
        for (uint i = 0; i < lines.length; i++) {
            if (!directory_line (lines[i]))
                return true;
        }
        return false;
    }

    /* A contact Letter only shows: from the directory, also when it is
     * listed under Favorites or a category. */
    private bool directory_line (ContactLine line) {
        if (line.book != null && read_only (line.book))
            return true;
        var book = stored_book (line);
        return book != null && read_only (book);
    }

    private bool row_is_selected (Gtk.ListBoxRow row) {
        var found = false;
        this.people_list.selected_foreach ((box, selected) => {
            if (selected == row)
                found = true;
        });
        return found;
    }

    private GenericArray<ContactLine> selected_lines () {
        var list = new GenericArray<ContactLine> ();
        this.people_list.selected_foreach ((box, row) => {
            var line = row.get_data<ContactLine> ("line");
            if (line != null)
                list.add (line);
        });
        return list;
    }

    private static Gtk.Widget category_badges (LetterGraph.BookContact person) {
        var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 4) {
            hexpand = true,
            valign = Gtk.Align.CENTER,
        };
        var total = person.categories.length;
        var shown = 0;
        for (uint i = 0; i < total && shown < 2; i++) {
            var tag = person.categories[i].strip ();
            if (tag.length == 0)
                continue;
            var badge = new Gtk.Label (tag) {
                ellipsize = Pango.EllipsizeMode.END,
                hexpand = false,
            };
            badge.add_css_class ("caption");
            badge.add_css_class ("contact-badge");
            box.append (badge);
            shown++;
        }
        if (total > shown) {
            var more = new Gtk.Label ("+%u".printf (total - shown)) {
                hexpand = false,
            };
            more.add_css_class ("caption");
            more.add_css_class ("dim-label");
            box.append (more);
        }
        return box;
    }

    private static Gtk.Box menu_box () {
        return new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
            margin_top = 4,
            margin_bottom = 4,
            margin_start = 4,
            margin_end = 4,
        };
    }

    private static Gtk.Button menu_button (string label) {
        return menu_icon_button (label, null, null);
    }

    private static Gtk.Button menu_icon_button (string label, string? icon_name, string? icon_class) {
        var button = new Gtk.Button () {
            hexpand = true,
        };
        button.add_css_class ("flat");
        button.add_css_class ("contacts-menu-item");
        var text = new Gtk.Label (label) {
            xalign = 0,
            hexpand = true,
            ellipsize = Pango.EllipsizeMode.END,
        };
        var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
        if (icon_name != null && icon_name.length > 0) {
            var image = new Gtk.Image.from_icon_name (icon_name) {
                pixel_size = 16,
            };
            if (icon_class != null)
                image.add_css_class (icon_class);
            box.append (image);
        }
        box.append (text);
        button.child = box;
        return button;
    }

    private void place_popover (Gtk.Popover pop, Gtk.Widget parent, double x, double y) {
        pop.add_css_class ("contacts-menu");
        pop.set_parent (parent);
        Gdk.Rectangle rect = { (int) x, (int) y, 1, 1 };
        pop.set_pointing_to (rect);
        pop.closed.connect (() => {
            if (pop.parent != null)
                pop.unparent ();
        });
        pop.popup ();
    }

    private async void add_local_book () {
        var name = yield ask_name (_("New address book"), "");
        if (name == null || name.length == 0 || !this.alive || this.local_hidden)
            return;
        var local = new LocalBook () {
            id = Uuid.string_random (),
            name = name,
        };
        this.local_books.add (local);
        save_local_books ();
        if (!this.local_expanded)
            set_local_expanded (true);
        var book = book_from_local (local);
        add_book_row (book);
        var row = book_row (book);
        if (row != null)
            this.books_list.select_row (row);
    }

    private async void rename_local_book (BookRef book) {
        var name = yield ask_name (_("Rename"), book.name);
        if (name == null || name.length == 0 || !this.alive)
            return;
        book.name = name;
        if (book.label != null)
            book.label.set_label (name);
        var local = find_local (book.local_id);
        if (local != null)
            local.name = name;
        if (this.active_book == book)
            this.heading.title = name;
        save_local_books ();
    }

    private async void delete_local_book (BookRef book) {
        var confirmed = yield confirm_delete (book.name);
        if (!confirmed || !this.alive)
            return;
        var local_id = book.local_id;
        for (uint i = 0; i < this.local_books.length; i++) {
            if (this.local_books[i].id == local_id) {
                this.local_books.remove_index (i);
                break;
            }
        }
        for (uint i = 0; i < this.books.length; i++) {
            if (this.books[i] == book) {
                this.books.remove_index (i);
                break;
            }
        }
        if (book_key (book) == this.preferred_key) {
            this.preferred_key = "";
            save_preferred ();
        }
        var row = book_row (book);
        if (row != null)
            this.books_list.remove (row);
        if (this.local_tail == row)
            this.local_tail = last_local_row ();
        var account_id = LOCAL_ACCOUNT_PREFIX + local_id;
        uint fav = 0;
        while (fav < this.fav_items.length) {
            if (this.fav_items[fav].account_id == account_id)
                this.fav_items.remove_index (fav);
            else
                fav++;
        }
        save_favorites ();
        refresh_favorites_row ();
        save_local_books ();
        paint_book_colors ();
        if (this.active_book != book)
            return;
        this.active_book = null;
        if (this.books.length > 0) {
            var next = book_row (this.books[0]);
            if (next != null)
                this.books_list.select_row (next);
        } else
            show_waiting_people ();
    }

    private Gtk.ListBoxRow? last_local_row () {
        Gtk.ListBoxRow? last = this.local_header;
        for (uint i = 0; i < this.books.length; i++) {
            if (!this.books[i].local)
                continue;
            var row = book_row (this.books[i]);
            if (row != null)
                last = row;
        }
        return last;
    }

    private void hide_local_account () {
        this.local_hidden = true;
        save_local_books ();
        rebuild_sidebar ();
        if (this.opened)
            load_books.begin ();
    }

    private async string? ask_name (string title, string initial) {
        var entry = new Adw.EntryRow () {
            title = _("Name"),
            text = initial,
        };
        var save = new Gtk.Button.with_label (_("Save")) {
            valign = Gtk.Align.CENTER,
        };
        save.add_css_class ("suggested-action");
        var header = new Adw.HeaderBar () {
            show_start_title_buttons = false,
            show_end_title_buttons = false,
            title_widget = new Adw.WindowTitle (title, ""),
        };
        header.pack_end (save);
        var page = new Adw.PreferencesPage ();
        var group = new Adw.PreferencesGroup ();
        group.add (entry);
        page.add (group);
        var content = new Adw.ToolbarView () {
            content = page,
        };
        content.add_top_bar (header);
        var dialog = new Adw.Dialog () {
            title = title,
            content_width = 400,
            content_height = 180,
            child = content,
        };
        string? result = null;
        void commit () {
            var entered = entry.text.strip ();
            if (entered.length == 0)
                return;
            result = entered;
            dialog.close ();
        }
        save.clicked.connect (commit);
        entry.entry_activated.connect (commit);
        var parent = get_root () as Gtk.Widget;
        if (parent == null)
            return null;
        dialog.closed.connect (() => ask_name.callback ());
        dialog.present (parent);
        yield;
        return result;
    }

    private async bool confirm_delete (string book_name) {
        var dialog = new Adw.AlertDialog (_("Delete address book?"), book_name);
        dialog.add_response ("cancel", _("Cancel"));
        dialog.add_response ("delete", _("Delete"));
        dialog.set_response_appearance ("delete", Adw.ResponseAppearance.DESTRUCTIVE);
        dialog.default_response = "cancel";
        dialog.close_response = "cancel";
        var parent = get_root () as Gtk.Widget;
        if (parent == null)
            return false;
        var response = yield dialog.choose (parent, null);
        return response == "delete";
    }

    private void show_color_palette (BookRef book, Gtk.Widget parent, double x, double y) {
        var grid = new Gtk.Grid () {
            column_spacing = 6,
            row_spacing = 6,
            margin_start = 8,
            margin_end = 8,
            margin_top = 8,
            margin_bottom = 8,
        };
        var pop = new Gtk.Popover () {
            child = grid,
            has_arrow = false,
        };
        var none = palette_icon_button (_("Default Color"), "edit-clear-symbolic");
        none.clicked.connect (() => {
            pop.popdown ();
            apply_book_color (book, "");
        });
        grid.attach (none, 0, 0, 1, 1);
        for (int i = 0; i < BOOK_COLORS.length; i++)
            attach_color_swatch (grid, pop, book, BOOK_COLORS[i], _(BOOK_COLOR_NAMES[i]), i + 1);
        var custom = palette_icon_button (_("Custom Color…"), "color-select-symbolic");
        custom.clicked.connect (() => {
            pop.popdown ();
            pick_book_color.begin (book);
        });
        var custom_slot = BOOK_COLORS.length + 1;
        grid.attach (custom, custom_slot % 5, custom_slot / 5, 1, 1);
        place_popover (pop, parent, x, y);
    }

    private void attach_color_swatch (
        Gtk.Grid grid,
        Gtk.Popover pop,
        BookRef book,
        string hex,
        string name,
        int slot
    ) {
        var swatch = new Gtk.Button () {
            tooltip_text = name,
            width_request = 28,
            height_request = 28,
            focus_on_click = false,
        };
        swatch.add_css_class ("compose-color-swatch");
        swatch.add_css_class ("c-%s".printf (hex.substring (1).down ()));
        swatch.clicked.connect (() => {
            pop.popdown ();
            apply_book_color (book, hex);
        });
        grid.attach (swatch, slot % 5, slot / 5, 1, 1);
    }

    private static Gtk.Button palette_icon_button (string tooltip, string icon) {
        var button = new Gtk.Button.from_icon_name (Utils.icon (icon)) {
            tooltip_text = tooltip,
            width_request = 28,
            height_request = 28,
            focus_on_click = false,
        };
        button.add_css_class ("flat");
        button.add_css_class ("compose-color-swatch");
        return button;
    }

    private async void pick_book_color (BookRef book) {
        var dialog = new Gtk.ColorDialog () {
            title = _("Choose Colour"),
            modal = true,
            with_alpha = false,
        };
        var parent = get_root () as Gtk.Window;
        if (parent == null)
            return;
        try {
            var rgba = yield dialog.choose_rgba (parent, null, null);
            if (rgba == null || !this.alive)
                return;
            var hex = "#%02x%02x%02x".printf (
                (uint) (rgba.red * 255.0 + 0.5),
                (uint) (rgba.green * 255.0 + 0.5),
                (uint) (rgba.blue * 255.0 + 0.5)
            );
            apply_book_color (book, hex);
        } catch (Error e) {
            if (!(e is Gtk.DialogError.DISMISSED) && !(e is IOError.CANCELLED))
                warning ("Book color: %s", e.message);
        }
    }

    private void apply_book_color (BookRef book, string hex) {
        if (hex.length > 0 && !valid_hex (hex))
            return;
        book.color = hex;
        var local = find_local (book.local_id);
        if (local != null)
            local.color = hex;
        paint_book_colors ();
        save_local_books ();
    }

    private void paint_book_colors () {
        var display = Gdk.Display.get_default ();
        if (display != null && !this.book_colors_ready) {
            Gtk.StyleContext.add_provider_for_display (
                display,
                this.book_color_css,
                Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION + 1
            );
            this.book_colors_ready = true;
        }
        var css = new StringBuilder ();
        for (uint i = 0; i < this.books.length; i++) {
            var book = this.books[i];
            if (book.icon == null)
                continue;
            var previous = book.icon.get_data<string> ("tint-class");
            if (previous != null && previous.length > 0)
                book.icon.remove_css_class (previous);
            book.icon.set_data ("tint-class", "");
            if (!book.local || !valid_hex (book.color))
                continue;
            var cls = tint_class (book);
            book.icon.add_css_class (cls);
            book.icon.set_data ("tint-class", cls);
            css.append_printf ("image.%s { color: %s; }\n", cls, book.color);
        }
        try {
            this.book_color_css.load_from_string (
                css.len > 0 ? css.str : "image.contact-book-tint-none {}"
            );
        } catch (Error e) {
            warning ("Book color: %s", e.message);
        }
    }

    private static string tint_class (BookRef book) {
        var builder = new StringBuilder ("contact-book-tint-");
        var id = book.local_id.down ();
        for (int i = 0; i < id.length; i++) {
            var c = id[i];
            if ((c >= 'a' && c <= 'z') || (c >= '0' && c <= '9'))
                builder.append_c (c);
        }
        return builder.str;
    }

    private static bool valid_hex (string hex) {
        if (hex.length != 7 || hex[0] != '#')
            return false;
        for (int i = 1; i < 7; i++) {
            var c = hex[i];
            if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F')))
                return false;
        }
        return true;
    }

    private async void export_local_account () {
        var people = new GenericArray<LetterGraph.BookContact> ();
        for (uint i = 0; i < this.local_books.length; i++) {
            var book = this.local_books[i];
            for (uint j = 0; j < book.people.length; j++)
                people.add (book.people[j]);
        }
        yield save_document (
            _("Export contacts"),
            file_slug (_("Local address book"), ".csv"),
            _("CSV"),
            "*.csv",
            "text/csv",
            csv_document (people),
            people.length
        );
    }

    /* ---------- import ---------- */

    private async void import_into (BookRef book) {
        var parent = get_root () as Gtk.Window;
        var filters = new ListStore (typeof (Gtk.FileFilter));
        var any = new Gtk.FileFilter () { name = _("vCard or CSV") };
        any.add_pattern ("*.vcf");
        any.add_pattern ("*.vcard");
        any.add_pattern ("*.csv");
        any.add_pattern ("*.txt");
        any.add_mime_type ("text/vcard");
        any.add_mime_type ("text/x-vcard");
        any.add_mime_type ("text/csv");
        filters.append (any);
        var dialog = new Gtk.FileDialog () {
            title = _("Import contacts"),
            initial_folder = Utils.download_folder (),
            filters = filters,
            default_filter = any,
        };
        File file;
        uint8[] data;
        try {
            file = yield dialog.open (parent, null);
            yield file.load_contents_async (null, out data, null);
        } catch (Error e) {
            if (!(e is Gtk.DialogError.DISMISSED) && !(e is IOError.CANCELLED))
                toast (_("Could not read the file"));
            return;
        }
        if (!this.alive)
            return;
        if (!book.local && book.people == null)
            yield fetch_people (book);
        var text = ContactImport.decode (data);
        var name = file.get_basename () ?? "";
        var into = destination_title (book);
        ContactImportDialog sheet;
        if (ContactImport.looks_like_vcard (text)) {
            var cards = ContactImport.from_vcards (text);
            if (cards.length == 0) {
                toast (_("No contacts found in the file"));
                return;
            }
            sheet = new ContactImportDialog.for_vcards (name, into, cards);
        } else {
            var rows = ContactImport.parse_csv (text);
            if (rows.length == 0) {
                toast (_("No contacts found in the file"));
                return;
            }
            sheet = new ContactImportDialog.for_csv (name, into, rows);
        }
        sheet.import_requested.connect ((contacts, skip_known) => {
            add_imported (book, contacts, skip_known);
        });
        sheet.present (get_root () as Gtk.Widget);
    }

    private void add_imported (BookRef book, GenericArray<ImportedContact> contacts, bool skip_known) {
        if (book.local) {
            var local = find_local (book.local_id);
            if (local != null)
                book.people = local.people;
        }
        if (book.people == null)
            book.people = new GenericArray<LetterGraph.BookContact> ();
        var account_id = book.account != null ? (book.account.source_uid ?? book.account.uid) : "";
        uint added = 0, skipped = 0;
        for (uint i = 0; i < contacts.length; i++) {
            var person = copy_contact (contacts[i].person);
            if (skip_known && ContactImport.already_in (person, book.people)) {
                skipped++;
                continue;
            }
            person.photo = "";
            if (contacts[i].photo != null) {
                try {
                    var stream = new MemoryInputStream.from_bytes (contacts[i].photo);
                    person.photo = ContactPhotos.store (new Gdk.Pixbuf.from_stream (stream)) ?? "";
                } catch (Error e) {
                }
            }
            if (book.local) {
                person.id = Uuid.string_random ();
            } else {
                person.id = PimJournal.new_pending_id ();
                queue_contact_upsert (account_id, book.folder_id, person, person.photo);
                if (google_account (book.account))
                    remember_tags (person);
                remember_custom_fields (person);
            }
            book.people.add (person);
            remember_photo (person);
            added++;
        }
        book.people.sort_with_data ((a, b) => a.name.collate (b.name));
        save_photos ();
        if (book.local)
            save_local_books ();
        else
            save_people_cache ();
        refresh_category_rows ();
        select_book (book);
        present_people ();
        if (!book.local && added > 0)
            schedule_flush ();
        var message = ngettext ("Imported %u contact", "Imported %u contacts", added).printf (added);
        if (skipped > 0)
            message += " · " + ngettext ("%u already there", "%u already there", skipped).printf (skipped);
        toast (message);
    }

    private async void export_book (BookRef book) {
        if (book.people == null) {
            var ok = yield fetch_people (book);
            if (!this.alive)
                return;
            if (!ok) {
                toast (_("Could not load contacts"));
                return;
            }
        }
        var people = book.people ?? new GenericArray<LetterGraph.BookContact> ();
        yield save_document (
            _("Export contacts"),
            file_slug (book.name, ".csv"),
            _("CSV"),
            "*.csv",
            "text/csv",
            csv_document (people),
            people.length
        );
    }

    private async void export_vcard (LetterGraph.BookContact person) {
        var card = vcard_document (person);
        yield save_document (
            _("Export vCard"),
            file_slug (person.name, ".vcf"),
            _("vCard"),
            "*.vcf",
            "text/vcard",
            card,
            1
        );
    }

    private async void export_vcards (GenericArray<ContactLine> lines) {
        if (lines.length == 0)
            return;
        if (lines.length == 1) {
            yield export_vcard (lines[0].person);
            return;
        }
        var all = new StringBuilder ();
        for (uint i = 0; i < lines.length; i++)
            all.append (vcard_text (lines[i].person));
        yield save_document (
            _("Export vCard"),
            "contacts.vcf",
            _("vCard"),
            "*.vcf",
            "text/vcard",
            all.str.data,
            lines.length
        );
    }

    private async void assign_category (GenericArray<ContactLine> lines, string raw) {
        var tag = raw.strip ();
        if (tag.length == 0 || lines.length == 0 || !this.alive)
            return;
        var denied = false;
        var locals = false;
        var skipped = false;
        for (uint i = 0; i < lines.length; i++) {
            var line = lines[i];
            if (directory_line (line)) {
                skipped = true;
                continue;
            }
            var book = stored_book (line);
            tag_stored_person (line, book, tag);
            if (book != null && book.local) {
                locals = true;
                continue;
            }
            var account = line.account ?? (book != null ? book.account : null);
            if (account == null || line.person.id.length == 0)
                continue;
            var ok = yield save_graph_person (account, line.person);
            if (!ok)
                denied = true;
        }
        if (locals)
            save_local_books ();
        save_favorites ();
        save_people_cache ();
        refresh_category_rows ();
        present_people ();
        if (denied)
            toast (_("This address book can only be read."));
        else if (skipped)
            toast (_("The organization directory is read-only."));
    }

    private void tag_stored_person (ContactLine line, BookRef? book, string tag) {
        line.person.add_category (tag);
        if (book != null && book.people != null) {
            for (uint i = 0; i < book.people.length; i++) {
                if (book.people[i].id == line.person.id)
                    book.people[i].add_category (tag);
            }
        }
        var fav = find_fav (line.account_id, line.person.id);
        if (fav != null)
            fav.person.add_category (tag);
    }

    private BookRef? stored_book (ContactLine line) {
        if (line.book != null && !line.book.favorites && !line.book.category)
            return line.book;
        for (uint i = 0; i < this.books.length; i++) {
            var book = this.books[i];
            if (book.favorites || book.category || book.people == null)
                continue;
            var account_id = book.local
                ? LOCAL_ACCOUNT_PREFIX + book.local_id
                : (book.account != null ? (book.account.source_uid ?? book.account.uid) : "");
            if (account_id != line.account_id)
                continue;
            for (uint p = 0; p < book.people.length; p++) {
                if (book.people[p].id == line.person.id)
                    return book;
            }
        }
        return null;
    }

    /* A category change on a Microsoft contact: queued like any edit. The
     * folder is not needed for an update. */
    private async bool save_graph_person (Account account, LetterGraph.BookContact person) {
        if (person.id.length == 0)
            return false;
        if (google_account (account))
            remember_tags (person);
        queue_contact_upsert (account.source_uid ?? account.uid, folder_of (account, person.id), person);
        save_people_cache ();
        schedule_flush ();
        return true;
    }

    private string folder_of (Account account, string id) {
        var account_id = account.source_uid ?? account.uid;
        for (uint i = 0; i < this.books.length; i++) {
            var book = this.books[i];
            if (!book_of_account (book, account_id) || book.gal || book.people == null)
                continue;
            for (uint p = 0; p < book.people.length; p++) {
                if (book.people[p].id == id)
                    return book.folder_id;
            }
        }
        return "";
    }

    private async bool delete_people (GenericArray<ContactLine> lines) {
        if (lines.length == 0 || !this.alive)
            return false;
        var title = lines.length == 1
            ? _("Delete this contact?")
            : _("Delete %u contacts?").printf (lines.length);
        var dialog = new Adw.AlertDialog (title, "");
        dialog.add_response ("cancel", _("Cancel"));
        dialog.add_response ("delete", _("Delete"));
        dialog.set_response_appearance ("delete", Adw.ResponseAppearance.DESTRUCTIVE);
        dialog.default_response = "cancel";
        dialog.close_response = "cancel";
        var parent = get_root () as Gtk.Widget;
        if (parent == null)
            return false;
        var response = yield dialog.choose (parent, null);
        if (response != "delete" || !this.alive)
            return false;
        var denied = false;
        var locals = false;
        var skipped = false;
        for (uint i = 0; i < lines.length; i++) {
            var line = lines[i];
            if (directory_line (line)) {
                skipped = true;
                continue;
            }
            var book = stored_book (line);
            if (book != null && book.local) {
                remove_local_person (book, line.person.id);
                drop_favorite (line.account_id, line.person.id);
                locals = true;
                continue;
            }
            var account = line.account ?? (book != null ? book.account : null);
            if (account == null || line.person.id.length == 0)
                continue;
            var ok = yield delete_graph_person (account, line.person.id);
            if (!ok) {
                denied = true;
                continue;
            }
            drop_person_from_memory (book, line.person.id);
            drop_favorite (line.account_id, line.person.id);
        }
        if (locals)
            save_local_books ();
        save_favorites ();
        save_people_cache ();
        refresh_favorites_row ();
        refresh_category_rows ();
        present_people ();
        if (denied)
            toast (_("This address book can only be read."));
        else if (skipped)
            toast (_("The organization directory is read-only."));
        return true;
    }

    private async bool delete_graph_person (Account account, string id) {
        /* Google needs the book; Microsoft finds the contact by id alone. */
        journal ().enqueue_delete ("contact", account.source_uid ?? account.uid, folder_of (account, id), id);
        schedule_flush ();
        return true;
    }

    private void drop_person_from_memory (BookRef? book, string id) {
        if (book == null || book.people == null || id.length == 0)
            return;
        for (uint i = 0; i < book.people.length; i++) {
            if (book.people[i].id != id)
                continue;
            book.people.remove_index (i);
            break;
        }
    }

    private void drop_favorite (string account_id, string contact_id) {
        if (account_id.length == 0 || contact_id.length == 0)
            return;
        for (uint i = 0; i < this.fav_items.length; i++) {
            if (this.fav_items[i].account_id != account_id || this.fav_items[i].person.id != contact_id)
                continue;
            this.fav_items.remove_index (i);
            break;
        }
    }

    private async void save_document (
        string title,
        string initial_name,
        string filter_name,
        string pattern,
        string mime,
        uint8[] payload,
        uint count
    ) {
        if (count == 0) {
            toast (_("No contacts in this address book"));
            return;
        }
        var parent = get_root () as Gtk.Window;
        var dialog = new Gtk.FileDialog () {
            title = title,
            initial_name = initial_name,
            initial_folder = Utils.download_folder (),
        };
        var filters = new ListStore (typeof (Gtk.FileFilter));
        var filter = new Gtk.FileFilter () {
            name = filter_name,
        };
        filter.add_pattern (pattern);
        filter.add_mime_type (mime);
        filters.append (filter);
        dialog.filters = filters;
        dialog.default_filter = filter;
        File file;
        try {
            file = yield dialog.save (parent, null);
        } catch (Error e) {
            if (!(e is Gtk.DialogError.DISMISSED) && !(e is IOError.CANCELLED))
                toast (_("Could not save the contact"));
            return;
        }
        try {
            string? etag;
            file.replace_contents (payload, null, false, FileCreateFlags.REPLACE_DESTINATION, out etag);
            Utils.remember_download_folder (file);
            toast (ngettext ("Exported %u contact", "Exported %u contacts", count).printf (count));
        } catch (Error e) {
            warning ("Export contacts: %s", e.message);
            toast (_("Could not save the contact"));
        }
    }

    private static uint8[] csv_document (GenericArray<LetterGraph.BookContact> people) {
        var csv = new StringBuilder ();
        csv.append ("\xEF\xBB\xBF");
        csv.append ("Name,Email,Phone,Company,Title,Department\n");
        for (uint i = 0; i < people.length; i++) {
            var person = people[i];
            csv.append (csv_cell (person.name));
            csv.append_c (',');
            csv.append (csv_cell (person.email));
            csv.append_c (',');
            csv.append (csv_cell (person.phone));
            csv.append_c (',');
            csv.append (csv_cell (person.company));
            csv.append_c (',');
            csv.append (csv_cell (person.job_title));
            csv.append_c (',');
            csv.append (csv_cell (person.department));
            csv.append_c ('\n');
        }
        return csv.str.data;
    }

    private static string csv_cell (string value) {
        return "\"%s\"".printf (value.replace ("\"", "\"\""));
    }

    private static uint8[] vcard_document (LetterGraph.BookContact person) {
        return vcard_text (person).data;
    }

    private static string vcard_text (LetterGraph.BookContact person) {
        var card = new StringBuilder ();
        card.append ("BEGIN:VCARD\r\nVERSION:3.0\r\n");
        card.append ("FN:").append (vcard_escape (person.name)).append ("\r\n");
        card.append ("N:%s;%s;;;\r\n".printf (
            vcard_escape (person.surname),
            vcard_escape (person.given_name.length > 0 ? person.given_name : person.name)
        ));
        if (person.email.length > 0)
            card.append ("EMAIL;TYPE=INTERNET:").append (vcard_escape (person.email)).append ("\r\n");
        if (person.phone.length > 0)
            card.append ("TEL;TYPE=CELL:").append (vcard_escape (person.phone)).append ("\r\n");
        if (person.details != null) {
            for (uint i = 0; i < person.details.length; i++) {
                var detail = person.details[i];
                if (detail.value.strip ().length == 0)
                    continue;
                if (detail.label == "email")
                    card.append ("EMAIL;TYPE=INTERNET:").append (vcard_escape (detail.value)).append ("\r\n");
                else if (detail.label == "phone")
                    card.append ("TEL:").append (vcard_escape (detail.value)).append ("\r\n");
            }
        }
        if (person.company.length > 0 || person.department.length > 0) {
            card.append ("ORG:%s;%s\r\n".printf (
                vcard_escape (person.company),
                vcard_escape (person.department)
            ));
        }
        if (person.job_title.length > 0)
            card.append ("TITLE:").append (vcard_escape (person.job_title)).append ("\r\n");
        if (person.address.length > 0)
            card.append ("ADR;TYPE=WORK:;;").append (vcard_escape (person.address)).append (";;;;\r\n");
        if (person.notes.length > 0)
            card.append ("NOTE:").append (vcard_escape (person.notes)).append ("\r\n");
        card.append ("END:VCARD\r\n");
        return card.str;
    }

    private static string vcard_escape (string raw) {
        var text = raw.replace ("\\", "\\\\");
        text = text.replace ("\r\n", "\\n").replace ("\n", "\\n").replace ("\r", "");
        text = text.replace (",", "\\,").replace (";", "\\;");
        return text;
    }

    private static string file_slug (string name, string extension) {
        var builder = new StringBuilder ();
        var text = name.strip ().down ();
        int index = 0;
        unichar c;
        var last_dash = false;
        while (text.get_next_char (ref index, out c)) {
            if (c.isalnum ()) {
                builder.append_unichar (c);
                last_dash = false;
            } else if ((c == ' ' || c == '-' || c == '_') && builder.len > 0 && !last_dash) {
                builder.append_c ('-');
                last_dash = true;
            }
        }
        var slug = builder.len > 0 ? builder.str : "contacts";
        return slug + extension;
    }

    private static bool person_matches (LetterGraph.BookContact person, string query) {
        if (query.length == 0)
            return true;
        string[] tokens = query.split (" ");
        foreach (var token in tokens) {
            if (token.length == 0)
                continue;
            if (person.name.down ().contains (token))
                continue;
            if (person.email.down ().contains (token))
                continue;
            if (person.phone.down ().contains (token))
                continue;
            if (person.company.down ().contains (token))
                continue;
            if (person.job_title.down ().contains (token))
                continue;
            if (person.department.down ().contains (token))
                continue;
            if (person.given_name.down ().contains (token))
                continue;
            if (person.surname.down ().contains (token))
                continue;
            if (category_matches (person, token))
                continue;
            if (detail_matches (person, token))
                continue;
            return false;
        }
        return true;
    }

    private static bool category_matches (LetterGraph.BookContact person, string token) {
        for (uint i = 0; i < person.categories.length; i++) {
            if (person.categories[i].down ().contains (token))
                return true;
        }
        return false;
    }

    private static bool detail_matches (LetterGraph.BookContact person, string token) {
        if (person.details == null)
            return false;
        for (uint i = 0; i < person.details.length; i++) {
            if (person.details[i].value.down ().contains (token))
                return true;
            if (person.details[i].label.down ().contains (token))
                return true;
        }
        return false;
    }

    private static bool usable_email (string email) {
        var at = email.index_of_char ('@');
        if (at <= 0)
            return false;
        var dot = email.index_of_char ('.', at);
        return dot > at + 1 && !email.contains (" ");
    }

    private static Gtk.Button icon_button (string icon, string tooltip) {
        var button = new Gtk.Button.from_icon_name (icon) {
            valign = Gtk.Align.CENTER,
            tooltip_text = tooltip,
            can_focus = false,
            focusable = false,
        };
        button.add_css_class ("flat");
        button.add_css_class ("circular");
        return button;
    }

    private static Gtk.Image account_mark (string icon_name, int pixel_size = ACCOUNT_MARK) {
        return account_mark_image (new Gtk.Image.from_icon_name (icon_name), pixel_size);
    }

    private static Gtk.Image account_mark_image (Gtk.Image image, int pixel_size = ACCOUNT_MARK) {
        image.pixel_size = pixel_size;
        image.width_request = ACCOUNT_MARK;
        image.height_request = ACCOUNT_MARK;
        image.halign = Gtk.Align.CENTER;
        image.valign = Gtk.Align.CENTER;
        return image;
    }

    private static string contacts_icon (string basename, string adwaita) {
        if (Utils.letter_chrome_enabled ())
            return Utils.icon (basename + "-symbolic");
        return adwaita;
    }

    private void toast (string message) {
        var window = get_root () as Window;
        window?.show_toast (message);
    }

    private static LetterGraph.BookContact copy_contact (LetterGraph.BookContact src) {
        var copy = new LetterGraph.BookContact () {
            id = src.id,
            name = src.name,
            given_name = src.given_name,
            surname = src.surname,
            email = src.email,
            phone = src.phone,
            company = src.company,
            job_title = src.job_title,
            department = src.department,
            address = src.address,
            notes = src.notes,
            photo = src.photo,
        };
        copy_details (src, copy);
        copy_categories (src, copy);
        return copy;
    }

    private static void copy_into (LetterGraph.BookContact dest, LetterGraph.BookContact src) {
        dest.name = src.name;
        dest.given_name = src.given_name;
        dest.surname = src.surname;
        dest.email = src.email;
        dest.phone = src.phone;
        dest.company = src.company;
        dest.job_title = src.job_title;
        dest.department = src.department;
        dest.address = src.address;
        dest.notes = src.notes;
        dest.photo = src.photo;
        copy_details (src, dest);
        copy_categories (src, dest);
        if (src.id.length > 0)
            dest.id = src.id;
    }

    private static void copy_details (LetterGraph.BookContact src, LetterGraph.BookContact dest) {
        dest.details = new GenericArray<LetterGraph.ContactDetail> ();
        if (src.details == null)
            return;
        for (uint i = 0; i < src.details.length; i++) {
            dest.details.add (new LetterGraph.ContactDetail () {
                label = src.details[i].label,
                value = src.details[i].value,
                section = src.details[i].section,
            });
        }
    }

    private static void copy_categories (LetterGraph.BookContact src, LetterGraph.BookContact dest) {
        dest.categories = new GenericArray<string> ();
        for (uint i = 0; i < src.categories.length; i++)
            dest.add_category (src.categories[i]);
    }

    private FavItem? find_fav (string account_id, string contact_id) {
        if (account_id.length == 0 || contact_id.length == 0)
            return null;
        for (uint i = 0; i < this.fav_items.length; i++) {
            if (this.fav_items[i].account_id == account_id && this.fav_items[i].person.id == contact_id)
                return this.fav_items[i];
        }
        return null;
    }

    private Account? account_by_id (string id) {
        for (uint i = 0; i < this.accounts.length; i++) {
            var account = this.accounts[i];
            if ((account.source_uid ?? account.uid) == id)
                return account;
        }
        return null;
    }

    private BookRef? book_by_local_id (string id) {
        for (uint i = 0; i < this.books.length; i++) {
            if (this.books[i].local && this.books[i].local_id == id)
                return this.books[i];
        }
        return null;
    }

    private LocalBook? find_local (string id) {
        for (uint i = 0; i < this.local_books.length; i++) {
            if (this.local_books[i].id == id)
                return this.local_books[i];
        }
        return null;
    }

    private void select_opening_book () {
        var preferred = find_preferred ();
        if (preferred != null) {
            select_book (preferred);
            this.opening_preferred = false;
            return;
        }
        if (this.active_book != null || this.books.length == 0)
            return;
        select_book (this.books[0]);
    }

    private void select_book (BookRef book) {
        reveal_book (book);
        var row = book_row (book);
        if (row == null)
            return;
        this.selecting_book = true;
        this.books_list.select_row (row);
        this.selecting_book = false;
    }

    private void reveal_book (BookRef book) {
        if (book.local && !this.local_expanded)
            set_local_expanded (true);
        if (book.account == null)
            return;
        var section = section_for (book.account);
        if (section == null || section.expanded)
            return;
        section.expanded = true;
        section.arrow.icon_name = Utils.icon ("pan-down-symbolic");
        set_account_books_visible (book.account, true);
    }

    private BookRef? find_preferred () {
        if (this.preferred_key.length == 0)
            return null;
        for (uint i = 0; i < this.books.length; i++) {
            if (read_only (this.books[i]))
                continue;
            if (book_key (this.books[i]) == this.preferred_key)
                return this.books[i];
        }
        return null;
    }

    private void set_preferred (BookRef book) {
        if (read_only (book))
            return;
        var key = book_key (book);
        if (key.length == 0 || key == this.preferred_key)
            return;
        this.preferred_key = key;
        save_preferred ();
        refresh_stars ();
    }

    private void refresh_stars () {
        for (uint i = 0; i < this.books.length; i++)
            paint_star (this.books[i]);
    }

    private void paint_star (BookRef book) {
        if (book.star == null)
            return;
        if (this.preferred_key.length > 0 && book_key (book) == this.preferred_key)
            book.star.add_css_class ("contact-book-star-on");
        else
            book.star.remove_css_class ("contact-book-star-on");
    }

    private static bool is_stored_book (BookRef book) {
        return !book.favorites && !book.category && !read_only (book);
    }

    /* The organization directory: shown, never changed. */
    private static bool read_only (BookRef book) {
        return book.gal;
    }

    /* Gmail signed in through Online Accounts: its token carries the
     * CardDAV scope. */
    private static bool google_account (Account account) {
        if (account.kind != AccountKind.GOOGLE || account.backend_name != "letter-imap")
            return false;
        var ident = identity_for (account);
        return ident != null && ident.is_goa_google ();
    }

    private BookRef? first_stored_book () {
        for (uint i = 0; i < this.books.length; i++) {
            if (is_stored_book (this.books[i]))
                return this.books[i];
        }
        return null;
    }

    private static string book_key (BookRef book) {
        if (book.favorites || book.category)
            return "";
        if (book.local)
            return "local:" + book.local_id;
        if (book.account == null)
            return "";
        var prefix = book.google ? "google:" : "graph:";
        return prefix + (book.account.source_uid ?? book.account.uid) + ":" + book.folder_id;
    }

    private void remember_photo (LetterGraph.BookContact person) {
        if (person.id.length == 0)
            return;
        if (person.photo.length == 0)
            this.photos.remove (person.id);
        else
            this.photos.set (person.id, person.photo);
    }

    private void apply_known_photo (LetterGraph.BookContact person) {
        if (person.photo.length > 0 || person.id.length == 0)
            return;
        var known = this.photos.get (person.id);
        if (known != null)
            person.photo = known;
    }

    private static string preferred_path () {
        return Path.build_filename (Environment.get_user_data_dir (), "letter", "preferred-address-book.json");
    }

    private static string photos_path () {
        return Path.build_filename (Environment.get_user_data_dir (), "letter", "contact-photos.json");
    }

    private void load_preferred () {
        var path = preferred_path ();
        if (!FileUtils.test (path, FileTest.IS_REGULAR))
            return;
        try {
            var parser = new Json.Parser ();
            parser.load_from_file (path);
            var root = parser.get_root ();
            if (root == null || root.get_node_type () != Json.NodeType.OBJECT)
                return;
            this.preferred_key = json_string (root.get_object (), "key");
        } catch (Error e) {
            warning ("Preferred address book: %s", e.message);
        }
    }

    private void save_preferred () {
        var root = new Json.Object ();
        root.set_string_member ("key", this.preferred_key);
        write_json (preferred_path (), root);
    }

    private void load_photos () {
        var path = photos_path ();
        if (!FileUtils.test (path, FileTest.IS_REGULAR))
            return;
        try {
            var parser = new Json.Parser ();
            parser.load_from_file (path);
            var root = parser.get_root ();
            if (root == null || root.get_node_type () != Json.NodeType.OBJECT)
                return;
            var obj = root.get_object ();
            if (!obj.has_member ("items"))
                return;
            foreach (var node in obj.get_array_member ("items").get_elements ()) {
                if (node.get_node_type () != Json.NodeType.OBJECT)
                    continue;
                var o = node.get_object ();
                var id = json_string (o, "id");
                var photo = json_string (o, "photo");
                if (id.length == 0 || photo.length == 0)
                    continue;
                this.photos.set (id, photo);
            }
        } catch (Error e) {
            warning ("Contact pictures: %s", e.message);
        }
    }

    private void save_photos () {
        var items = new Json.Array ();
        this.photos.foreach ((id, photo) => {
            var o = new Json.Object ();
            o.set_string_member ("id", id);
            o.set_string_member ("photo", photo);
            items.add_object_element (o);
        });
        var root = new Json.Object ();
        root.set_array_member ("items", items);
        write_json (photos_path (), root);
    }

    /* ---------- Google categories ---------- */

    /* Google's CardDAV drops CATEGORIES: a Google contact's categories are
     * kept here, as Letter keeps pictures and extra fields. */
    private HashTable<string, GenericArray<string>>? google_tags;

    private static string tags_path () {
        return Path.build_filename (Environment.get_user_data_dir (), "letter", "contact-categories-google.json");
    }

    private HashTable<string, GenericArray<string>> kept_tags () {
        if (this.google_tags != null)
            return this.google_tags;
        this.google_tags = new HashTable<string, GenericArray<string>> (str_hash, str_equal);
        try {
            var parser = new Json.Parser ();
            parser.load_from_file (tags_path ());
            var root = parser.get_root ();
            if (root != null && root.get_node_type () == Json.NodeType.OBJECT) {
                var o = root.get_object ();
                foreach (var id in o.get_members ()) {
                    var list = new GenericArray<string> ();
                    if (o.get_member (id).get_node_type () != Json.NodeType.ARRAY)
                        continue;
                    foreach (var node in o.get_array_member (id).get_elements ()) {
                        if (node.get_node_type () == Json.NodeType.VALUE)
                            list.add (node.get_string () ?? "");
                    }
                    if (list.length > 0)
                        this.google_tags.set (id, list);
                }
            }
        } catch (Error e) {
            /* None yet. */
        }
        return this.google_tags;
    }

    private void save_kept_tags () {
        var root = new Json.Object ();
        kept_tags ().foreach ((id, list) => {
            var array = new Json.Array ();
            for (uint i = 0; i < list.length; i++)
                array.add_string_element (list[i]);
            root.set_array_member (id, array);
        });
        write_json (tags_path (), root);
    }

    private void remember_tags (LetterGraph.BookContact person) {
        if (person.id.length == 0)
            return;
        if (person.categories.length == 0) {
            kept_tags ().remove (person.id);
        } else {
            var list = new GenericArray<string> ();
            for (uint i = 0; i < person.categories.length; i++)
                list.add (person.categories[i]);
            kept_tags ().set (person.id, list);
        }
        save_kept_tags ();
    }

    private void apply_kept_tags (LetterGraph.BookContact person) {
        var list = kept_tags ().get (person.id);
        if (list == null)
            return;
        for (uint i = 0; i < list.length; i++)
            person.add_category (list[i]);
    }

    private static string fields_path () {
        return Path.build_filename (Environment.get_user_data_dir (), "letter", "contact-fields.json");
    }

    private void load_custom_fields () {
        this.custom_fields = new HashTable<string, FieldBag> (str_hash, str_equal);
        var path = fields_path ();
        if (!FileUtils.test (path, FileTest.IS_REGULAR))
            return;
        try {
            var parser = new Json.Parser ();
            parser.load_from_file (path);
            var root = parser.get_root ();
            if (root == null || root.get_node_type () != Json.NodeType.OBJECT)
                return;
            var obj = root.get_object ();
            if (!obj.has_member ("items"))
                return;
            foreach (var node in obj.get_array_member ("items").get_elements ()) {
                if (node.get_node_type () != Json.NodeType.OBJECT)
                    continue;
                var o = node.get_object ();
                var id = json_string (o, "id");
                if (id.length == 0 || !o.has_member ("details"))
                    continue;
                var bag = new FieldBag ();
                foreach (var detail_node in o.get_array_member ("details").get_elements ()) {
                    if (detail_node.get_node_type () != Json.NodeType.OBJECT)
                        continue;
                    var detail = detail_node.get_object ();
                    var label = json_string (detail, "label");
                    var value = json_string (detail, "value");
                    if (label.length == 0 || value.length == 0 || label == "email" || label == "phone")
                        continue;
                    bag.details.add (new LetterGraph.ContactDetail () {
                        label = label,
                        value = value,
                        section = json_string (detail, "section"),
                    });
                }
                if (bag.details.length > 0)
                    this.custom_fields.set (id, bag);
            }
        } catch (Error e) {
            warning ("Contact fields: %s", e.message);
        }
    }

    private void save_custom_fields () {
        var items = new Json.Array ();
        this.custom_fields.foreach ((id, bag) => {
            var o = new Json.Object ();
            o.set_string_member ("id", id);
            var details = new Json.Array ();
            for (uint i = 0; i < bag.details.length; i++) {
                var detail = new Json.Object ();
                detail.set_string_member ("label", bag.details[i].label);
                detail.set_string_member ("value", bag.details[i].value);
                detail.set_string_member ("section", bag.details[i].section);
                details.add_object_element (detail);
            }
            o.set_array_member ("details", details);
            items.add_object_element (o);
        });
        var root = new Json.Object ();
        root.set_array_member ("items", items);
        write_json (fields_path (), root);
    }

    private void remember_custom_fields (LetterGraph.BookContact person) {
        if (person.id.length == 0)
            return;
        var bag = new FieldBag ();
        if (person.details != null) {
            for (uint i = 0; i < person.details.length; i++) {
                var detail = person.details[i];
                if (detail.label == "email" || detail.label == "phone")
                    continue;
                if (detail.value.strip ().length == 0)
                    continue;
                bag.details.add (new LetterGraph.ContactDetail () {
                    label = detail.label,
                    value = detail.value,
                    section = detail.section,
                });
            }
        }
        if (bag.details.length == 0)
            this.custom_fields.remove (person.id);
        else
            this.custom_fields.set (person.id, bag);
        save_custom_fields ();
    }

    private void apply_known_fields (LetterGraph.BookContact person) {
        if (person.id.length == 0)
            return;
        var bag = this.custom_fields.get (person.id);
        if (bag == null)
            return;
        for (uint i = 0; i < bag.details.length; i++)
            person.add_detail (
                bag.details[i].label,
                bag.details[i].value,
                bag.details[i].section
            );
    }

    private static string favorites_path () {
        return Path.build_filename (Environment.get_user_data_dir (), "letter", "contact-favorites.json");
    }

    private static string local_books_path () {
        return Path.build_filename (Environment.get_user_data_dir (), "letter", "local-address-book.json");
    }

    private void load_favorites () {
        this.fav_items = new GenericArray<FavItem> ();
        var path = favorites_path ();
        if (!FileUtils.test (path, FileTest.IS_REGULAR))
            return;
        try {
            var parser = new Json.Parser ();
            parser.load_from_file (path);
            var root = parser.get_root ();
            if (root == null || root.get_node_type () != Json.NodeType.OBJECT)
                return;
            var obj = root.get_object ();
            if (!obj.has_member ("items"))
                return;
            foreach (var node in obj.get_array_member ("items").get_elements ()) {
                if (node.get_node_type () != Json.NodeType.OBJECT)
                    continue;
                var o = node.get_object ();
                var id = json_string (o, "id");
                var account = json_string (o, "account");
                if (id.length == 0 || account.length == 0)
                    continue;
                this.fav_items.add (new FavItem () {
                    account_id = account,
                    person = contact_from_json (o),
                });
            }
        } catch (Error e) {
            warning ("Favorites: %s", e.message);
        }
    }

    private void save_favorites () {
        var items = new Json.Array ();
        for (uint i = 0; i < this.fav_items.length; i++) {
            var item = this.fav_items[i];
            var o = contact_to_json (item.person);
            o.set_string_member ("account", item.account_id);
            items.add_object_element (o);
        }
        var root = new Json.Object ();
        root.set_array_member ("items", items);
        write_json (favorites_path (), root);
    }

    private void load_local_books () {
        this.local_books = new GenericArray<LocalBook> ();
        var path = local_books_path ();
        if (!FileUtils.test (path, FileTest.IS_REGULAR)) {
            this.local_books.add (make_local ("personal", _("Personal")));
            this.local_books.add (make_local ("work", _("Work")));
            save_local_books ();
            return;
        }
        try {
            var parser = new Json.Parser ();
            parser.load_from_file (path);
            var root = parser.get_root ();
            if (root == null || root.get_node_type () != Json.NodeType.OBJECT)
                return;
            var obj = root.get_object ();
            if (obj.has_member ("hidden"))
                this.local_hidden = obj.get_boolean_member ("hidden");
            if (!obj.has_member ("books"))
                return;
            foreach (var node in obj.get_array_member ("books").get_elements ()) {
                if (node.get_node_type () != Json.NodeType.OBJECT)
                    continue;
                var o = node.get_object ();
                var id = json_string (o, "id");
                var name = json_string (o, "name");
                if (id.length == 0 || name.length == 0)
                    continue;
                var book = new LocalBook () {
                    id = id,
                    name = name,
                    color = json_string (o, "color"),
                };
                if (o.has_member ("contacts")) {
                    foreach (var contact_node in o.get_array_member ("contacts").get_elements ()) {
                        if (contact_node.get_node_type () != Json.NodeType.OBJECT)
                            continue;
                        var contact = contact_from_json (contact_node.get_object ());
                        if (contact.id.length == 0)
                            contact.id = Uuid.string_random ();
                        remember_photo (contact);
                        book.people.add (contact);
                    }
                }
                this.local_books.add (book);
            }
        } catch (Error e) {
            warning ("Local address book: %s", e.message);
        }
    }

    private static LocalBook make_local (string id, string name) {
        return new LocalBook () {
            id = id,
            name = name,
        };
    }

    private void save_local_books () {
        var books = new Json.Array ();
        for (uint i = 0; i < this.local_books.length; i++) {
            var book = this.local_books[i];
            var o = new Json.Object ();
            o.set_string_member ("id", book.id);
            o.set_string_member ("name", book.name);
            o.set_string_member ("color", book.color);
            var contacts = new Json.Array ();
            for (uint j = 0; j < book.people.length; j++)
                contacts.add_object_element (contact_to_json (book.people[j]));
            o.set_array_member ("contacts", contacts);
            books.add_object_element (o);
        }
        var root = new Json.Object ();
        root.set_boolean_member ("hidden", this.local_hidden);
        root.set_array_member ("books", books);
        write_json (local_books_path (), root);
    }

    private static void write_json (string path, Json.Object root) {
        var node = new Json.Node (Json.NodeType.OBJECT);
        node.set_object (root);
        var gen = new Json.Generator ();
        gen.set_root (node);
        gen.pretty = true;
        var dir = Path.build_filename (Environment.get_user_data_dir (), "letter");
        DirUtils.create_with_parents (dir, 0700);
        try {
            gen.to_file (path);
        } catch (Error e) {
            warning ("Save %s: %s", path, e.message);
        }
    }

    private static LetterGraph.BookContact contact_from_json (Json.Object o) {
        var contact = new LetterGraph.BookContact () {
            id = json_string (o, "id"),
            name = json_string (o, "name"),
            given_name = json_string (o, "given_name"),
            surname = json_string (o, "surname"),
            email = json_string (o, "email"),
            phone = json_string (o, "phone"),
            company = json_string (o, "company"),
            job_title = json_string (o, "job_title"),
            department = json_string (o, "department"),
            address = json_string (o, "address"),
            notes = json_string (o, "notes"),
            photo = json_string (o, "photo"),
        };
        if (o.has_member ("details")
            && o.get_member ("details").get_node_type () == Json.NodeType.ARRAY) {
            foreach (var node in o.get_array_member ("details").get_elements ()) {
                if (node.get_node_type () != Json.NodeType.OBJECT)
                    continue;
                var detail = node.get_object ();
                contact.add_detail (
                    json_string (detail, "label"),
                    json_string (detail, "value"),
                    json_string (detail, "section")
                );
            }
        }
        if (o.has_member ("categories")
            && o.get_member ("categories").get_node_type () == Json.NodeType.ARRAY) {
            foreach (var node in o.get_array_member ("categories").get_elements ()) {
                if (node.get_node_type () != Json.NodeType.VALUE)
                    continue;
                contact.add_category (node.get_string () ?? "");
            }
        }
        contact.split_name_if_needed ();
        return contact;
    }

    private static Json.Object contact_to_json (LetterGraph.BookContact person) {
        var o = new Json.Object ();
        o.set_string_member ("id", person.id);
        o.set_string_member ("name", person.name);
        o.set_string_member ("given_name", person.given_name);
        o.set_string_member ("surname", person.surname);
        o.set_string_member ("email", person.email);
        o.set_string_member ("phone", person.phone);
        o.set_string_member ("company", person.company);
        o.set_string_member ("job_title", person.job_title);
        o.set_string_member ("department", person.department);
        o.set_string_member ("address", person.address);
        o.set_string_member ("notes", person.notes);
        o.set_string_member ("photo", person.photo);
        var details = new Json.Array ();
        if (person.details != null) {
            for (uint i = 0; i < person.details.length; i++) {
                var detail = new Json.Object ();
                detail.set_string_member ("label", person.details[i].label);
                detail.set_string_member ("value", person.details[i].value);
                detail.set_string_member ("section", person.details[i].section);
                details.add_object_element (detail);
            }
        }
        o.set_array_member ("details", details);
        var categories = new Json.Array ();
        for (uint i = 0; i < person.categories.length; i++) {
            var tag = person.categories[i].strip ();
            if (tag.length > 0)
                categories.add_string_element (tag);
        }
        o.set_array_member ("categories", categories);
        return o;
    }

    private static string json_string (Json.Object o, string name) {
        if (!o.has_member (name) || o.get_member (name) == null || o.get_member (name).is_null ())
            return "";
        return o.get_string_member (name);
    }

    private static IdentityAccount? identity_for (Account account) {
        IdentityCatalog catalog;
        try {
            catalog = IdentityCatalog.load ();
        } catch (Error e) {
            warning ("Identity catalog: %s", e.message);
            return null;
        }
        var id = account.source_uid ?? account.uid;
        for (uint i = 0; i < catalog.accounts.length; i++) {
            if (catalog.accounts[i].id == id)
                return catalog.accounts[i];
        }
        return null;
    }

    private Gtk.ListBoxRow? book_row (BookRef book) {
        for (var child = this.books_list.get_first_child (); child != null; child = child.get_next_sibling ()) {
            var row = child as Gtk.ListBoxRow;
            if (row != null && row.get_data<BookRef> ("book") == book)
                return row;
        }
        return null;
    }

    private static bool accounts_same (Account a, Account b) {
        var left = a.source_uid ?? a.uid;
        var right = b.source_uid ?? b.uid;
        return left == right;
    }
}
