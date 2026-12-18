/**
 * In-app Letter Identity wizard.
 *
 * Every account signs in through GNOME Online Accounts: Google, Microsoft
 * ("ms_graph") and IMAP open that provider's own sign-in straight away, and
 * the new account goes to Letter's engine. Without Online Accounts the page
 * says how to install it. Letter's own sign-in (Microsoft OAuth, IMAP
 * password, Gmail app password) is only offered with LETTER_OWN_SIGNIN=1.
 */
public class Mail.IdentityImapDialog : Adw.Dialog {
    public signal void account_added (string account_id);

    private Adw.NavigationView nav;
    private Adw.NavigationPage imap_page;
    private Adw.Banner error_banner;
    private Adw.EntryRow email_row;
    private Adw.PasswordEntryRow password_row;
    private Adw.EntryRow name_row;
    private Adw.EntryRow user_row;
    private Adw.EntryRow imap_host_row;
    private Adw.SpinRow imap_port_row;
    private Adw.EntryRow smtp_host_row;
    private Adw.SpinRow smtp_port_row;
    private Gtk.Button add_button;
    private bool busy;
    private bool presets_locked;
    private bool name_touched;
    private bool user_touched;

    /* Google page */
    private Adw.PreferencesPage google_page;
    private GenericArray<Adw.PreferencesGroup> google_groups = new GenericArray<Adw.PreferencesGroup> ();
    private Goa.Client? goa_client;
    private bool goa_watching;
    /* Waiting on the Online Accounts window (the user picks Google there). */
    private bool goa_window;
    private bool google_auto_tried;
    private Gtk.Box goa_found_box;
    private bool waiting_for_goa;
    private Cancellable google_cancel = new Cancellable ();

    /* Gmail app password page */
    private Adw.Banner app_error_banner;
    private Adw.EntryRow app_email_row;
    private Adw.PasswordEntryRow app_password_row;
    private Adw.EntryRow app_name_row;
    private Gtk.Button app_add_button;

    /* Letter's own sign-in (Microsoft OAuth, IMAP password, Gmail app
     * password) is kept for testing only: every account signs in through
     * Online Accounts, so there is one way in on every desktop. */
    public static bool own_signin_enabled () {
        return Environment.get_variable ("LETTER_OWN_SIGNIN") == "1";
    }

    public IdentityImapDialog () {
        Object (title: _("Add Mail Account"), content_width: 460, content_height: 560);
        build_ui ();
        /* While it is open, accounts it adds wait for the user's choice of
         * what to use them for; when it closes, any left are linked. */
        IdentityGoa.choosing++;
        this.closed.connect (() => {
            this.google_cancel.cancel ();
            IdentityGoa.choosing--;
            (GLib.Application.get_default () as Application)?.relink_goa_accounts ();
        });
    }

    private void build_ui () {
        this.nav = new Adw.NavigationView ();
        this.imap_page = build_imap_page ();
        this.nav.add (build_chooser_page ());
        this.child = this.nav;
    }

    private void open_imap_page () {
        clear_error ();
        if (this.nav.find_page ("imap") == null)
            this.nav.push (this.imap_page);
        else
            this.nav.push_by_tag ("imap");
    }

    private Adw.NavigationPage build_chooser_page () {
        if (!IdentityGoa.available () && !own_signin_enabled ())
            return build_install_page ();
        var header = new Adw.HeaderBar ();

        var list = new Gtk.ListBox () {
            selection_mode = Gtk.SelectionMode.NONE,
            margin_top = 12,
            margin_bottom = 12,
            margin_start = 12,
            margin_end = 12,
        };
        list.add_css_class ("boxed-list");

        var google = new Adw.ActionRow () {
            title = _("Google"),
            subtitle = _("Gmail and Google Workspace"),
            activatable = true,
        };
        google.add_suffix (new Gtk.Image.from_icon_name (Utils.icon ("go-next-symbolic")));
        google.activated.connect (open_google_page);

        /* With Online Accounts, its own sign-in opens straight away; Letter's
         * sign-in stays one click further. Either way Letter's engine syncs. */
        var goa_signin = IdentityGoa.available ();
        var microsoft = new Adw.ActionRow () {
            title = _("Microsoft"),
            subtitle = goa_signin
                ? _("Microsoft 365, Outlook.com and Hotmail — sign in through Online Accounts")
                : _("Outlook / Microsoft 365 — Sign in with Microsoft"),
            activatable = true,
        };
        microsoft.add_suffix (new Gtk.Image.from_icon_name (Utils.icon ("go-next-symbolic")));
        if (goa_signin)
            microsoft.activated.connect (() => sign_in_goa.begin ("ms_graph", microsoft));
        else
            microsoft.activated.connect (() => start_oauth.begin ("microsoft"));

        var imap = new Adw.ActionRow () {
            title = _("IMAP"),
            subtitle = goa_signin
                ? _("Fastmail, mailbox.org, ISP, or other IMAP host — sign in through Online Accounts")
                : _("Fastmail, mailbox.org, ISP, or other IMAP host"),
            activatable = true,
        };
        imap.add_suffix (new Gtk.Image.from_icon_name (Utils.icon ("go-next-symbolic")));
        if (goa_signin)
            imap.activated.connect (() => sign_in_goa.begin ("imap_smtp", imap));
        else
            imap.activated.connect (open_imap_page);

        list.append (google);
        list.append (microsoft);
        list.append (imap);

        var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
        box.append (list);
        /* Accounts already in Online Accounts: one click, no new sign-in. */
        this.goa_found_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
        box.append (this.goa_found_box);
        if (IdentityGoa.available ())
            fill_goa_found.begin ();

        var hint = new Gtk.Label (goa_signin
            ? _("The sign-in stays in Online Accounts, shared with this computer. Mail, calendars and contacts are always synced by Letter’s own engine.")
            : _("Microsoft opens your browser to sign in. IMAP is for hosts with a normal password (or app password).")
        ) {
            wrap = true,
            justify = Gtk.Justification.CENTER,
            margin_start = 24,
            margin_end = 24,
            margin_top = 12,
            margin_bottom = 12,
        };
        hint.add_css_class ("dim-label");
        hint.add_css_class ("caption");
        box.append (hint);

        if (goa_signin && own_signin_enabled ()) {
            var own_list = new Gtk.ListBox () {
                selection_mode = Gtk.SelectionMode.NONE,
                margin_bottom = 12,
                margin_start = 12,
                margin_end = 12,
            };
            own_list.add_css_class ("boxed-list");
            var own = new Adw.ExpanderRow () {
                title = _("Sign In with Letter"),
                subtitle = _("Only the sign-in changes: whichever you choose, Letter’s own engine syncs the account. Works fully with Microsoft work, school and personal accounts and with IMAP."),
            };
            var own_microsoft = new Adw.ActionRow () {
                title = _("Microsoft"),
                subtitle = _("Opens your browser to sign in with Microsoft"),
                activatable = true,
            };
            own_microsoft.add_suffix (new Gtk.Image.from_icon_name (Utils.icon ("go-next-symbolic")));
            own_microsoft.activated.connect (() => start_oauth.begin ("microsoft"));
            var own_imap = new Adw.ActionRow () {
                title = _("IMAP"),
                subtitle = _("Server and password, kept in the system keyring"),
                activatable = true,
            };
            own_imap.add_suffix (new Gtk.Image.from_icon_name (Utils.icon ("go-next-symbolic")));
            own_imap.activated.connect (open_imap_page);
            own.add_row (own_microsoft);
            own.add_row (own_imap);
            own_list.append (own);
            box.append (own_list);
        }

        if (Utils.is_gnome_session () || Utils.has_gnome_online_accounts ()) {
            var goa_list = new Gtk.ListBox () {
                selection_mode = Gtk.SelectionMode.NONE,
                margin_top = 0,
                margin_bottom = 18,
                margin_start = 12,
                margin_end = 12,
            };
            goa_list.add_css_class ("boxed-list");
            var goa = new Adw.ActionRow () {
                title = _("Or open Online Accounts"),
                subtitle = _("The accounts of this system, shared with its calendar and contacts"),
                activatable = true,
            };
            goa.add_suffix (new Gtk.Image.from_icon_name (Utils.icon ("go-next-symbolic")));
            goa.activated.connect (() => {
                Utils.open_online_accounts ();
                close ();
            });
            goa_list.append (goa);
            box.append (goa_list);
        }

        var toolbar = new Adw.ToolbarView () {
            content = box,
        };
        toolbar.add_top_bar (header);

        return new Adw.NavigationPage (toolbar, _("Add Mail Account")) {
            tag = "chooser",
        };
    }

    private async void fill_goa_found () {
        var found = yield IdentityGoa.list_mail_accounts (this.google_cancel);
        if (this.google_cancel.is_cancelled ())
            return;
        IdentityCatalog? catalog = null;
        try {
            catalog = IdentityCatalog.load ();
        } catch (Error e) {
        }
        var group = new Adw.PreferencesGroup () {
            title = _("In Online Accounts"),
            description = _("Already signed in on this computer. Letter syncs them with its own engine; the sign-in stays in Online Accounts."),
            margin_start = 12,
            margin_end = 12,
            margin_bottom = 12,
        };
        var shown = 0;
        for (uint i = 0; i < found.length; i++) {
            var account = found[i];
            if (catalog?.find_by_email (account.email) != null)
                continue;
            var row = new Adw.ActionRow () {
                title = account.email,
                subtitle = account.provider_type == "ms_graph" ? _("Microsoft 365")
                    : account.provider_type == "imap_smtp" ? _("IMAP") : _("Google"),
                use_markup = false,
            };
            var use = new Gtk.Button.with_label (_("Use")) {
                valign = Gtk.Align.CENTER,
            };
            use.add_css_class ("suggested-action");
            use.clicked.connect (() => use_goa_account (account));
            row.add_suffix (use);
            group.add (row);
            shown++;
        }
        if (shown > 0)
            this.goa_found_box.append (group);
    }

    private Adw.NavigationPage build_imap_page () {
        var header = new Adw.HeaderBar ();
        this.add_button = new Gtk.Button.with_label (_("Add")) {
            sensitive = false,
        };
        this.add_button.add_css_class ("suggested-action");
        this.add_button.clicked.connect (() => save.begin ());
        header.pack_end (this.add_button);

        this.error_banner = new Adw.Banner ("") {
            revealed = false,
        };

        var page = new Adw.PreferencesPage ();

        var basics = new Adw.PreferencesGroup () {
            title = _("IMAP account"),
            description = _("Gmail and Outlook are not added here. Many hosts (including Fastmail) want an app-specific password for IMAP — not the same password as the web login."),
        };
        this.email_row = new Adw.EntryRow () {
            title = _("Email"),
            input_purpose = Gtk.InputPurpose.EMAIL,
        };
        this.email_row.changed.connect (on_email_changed);
        this.password_row = new Adw.PasswordEntryRow () {
            title = _("Password"),
        };
        this.password_row.changed.connect (() => {
            clear_error ();
            update_add_sensitive ();
        });
        this.name_row = new Adw.EntryRow () {
            title = _("Your name"),
        };
        this.name_row.changed.connect (() => {
            if (!this.presets_locked)
                this.name_touched = true;
        });
        basics.add (this.email_row);
        basics.add (this.password_row);
        basics.add (this.name_row);
        page.add (basics);

        var servers = new Adw.PreferencesGroup () {
            title = _("Servers"),
            description = _("Filled for known IMAP hosts. Expand to edit."),
        };
        var expander = new Adw.ExpanderRow () {
            title = _("IMAP and SMTP settings"),
            subtitle = _("Host, port, and username"),
            expanded = true,
        };
        this.user_row = new Adw.EntryRow () {
            title = _("Username"),
        };
        this.user_row.changed.connect (() => {
            if (!this.presets_locked)
                this.user_touched = true;
        });
        this.imap_host_row = new Adw.EntryRow () {
            title = _("IMAP host"),
        };
        this.imap_host_row.changed.connect (update_add_sensitive);
        this.imap_port_row = new Adw.SpinRow.with_range (1, 65535, 1) {
            title = _("IMAP port"),
            value = 993,
        };
        this.smtp_host_row = new Adw.EntryRow () {
            title = _("SMTP host"),
        };
        this.smtp_port_row = new Adw.SpinRow.with_range (1, 65535, 1) {
            title = _("SMTP port"),
            value = 465,
        };
        expander.add_row (this.user_row);
        expander.add_row (this.imap_host_row);
        expander.add_row (this.imap_port_row);
        expander.add_row (this.smtp_host_row);
        expander.add_row (this.smtp_port_row);
        servers.add (expander);
        page.add (servers);

        var toolbar = new Adw.ToolbarView () {
            content = page,
        };
        toolbar.add_top_bar (header);
        toolbar.add_top_bar (this.error_banner);

        return new Adw.NavigationPage (toolbar, _("IMAP Account")) {
            tag = "imap",
        };
    }

    /* ---- Google ------------------------------------------------------- */

    private void open_google_page () {
        if (this.nav.find_page ("google") == null) {
            var header = new Adw.HeaderBar ();
            this.google_page = new Adw.PreferencesPage ();
            var toolbar = new Adw.ToolbarView () {
                content = this.google_page,
            };
            toolbar.add_top_bar (header);
            this.nav.push (new Adw.NavigationPage (toolbar, _("Google")) {
                tag = "google",
            });
        } else {
            this.nav.push_by_tag ("google");
        }
        refresh_google_page.begin ();
    }

    private async void refresh_google_page () {
        var goa = IdentityGoa.available ();
        var accounts = yield IdentityGoa.list_google (this.google_cancel);
        if (this.google_cancel.is_cancelled ())
            return;
        if (goa)
            yield watch_goa ();

        IdentityCatalog? catalog = null;
        try {
            catalog = IdentityCatalog.load ();
        } catch (Error e) {
            warning ("Identity catalog: %s", e.message);
        }

        /* Signed in from this page: attach the first new account at once. */
        if (this.waiting_for_goa) {
            for (uint i = 0; i < accounts.length; i++) {
                var existing = catalog?.find_by_email (accounts[i].email);
                if (existing == null || !existing.uses_goa ()) {
                    this.waiting_for_goa = false;
                    use_goa_account (accounts[i]);
                    return;
                }
            }
        }

        for (uint i = 0; i < this.google_groups.length; i++)
            this.google_page.remove (this.google_groups[i]);
        this.google_groups.remove_range (0, this.google_groups.length);

        if (goa)
            add_google_goa_group (accounts, catalog);
        else
            add_google_install_group ();

        /* Nothing in Online Accounts to reuse: open Google's sign-in at
         * once, so "Google" is one click. Once per visit of the page. */
        if (goa && !this.google_auto_tried && !this.waiting_for_goa) {
            this.google_auto_tried = true;
            var unused = false;
            for (uint i = 0; i < accounts.length; i++) {
                var existing = catalog?.find_by_email (accounts[i].email);
                if (existing == null || !existing.uses_goa ())
                    unused = true;
            }
            if (!unused)
                sign_in_goa_google.begin ();
        }
        if (own_signin_enabled ())
            add_google_app_password_group (goa);

        if (IdentityOAuth.google_client_id () != null
            && IdentityOAuth.google_client_secret () != null) {
            var dev = new Adw.PreferencesGroup () {
                title = _("Letter OAuth client"),
                description = _("Only for testing: signs in with the Google OAuth client set in the environment."),
            };
            var row = new Adw.ActionRow () {
                title = _("Sign in with Google"),
                activatable = true,
            };
            row.add_suffix (new Gtk.Image.from_icon_name (Utils.icon ("go-next-symbolic")));
            row.activated.connect (() => start_oauth.begin ("google"));
            dev.add (row);
            add_google_group (dev);
        }
    }

    private void add_google_group (Adw.PreferencesGroup group) {
        this.google_page.add (group);
        this.google_groups.add (group);
    }

    private async void watch_goa () {
        if (this.goa_watching)
            return;
        this.goa_watching = true;
        try {
            this.goa_client = yield new Goa.Client (this.google_cancel);
            this.goa_client.account_added.connect (() => refresh_google_page.begin ());
            this.goa_client.account_changed.connect (() => refresh_google_page.begin ());
            this.goa_client.account_removed.connect (() => refresh_google_page.begin ());
        } catch (Error e) {
            debug ("GOA watch: %s", e.message);
        }
    }

    private void add_google_goa_group (GenericArray<IdentityGoa.GoogleAccount> accounts,
                                       IdentityCatalog? catalog) {
        var group = new Adw.PreferencesGroup () {
            title = _("Online Accounts"),
            description = _("Recommended. You sign in to Google once in Online Accounts; Letter syncs the mail with its own engine."),
        };
        for (uint i = 0; i < accounts.length; i++) {
            var found = accounts[i];
            var row = new Adw.ActionRow () {
                title = found.email,
                subtitle = found.display_name != found.email ? found.display_name : "",
                title_lines = 1,
                use_markup = false,
            };
            var existing = catalog?.find_by_email (found.email);
            if (existing != null && existing.uses_goa ()) {
                var done = new Gtk.Label (_("Already in Letter")) {
                    valign = Gtk.Align.CENTER,
                };
                done.add_css_class ("dim-label");
                row.add_suffix (done);
            } else {
                var use = new Gtk.Button.with_label (_("Use")) {
                    valign = Gtk.Align.CENTER,
                };
                use.add_css_class ("suggested-action");
                use.clicked.connect (() => use_goa_account (found));
                row.add_suffix (use);
            }
            group.add (row);
        }

        var add = new Adw.ActionRow () {
            title = accounts.length > 0 ? _("Another Google account") : _("Sign in with Google"),
            subtitle = !this.waiting_for_goa
                ? _("Signs in to Google with your browser through Online Accounts. Letter adds the account as soon as you are signed in.")
                : this.goa_window
                ? _("In the window that opened, choose <b>Google</b> and sign in. Letter is waiting for the account…")
                : _("Finish signing in to Google. Letter is waiting for the account…"),
            use_markup = true,
            activatable = true,
        };
        if (this.waiting_for_goa) {
            add.add_suffix (new Adw.Spinner ());
        } else {
            add.add_suffix (new Gtk.Image.from_icon_name (Utils.icon ("go-next-symbolic")));
        }
        add.activated.connect (() => {
            if (!this.waiting_for_goa)
                sign_in_goa_google.begin ();
        });
        group.add (add);
        add_google_group (group);
    }

    /* GOA's Google sign-in straight away; the Online Accounts window with
     * every provider only when this host cannot do that. */
    private async void sign_in_goa_google () {
        this.waiting_for_goa = true;
        this.goa_window = false;
        yield refresh_google_page ();
        string detail;
        var result = yield IdentityGoa.add_provider_account ("google", out detail);
        if (this.google_cancel.is_cancelled ())
            return;
        switch (result) {
        case IdentityGoa.AddResult.ADDED:
            /* The account_added signal attaches it; read again in case the
             * signal came first. */
            yield refresh_google_page ();
            return;
        case IdentityGoa.AddResult.UNAVAILABLE:
            this.goa_window = true;
            IdentityGoa.open_add_account ();
            yield refresh_google_page ();
            return;
        case IdentityGoa.AddResult.EXISTS:
            this.waiting_for_goa = false;
            yield refresh_google_page ();
            show_goa_notice (_("This Google account is already in Online Accounts. Choose it in the list above."));
            return;
        case IdentityGoa.AddResult.FAILED:
            this.waiting_for_goa = false;
            yield refresh_google_page ();
            show_goa_notice (detail.length > 0 ? detail : _("Online Accounts could not add the Google account."));
            return;
        default:
            this.waiting_for_goa = false;
            yield refresh_google_page ();
            return;
        }
    }

    /* Microsoft ("ms_graph") or IMAP ("imap_smtp"): Online Accounts' own
     * sign-in for that provider, then the account goes straight to Letter. */
    private bool goa_busy;

    private async void sign_in_goa (string provider, Adw.ActionRow row) {
        if (this.goa_busy)
            return;
        this.goa_busy = true;
        clear_error ();
        var spinner = new Adw.Spinner ();
        row.add_suffix (spinner);
        string detail;
        var result = yield IdentityGoa.add_provider_account (provider, out detail);
        row.remove (spinner);
        this.goa_busy = false;
        if (this.google_cancel.is_cancelled ())
            return;
        var title = provider == "ms_graph" ? _("Microsoft account not added") : _("IMAP account not added");
        switch (result) {
        case IdentityGoa.AddResult.ADDED:
            var id = Path.get_basename (detail);
            /* Online Accounts publishes the mail settings a moment later. */
            for (int attempt = 0; attempt < 20; attempt++) {
                var found = yield IdentityGoa.list_mail_accounts (this.google_cancel, { provider });
                for (uint i = 0; i < found.length; i++) {
                    if (found[i].goa_id == id) {
                        use_goa_account (found[i]);
                        return;
                    }
                }
                Timeout.add (500, sign_in_goa.callback);
                yield;
                if (this.google_cancel.is_cancelled ())
                    return;
            }
            show_goa_notice (_("The account is in Online Accounts, but its mail is turned off there. Turn on Mail for it in Online Accounts, then add it again."), title);
            return;
        case IdentityGoa.AddResult.UNAVAILABLE:
            if (own_signin_enabled ()) {
                if (provider == "ms_graph")
                    yield start_oauth ("microsoft");
                else
                    open_imap_page ();
                return;
            }
            /* This host cannot open the provider's sign-in by itself: the
             * Online Accounts window does it, and the account comes here. */
            yield add_in_online_accounts_window (provider, row);
            return;
        case IdentityGoa.AddResult.EXISTS:
            show_goa_notice (_("This account is already in Online Accounts. Choose it under “In Online Accounts”."), title);
            return;
        case IdentityGoa.AddResult.FAILED:
            show_goa_notice (detail.length > 0 ? detail : _("Online Accounts could not add the account."), title);
            return;
        default:
            return;
        }
    }

    private async void add_in_online_accounts_window (string provider, Adw.ActionRow row) {
        var before = yield IdentityGoa.list_mail_accounts (this.google_cancel, { provider });
        var known = new GenericSet<string> (str_hash, str_equal);
        for (uint i = 0; i < before.length; i++)
            known.add (before[i].goa_id);
        Utils.open_online_accounts ();
        this.goa_busy = true;
        var spinner = new Adw.Spinner ();
        row.add_suffix (spinner);
        var old_subtitle = row.subtitle;
        row.subtitle = provider == "ms_graph"
            ? _("Add a Microsoft 365 account in the Online Accounts window…")
            : _("Add an IMAP and SMTP account in the Online Accounts window…");
        /* Until the dialog closes or ten minutes pass. */
        for (int attempt = 0; attempt < 300 && !this.google_cancel.is_cancelled (); attempt++) {
            Timeout.add_seconds (2, add_in_online_accounts_window.callback);
            yield;
            var found = yield IdentityGoa.list_mail_accounts (this.google_cancel, { provider });
            for (uint i = 0; i < found.length; i++) {
                if (!known.contains (found[i].goa_id)) {
                    row.remove (spinner);
                    this.goa_busy = false;
                    use_goa_account (found[i]);
                    return;
                }
            }
        }
        if (this.google_cancel.is_cancelled ())
            return;
        row.remove (spinner);
        row.subtitle = old_subtitle;
        this.goa_busy = false;
    }

    /* No Online Accounts on this system: how to install it. */
    private Adw.NavigationPage build_install_page () {
        var header = new Adw.HeaderBar ();
        var page = new Adw.PreferencesPage ();
        var intro = new Adw.PreferencesGroup () {
            title = _("Letter Signs In Through Online Accounts"),
            description = _("Google, Microsoft (work, school and personal) and IMAP accounts are added with Online Accounts, which keeps the sign-in safe in this computer’s keyring. Letter’s own engine then syncs mail, calendars and contacts.\n\nOnline Accounts is not installed on this system yet. Install it once with your distribution’s package manager, then come back here."),
        };
        page.add (intro);

        var group = new Adw.PreferencesGroup ();
        var command = IdentityGoa.install_command ();
        if (command != null) {
            var row = new Adw.ActionRow () {
                title = _("Install with this command in a terminal"),
                subtitle = command,
                subtitle_selectable = true,
            };
            row.add_css_class ("property");
            var copy = new Gtk.Button.from_icon_name (Utils.icon ("letter-edit-copy-symbolic")) {
                valign = Gtk.Align.CENTER,
                tooltip_text = _("Copy"),
            };
            copy.add_css_class ("flat");
            copy.clicked.connect (() => {
                copy.get_clipboard ().set_text (command);
                copy.tooltip_text = _("Copied");
            });
            row.add_suffix (copy);
            group.add (row);
        } else {
            group.add (new Adw.ActionRow () {
                title = _("Install “gnome-online-accounts” and “gnome-online-accounts-gtk”"),
                subtitle = _("Look for them in your distribution’s software centre or package manager."),
            });
        }
        var again = new Adw.ButtonRow () {
            title = _("Check Again"),
        };
        again.activated.connect (() => {
            IdentityGoa.reload_bus_services ();
            if (IdentityGoa.available ()) {
                /* Not from inside this row's own signal: the page it is on
                 * goes away. */
                Idle.add (() => {
                    this.nav.replace ({ build_chooser_page () });
                    return Source.REMOVE;
                });
                return;
            }
            intro.description = _("Online Accounts was not found yet. If you just installed it, log out and back in, then try again.");
        });
        group.add (again);
        page.add (group);

        var toolbar = new Adw.ToolbarView () {
            content = page,
        };
        toolbar.add_top_bar (header);
        /* Its own tag: NavigationView needs it unique while replacing it
         * with the chooser. */
        return new Adw.NavigationPage (toolbar, _("Add Mail Account")) {
            tag = "install-goa",
        };
    }

    private void show_goa_notice (string text, string? title = null) {
        var alert = new Adw.AlertDialog (title ?? _("Google account not added"), text);
        alert.add_response ("ok", _("OK"));
        alert.present (this);
    }

    private void add_google_install_group () {
        var group = new Adw.PreferencesGroup () {
            title = _("Online Accounts"),
            description = _("Recommended: one Google sign-in for mail, and later calendar and contacts too. Online Accounts is not installed on this system yet — install it once, then come back here."),
        };
        var command = IdentityGoa.install_command ();
        if (command != null) {
            var row = new Adw.ActionRow () {
                title = _("Install with this command in a terminal"),
                subtitle = command,
                subtitle_selectable = true,
            };
            row.add_css_class ("property");
            var copy = new Gtk.Button.from_icon_name (Utils.icon ("letter-edit-copy-symbolic")) {
                valign = Gtk.Align.CENTER,
                tooltip_text = _("Copy"),
            };
            copy.add_css_class ("flat");
            copy.clicked.connect (() => {
                copy.get_clipboard ().set_text (command);
                copy.tooltip_text = _("Copied");
            });
            row.add_suffix (copy);
            group.add (row);
        } else {
            group.add (new Adw.ActionRow () {
                title = _("Install “gnome-online-accounts-gtk”"),
                subtitle = _("Look for it in your distribution’s software centre or package manager."),
            });
        }
        var again = new Adw.ButtonRow () {
            title = _("Check Again"),
        };
        again.activated.connect (() => {
            IdentityGoa.reload_bus_services ();
            refresh_google_page.begin ((obj, res) => {
                refresh_google_page.end (res);
                if (!IdentityGoa.available ())
                    hint_relogin ();
            });
        });
        group.add (again);
        add_google_group (group);
    }

    /* Still missing after “Check again”: the session bus may need a new login. */
    private void hint_relogin () {
        for (uint i = 0; i < this.google_groups.length; i++) {
            var g = this.google_groups[i];
            if (g.title == _("Online Accounts")) {
                g.description = _("Online Accounts was not found yet. If you just installed it, log out and back in, then try again.");
                return;
            }
        }
    }

    private void add_google_app_password_group (bool goa) {
        var group = new Adw.PreferencesGroup () {
            title = _("App password"),
            description = goa
                ? _("Without Online Accounts: mail only, with a password you create in your Google account.")
                : _("Works right away: mail only, with a password you create in your Google account."),
        };
        var row = new Adw.ActionRow () {
            title = _("Use an app password"),
            subtitle = _("Three short steps"),
            activatable = true,
        };
        row.add_suffix (new Gtk.Image.from_icon_name (Utils.icon ("go-next-symbolic")));
        row.activated.connect (open_app_password_page);
        group.add (row);
        add_google_group (group);
    }

    /* Google and Microsoft: first ask what to use the account for. */
    private void use_goa_account (IdentityGoa.GoogleAccount found) {
        if (!found.offers_calendar_contacts ()) {
            link_goa_account (found, true, true, true);
            return;
        }
        if (this.nav.find_page ("services") != null)
            return;
        this.nav.push (build_services_page (found));
    }

    private Adw.NavigationPage build_services_page (IdentityGoa.GoogleAccount found) {
        var header = new Adw.HeaderBar ();
        var group = new AccountServicesGroup (true, true, true, true,
            found.mail_off, found.calendar_off, found.contacts_off);
        group.title = found.email;
        group.description = _("Letter syncs only what is turned on. You can change it later in Preferences, under Accounts.");
        var done = new Gtk.Button.with_label (_("Add")) {
            valign = Gtk.Align.CENTER,
        };
        done.add_css_class ("suggested-action");
        done.clicked.connect (() => {
            done.sensitive = false;
            link_goa_account (found, group.mail_on, group.calendar_on, group.contacts_on);
        });
        header.pack_end (done);
        var page = new Adw.PreferencesPage ();
        page.add (group);
        var toolbar = new Adw.ToolbarView () {
            content = page,
        };
        toolbar.add_top_bar (header);
        return new Adw.NavigationPage (toolbar, _("Use This Account For")) {
            tag = "services",
        };
    }

    /* What Online Accounts has off was not the user's choice here: it
     * stays wanted, and comes on in Letter when turned on there. */
    private void link_goa_account (IdentityGoa.GoogleAccount found, bool mail, bool calendar, bool contacts) {
        try {
            var acc = IdentityGoa.link_account (found);
            IdentityCatalog.set_services (acc.id, mail || found.mail_off,
                calendar || found.calendar_off, contacts || found.contacts_off);
            account_added (acc.id);
            close ();
        } catch (Error e) {
            var err = new Adw.AlertDialog (_("Could not add the account"), e.message);
            err.add_response ("ok", _("OK"));
            err.present (this);
        }
    }

    /* ---- Gmail app password -------------------------------------------- */

    private void open_app_password_page () {
        if (this.nav.find_page ("gmail-app-password") == null)
            this.nav.push (build_app_password_page ());
        else
            this.nav.push_by_tag ("gmail-app-password");
    }

    private Adw.NavigationPage build_app_password_page () {
        var header = new Adw.HeaderBar ();
        this.app_add_button = new Gtk.Button.with_label (_("Add")) {
            sensitive = false,
        };
        this.app_add_button.add_css_class ("suggested-action");
        this.app_add_button.clicked.connect (() => save_app_password.begin ());
        header.pack_end (this.app_add_button);

        this.app_error_banner = new Adw.Banner ("") {
            revealed = false,
        };

        var page = new Adw.PreferencesPage () {
            description = _("This connects Gmail mail only. Calendar and contacts need Online Accounts."),
        };

        var step1 = new Adw.PreferencesGroup () {
            title = _("1. Turn on 2-Step Verification"),
            description = _("Google offers app passwords only when 2-Step Verification is on. Skip this step if it already is."),
        };
        step1.add (link_row (_("2-Step Verification"), "https://myaccount.google.com/signinoptions/twosv"));
        page.add (step1);

        var step2 = new Adw.PreferencesGroup () {
            title = _("2. Create an app password"),
            description = _("Call it “Letter”. Google shows a password of 16 letters: copy it."),
        };
        step2.add (link_row (_("App passwords"), "https://myaccount.google.com/apppasswords"));
        page.add (step2);

        var step3 = new Adw.PreferencesGroup () {
            title = _("3. Add the account"),
            description = _("Paste the app password here — not your Google password."),
        };
        this.app_email_row = new Adw.EntryRow () {
            title = _("Gmail address"),
            input_purpose = Gtk.InputPurpose.EMAIL,
        };
        this.app_password_row = new Adw.PasswordEntryRow () {
            title = _("App password"),
        };
        this.app_name_row = new Adw.EntryRow () {
            title = _("Your name"),
        };
        this.app_email_row.changed.connect (update_app_add_sensitive);
        this.app_password_row.changed.connect (update_app_add_sensitive);
        this.app_password_row.entry_activated.connect (() => {
            if (this.app_add_button.sensitive)
                save_app_password.begin ();
        });
        step3.add (this.app_email_row);
        step3.add (this.app_password_row);
        step3.add (this.app_name_row);
        page.add (step3);

        var toolbar = new Adw.ToolbarView () {
            content = page,
        };
        toolbar.add_top_bar (header);
        toolbar.add_top_bar (this.app_error_banner);
        return new Adw.NavigationPage (toolbar, _("App Password")) {
            tag = "gmail-app-password",
        };
    }

    private Adw.ActionRow link_row (string title, string uri) {
        var row = new Adw.ActionRow () {
            title = title,
            subtitle = _("Opens in your browser"),
            activatable = true,
        };
        row.add_suffix (new Gtk.Image.from_icon_name (Utils.icon ("letter-external-link-symbolic")));
        row.activated.connect (() => {
            var parent = get_root () as Gtk.Window;
            new Gtk.UriLauncher (uri).launch.begin (parent, null);
        });
        return row;
    }

    /* Google shows the password in four groups of four. */
    private static string app_password_text (string raw) {
        var b = new StringBuilder ();
        foreach (unowned string part in raw.split_set (" \t\n"))
            b.append (part);
        return b.str;
    }

    private void update_app_add_sensitive () {
        if (this.app_error_banner != null)
            this.app_error_banner.revealed = false;
        var email = this.app_email_row.text.strip ();
        this.app_add_button.sensitive = !this.busy
            && email.index_of_char ('@') > 0
            && app_password_text (this.app_password_row.text).length > 0;
    }

    private void show_app_error (string message) {
        this.app_error_banner.title = message;
        this.app_error_banner.revealed = true;
    }

    private async void save_app_password () {
        if (this.busy)
            return;
        var email = this.app_email_row.text.strip ();
        var password = app_password_text (this.app_password_row.text);
        var name = this.app_name_row.text.strip ();
        if (name.length == 0)
            name = email;

        this.busy = true;
        update_app_add_sensitive ();
        this.app_add_button.label = _("Checking…");

        Error? verify_error = null;
        var pass_copy = password;
        SourceFunc resume = save_app_password.callback;
        new Thread<void*> ("letter-gmail-verify", () => {
            try {
                IdentityMailVerify.verify_password (
                    email, pass_copy, "imap.gmail.com", 993, "smtp.gmail.com", 465
                );
            } catch (Error e) {
                verify_error = e;
            }
            Idle.add (() => {
                resume ();
                return Source.REMOVE;
            });
            return null;
        });
        yield;

        if (verify_error != null) {
            this.busy = false;
            this.app_add_button.label = _("Add");
            update_app_add_sensitive ();
            show_app_error (explain_gmail (verify_error));
            Secret.password_wipe (password);
            return;
        }

        try {
            var catalog = IdentityCatalog.load ();
            var acc = catalog.add_gmail_app_password (email, name);
            catalog.save ();
            IdentitySecrets.store_password (
                acc.id,
                _("Letter mail: %s").printf (email),
                password
            );
            Secret.password_wipe (password);
            account_added (acc.id);
            close ();
        } catch (Error e) {
            this.busy = false;
            this.app_add_button.label = _("Add");
            update_app_add_sensitive ();
            show_app_error (e.message);
            Secret.password_wipe (password);
        }
    }

    private static string explain_gmail (Error e) {
        var up = (e.message ?? "").up ();
        if (up.contains ("AUTHENTICATIONFAILED") || up.contains ("INVALID CREDENTIALS")
            || up.contains ("APPLICATION-SPECIFIC") || up.contains ("BADCREDENTIALS")
            || up.contains ("535") || up.contains ("LOGIN FAILED")) {
            return _("Google refused the password. Paste the 16-letter app password, not your Google password, and check that 2-Step Verification is on.");
        }
        return IdentityMailVerify.explain (e);
    }

    private async void start_oauth (string provider) {
        if (this.busy)
            return;

        if (provider == "google"
            && (IdentityOAuth.google_client_id () == null
                || IdentityOAuth.google_client_secret () == null)) {
            var alert = new Adw.AlertDialog (
                _("Google OAuth credentials missing"),
                _("Create a Google Cloud Desktop OAuth client, then set LETTER_GOOGLE_CLIENT_ID and LETTER_GOOGLE_CLIENT_SECRET (both shown on the client page). Add yourself as an OAuth test user. IMAP remains available for Fastmail and similar hosts.")
            );
            alert.add_response ("ok", _("OK"));
            alert.add_response ("imap", _("Use IMAP instead"));
            alert.set_response_appearance ("imap", Adw.ResponseAppearance.SUGGESTED);
            alert.response.connect ((response) => {
                if (response == "imap")
                    open_imap_page ();
            });
            alert.present (this);
            return;
        }
        if (provider == "microsoft" && IdentityOAuth.microsoft_client_id () == null) {
            var alert = new Adw.AlertDialog (
                _("Microsoft client id missing"),
                _("Register a Letter Azure public client named “Letter E-mail Client” (personal + work accounts), add redirect http://127.0.0.1:8743/letter-oauth, then set LETTER_MS_CLIENT_ID. See PLATFORM-MS-AZURE-APP.md. Hotmail needs no IT; work M365 uses the same Client ID later. LETTER_MS_MAIL=graph enables the Graph engine (opt-in).")
            );
            alert.add_response ("ok", _("OK"));
            alert.add_response ("imap", _("Use IMAP instead"));
            alert.set_response_appearance ("imap", Adw.ResponseAppearance.SUGGESTED);
            alert.response.connect ((response) => {
                if (response == "imap")
                    open_imap_page ();
            });
            alert.present (this);
            return;
        }

        this.busy = true;
        var wait = new Adw.AlertDialog (
            provider == "google" ? _("Sign in with Google") : _("Sign in with Microsoft"),
            _("Complete sign-in in your browser. Letter is waiting for the redirect…")
        );
        wait.add_response ("cancel", _("Cancel"));
        wait.default_response = "cancel";
        var cancellable = new Cancellable ();
        wait.response.connect (() => cancellable.cancel ());
        wait.present (this);

        try {
            var oauth = new IdentityOAuth ();
            IdentityOAuthProfile profile;
            if (provider == "google")
                profile = yield oauth.sign_in_google (cancellable);
            else
                profile = yield oauth.sign_in_microsoft (cancellable);

            wait.force_close ();

            var catalog = IdentityCatalog.load ();
            IdentityAccount acc;
            if (provider == "google") {
                acc = catalog.add_oauth_google (
                    profile.email,
                    profile.display_name ?? profile.email
                );
            } else {
                acc = catalog.add_oauth_microsoft (
                    profile.email,
                    profile.display_name ?? profile.email
                );
                if (IdentityOAuth.microsoft_mail_uses_graph ())
                    acc.graph_scope_stamp = IdentityOAuth.graph_scope_for_token (profile.tokens.access_token);
            }
            catalog.save ();
            IdentitySecrets.store_oauth_tokens (
                acc.id,
                _("Letter OAuth: %s").printf (profile.email),
                profile.tokens
            );
            if (provider == "microsoft" && IdentityOAuth.microsoft_mail_uses_graph ()) {
                IdentitySecrets.store_oauth_tokens (
                    IdentityOAuth.graph_secret_id (acc.id),
                    _("Letter OAuth Graph: %s").printf (profile.email),
                    profile.tokens
                );
            }
            account_added (acc.id);
            close ();
        } catch (Error e) {
            wait.force_close ();
            this.busy = false;
            if (e is IOError.CANCELLED || e is IdentityOAuthError.CANCELLED)
                return;
            var err = new Adw.AlertDialog (_("Could not sign in"), e.message);
            err.add_response ("ok", _("OK"));
            err.present (this);
            warning ("Identity OAuth %s failed: %s", provider, e.message);
        }
    }

    private void clear_error () {
        if (this.error_banner == null)
            return;
        this.error_banner.revealed = false;
        this.error_banner.title = "";
    }

    private void show_error (string message) {
        this.error_banner.title = message;
        this.error_banner.revealed = true;
    }

    private void on_email_changed () {
        clear_error ();
        var email = this.email_row.text.strip ();
        if (is_oauth_consumer_domain (email_domain (email))) {
            show_error (_("Gmail and Outlook are added with Sign in with Google / Microsoft — not IMAP password. Go back and choose Google or Microsoft, or use an IMAP provider."));
            this.add_button.sensitive = false;
            return;
        }
        if (!this.presets_locked)
            apply_provider_presets (email);
        update_add_sensitive ();
    }

    private void update_add_sensitive () {
        var email = this.email_row.text.strip ();
        var pass = this.password_row.text;
        var host = this.imap_host_row.text.strip ();
        this.add_button.sensitive = !this.busy
            && email.index_of_char ('@') > 0
            && pass.length > 0
            && host.length > 0
            && !is_oauth_consumer_domain (email_domain (email));
    }

    private static string email_domain (string email) {
        var at = email.last_index_of_char ('@');
        if (at <= 0 || at + 1 >= email.length)
            return "";
        return email.substring (at + 1).down ();
    }

    /** Consumer Google / Microsoft — native OAuth only in product UX. */
    private static bool is_oauth_consumer_domain (string domain) {
        if (domain.length == 0)
            return false;
        if (domain == "gmail.com" || domain == "googlemail.com")
            return true;
        if (domain == "outlook.com" || domain == "hotmail.com"
            || domain == "live.com" || domain == "msn.com")
            return true;
        return false;
    }

    private void apply_provider_presets (string email) {
        var domain = email_domain (email);
        if (domain.length == 0 || !domain_ready (domain))
            return;
        if (is_oauth_consumer_domain (domain))
            return;

        string imap_host;
        uint imap_port = 993;
        string smtp_host;
        uint smtp_port = 465;

        if (domain == "fastmail.com" || domain.has_suffix (".fastmail.com")) {
            imap_host = "imap.fastmail.com";
            smtp_host = "smtp.fastmail.com";
            smtp_port = 465;
        } else if (domain == "mailbox.org" || domain.has_suffix (".mailbox.org")) {
            imap_host = "imap.mailbox.org";
            smtp_host = "smtp.mailbox.org";
            smtp_port = 465;
        } else if (domain == "migadu.com" || domain.has_suffix (".migadu.com")) {
            imap_host = "imap.migadu.com";
            smtp_host = "smtp.migadu.com";
            smtp_port = 465;
        } else if (domain.has_suffix ("yahoo.com") || domain == "ymail.com") {
            imap_host = "imap.mail.yahoo.com";
            smtp_host = "smtp.mail.yahoo.com";
        } else if (domain == "icloud.com" || domain == "me.com" || domain == "mac.com") {
            imap_host = "imap.mail.me.com";
            smtp_host = "smtp.mail.me.com";
            smtp_port = 587;
        } else if (domain.index_of_char ('.') < 0) {
            return;
        } else {
            imap_host = "imap." + domain;
            smtp_host = "smtp." + domain;
        }

        this.presets_locked = true;
        if (!this.user_touched)
            this.user_row.text = email;
        this.imap_host_row.text = imap_host;
        this.imap_port_row.value = imap_port;
        this.smtp_host_row.text = smtp_host;
        this.smtp_port_row.value = smtp_port;
        if (!this.name_touched)
            this.name_row.text = email;
        this.presets_locked = false;
    }

    private static bool domain_ready (string domain) {
        if (domain == "fastmail.com" || domain.has_suffix (".fastmail.com")
            || domain == "mailbox.org" || domain.has_suffix (".mailbox.org")
            || domain == "migadu.com" || domain.has_suffix (".migadu.com")
            || domain == "ymail.com"
            || domain == "icloud.com" || domain == "me.com" || domain == "mac.com")
            return true;
        if (domain.has_suffix ("yahoo.com"))
            return true;
        return domain.index_of_char ('.') > 0;
    }

    private async void save () {
        if (this.busy)
            return;

        var email = this.email_row.text.strip ();
        var password = this.password_row.text;
        var name = this.name_row.text.strip ();
        if (name.length == 0)
            name = email;
        var user = this.user_row.text.strip ();
        if (user.length == 0)
            user = email;
        var imap_host = this.imap_host_row.text.strip ();
        var imap_port = (uint) this.imap_port_row.value;
        var smtp_host = this.smtp_host_row.text.strip ();
        if (smtp_host.length == 0)
            smtp_host = null;
        var smtp_port = (uint) this.smtp_port_row.value;

        if (is_oauth_consumer_domain (email_domain (email))) {
            show_error (_("Gmail and Outlook are not added with IMAP password. Choose Google or Microsoft on the previous screen when available."));
            return;
        }

        if (email.index_of_char ('@') <= 0 || password.length == 0 || imap_host.length == 0) {
            show_error (_("Enter email, password, and IMAP host."));
            return;
        }
        var smtp_resolved = IdentityMailVerify.resolve_smtp_host (smtp_host, imap_host);
        if (smtp_resolved.length == 0) {
            show_error (_("Enter an SMTP host."));
            return;
        }

        clear_error ();
        this.busy = true;
        update_add_sensitive ();
        this.add_button.label = _("Checking…");

        Error? verify_error = null;
        var login_user = user;
        var pass_copy = password;
        var i_host = imap_host;
        var i_port = (uint16) imap_port;
        var s_host = smtp_resolved;
        var s_port = (uint16) smtp_port;
        SourceFunc resume = save.callback;
        new Thread<void*> ("letter-identity-verify", () => {
            try {
                IdentityMailVerify.verify_password (
                    login_user, pass_copy, i_host, i_port, s_host, s_port
                );
            } catch (Error e) {
                verify_error = e;
            }
            Idle.add (() => {
                resume ();
                return Source.REMOVE;
            });
            return null;
        });
        yield;

        if (verify_error != null) {
            this.busy = false;
            this.add_button.label = _("Add");
            update_add_sensitive ();
            show_error (IdentityMailVerify.explain (verify_error));
            warning ("Identity verify failed for %s imap=%s:%u smtp=%s:%u: %s",
                login_user, i_host, i_port, s_host, s_port, verify_error.message);
            Secret.password_wipe (pass_copy);
            return;
        }

        try {
            var catalog = IdentityCatalog.load ();
            var acc = catalog.add_imap (
                email,
                name,
                user,
                imap_host,
                imap_port,
                true,
                smtp_resolved,
                smtp_port,
                true
            );
            catalog.save ();
            IdentitySecrets.store_password (
                acc.id,
                _("Letter mail: %s").printf (email),
                password
            );
            Secret.password_wipe (password);
            Secret.password_wipe (pass_copy);
            account_added (acc.id);
            close ();
        } catch (Error e) {
            this.busy = false;
            this.add_button.label = _("Add");
            update_add_sensitive ();
            show_error (e.message);
            Secret.password_wipe (pass_copy);
        }
    }
}
