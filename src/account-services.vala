/**
 * “Use this account for”: Mail, Calendars, Contacts switches of one Letter
 * account. Shown after an account is added and in its Edit dialog. Only what
 * Letter's engine can sync for the provider is listed; what is turned off in
 * Online Accounts is shown off and cannot be turned on here. The last switch
 * on cannot be turned off: removing the account is how to stop using it.
 */
public class Mail.AccountServicesGroup : Adw.PreferencesGroup {
    /* A switch the user moved (not set_active). */
    public signal void toggled (AccountService service, bool on);

    private Adw.SwitchRow mail_row;
    private Adw.SwitchRow? calendar_row;
    private Adw.SwitchRow? contacts_row;
    private bool quiet;

    public AccountServicesGroup (bool offers_calendar_contacts,
                                 bool mail, bool calendar, bool contacts,
                                 bool goa_mail_off, bool goa_calendar_off, bool goa_contacts_off) {
        this.title = _("Use This Account For");
        this.description = _("Letter syncs only what is turned on here. To stop using the account altogether, remove it.");
        this.mail_row = add_switch (AccountService.MAIL, _("Mail"), "mail-unread-symbolic", mail, goa_mail_off);
        if (offers_calendar_contacts) {
            this.calendar_row = add_switch (AccountService.CALENDAR, _("Calendars"),
                "x-office-calendar-symbolic", calendar, goa_calendar_off);
            this.contacts_row = add_switch (AccountService.CONTACTS, _("Contacts"),
                "avatar-default-symbolic", contacts, goa_contacts_off);
        }
        update_guard ();
    }

    public bool mail_on {
        get { return this.mail_row.active; }
    }

    public bool calendar_on {
        get { return this.calendar_row != null && this.calendar_row.active; }
    }

    public bool contacts_on {
        get { return this.contacts_row != null && this.contacts_row.active; }
    }

    /* Put a switch back (the change was cancelled) without toggled. */
    public void set_active (AccountService service, bool on) {
        var row = row_for (service);
        if (row == null)
            return;
        this.quiet = true;
        row.active = on;
        this.quiet = false;
        update_guard ();
    }

    private Adw.SwitchRow add_switch (AccountService service, string title, string icon, bool on, bool goa_off) {
        var row = new Adw.SwitchRow () {
            title = title,
            active = on && !goa_off,
            sensitive = !goa_off,
        };
        row.set_data<bool> ("goa-off", goa_off);
        if (goa_off)
            row.subtitle = _("Turned off in Online Accounts");
        row.add_prefix (new Gtk.Image.from_icon_name (Utils.icon (icon)));
        row.notify["active"].connect (() => {
            update_guard ();
            if (!this.quiet)
                toggled (service, row.active);
        });
        add (row);
        return row;
    }

    private Adw.SwitchRow? row_for (AccountService service) {
        switch (service) {
        case AccountService.MAIL:
            return this.mail_row;
        case AccountService.CALENDAR:
            return this.calendar_row;
        default:
            return this.contacts_row;
        }
    }

    /* The only switch on stays on. */
    private void update_guard () {
        Adw.SwitchRow?[] rows = { this.mail_row, this.calendar_row, this.contacts_row };
        var on = 0;
        foreach (var row in rows) {
            if (row != null && row.active)
                on++;
        }
        foreach (var row in rows) {
            if (row == null || row.get_data<bool> ("goa-off"))
                continue;
            row.sensitive = !(row.active && on == 1);
        }
    }
}
