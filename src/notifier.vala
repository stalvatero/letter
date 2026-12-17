public class Mail.Notifier : Object {
    public signal void activated (string kind, string token);
    public signal void fallback (string title, string body, string token, bool actions, bool sound);
    /* Calendar reminders: kind is "view" or "snooze". */
    public signal void event_activated (string kind, string token);
    public signal void event_fallback (string title, string body, string token);

    private DBusConnection? bus;
    /* Host org.freedesktop.Notifications (GNOME Shell, Plasma, Cinnamon).
     * Absent inside Flatpak: the sandbox cannot see the host daemon, and the
     * desktop portal is the path that actually shows the bubble. */
    private bool fdo_ready;
    private uint action_sub;
    private uint closed_sub;
    private HashTable<string, string> token_by_id;
    private HashTable<string, uint32> nid_by_token;
    private HashTable<string, string> token_by_key;
    private Settings settings;

    construct {
        this.token_by_id = new HashTable<string, string> (str_hash, str_equal);
        this.nid_by_token = new HashTable<string, uint32> (str_hash, str_equal);
        this.token_by_key = new HashTable<string, string> (str_hash, str_equal);
        this.settings = new Settings (Config.APP_ID);
    }

    public async void start () {
        if (this.bus != null)
            return;

        try {
            this.bus = yield Bus.get (BusType.SESSION, null);
        } catch (Error e) {
            warning ("Notifications bus: %s", e.message);
            return;
        }

        this.fdo_ready = yield fdo_service_available ();
        if (!this.fdo_ready) {
            Utils.sync_log ("notifications via desktop portal");
            return;
        }

        Utils.sync_log ("notifications via org.freedesktop.Notifications");
        this.action_sub = this.bus.signal_subscribe (
            null,
            "org.freedesktop.Notifications",
            "ActionInvoked",
            "/org/freedesktop/Notifications",
            null,
            DBusSignalFlags.NONE,
            on_action_invoked
        );
        this.closed_sub = this.bus.signal_subscribe (
            null,
            "org.freedesktop.Notifications",
            "NotificationClosed",
            "/org/freedesktop/Notifications",
            null,
            DBusSignalFlags.NONE,
            on_notification_closed
        );
    }

    public string remember (string token) {
        var key = notification_key (token);
        this.token_by_key.set (key, token);
        return key;
    }

    public string resolve (string key_or_token) {
        if (key_or_token.contains ("\x1f"))
            return key_or_token;
        return this.token_by_key.get (key_or_token) ?? key_or_token;
    }

    public void show_new_mail (string title, string body, string token, bool sound = true) {
        remember (token);
        send (title, body, token, true, sound);
    }

    public void show_more (string title, string body, string token, bool sound = false) {
        remember (token);
        send (title, body, token, false, sound);
    }

    public void withdraw (string token) {
        var nid = this.nid_by_token.get (token);
        this.nid_by_token.remove (token);
        this.token_by_id.remove (nid.to_string ());
        if (this.bus == null || nid == 0)
            return;

        this.bus.call.begin (
            "org.freedesktop.Notifications",
            "/org/freedesktop/Notifications",
            "org.freedesktop.Notifications",
            "CloseNotification",
            new Variant.tuple (new Variant[] { new Variant.uint32 (nid) }),
            null,
            DBusCallFlags.NONE,
            -1,
            null,
            null
        );
    }

    /* A calendar reminder, apart from mail: its own source name (so Plasma
     * groups it on its own), no timeout (the desktop decides whether that
     * means "stays until dismissed"), View and Snooze. */
    public void show_event (string title, string body, string token) {
        if (this.bus == null || !this.fdo_ready) {
            event_fallback (title, body, token);
            return;
        }
        var hints = new VariantBuilder (new VariantType ("a{sv}"));
        /* Cinnamon hides every bubble after its timeout but a critical one,
         * whatever expire_timeout says. Elsewhere expire_timeout 0 does it,
         * and critical would also break through Do Not Disturb. */
        hints.add ("{sv}", "urgency", new Variant.byte (Utils.is_cinnamon_session () ? 2 : 1));
        hints.add ("{sv}", "category", new Variant.string ("x-letter.calendar.reminder"));
        hints.add ("{sv}", "image-path", new Variant.string ("x-office-calendar"));
        add_sound_hint (hints, true, "event-notification-sound");
        string[] action_list = {
            "default", _("View"),
            "view", _("View"),
            "snooze", _("Snooze"),
        };
        var replaces = this.nid_by_token.get (token);
        var parameters = new Variant.tuple (new Variant[] {
            new Variant.string (_("Calendar event – %s").printf (Utils.app_display_name ())),
            new Variant.uint32 (replaces),
            new Variant.string ("x-office-calendar"),
            new Variant.string (title),
            new Variant.string (body),
            new Variant.strv (action_list),
            hints.end (),
            new Variant.int32 (0)
        });
        this.bus.call.begin (
            "org.freedesktop.Notifications",
            "/org/freedesktop/Notifications",
            "org.freedesktop.Notifications",
            "Notify",
            parameters,
            new VariantType ("(u)"),
            DBusCallFlags.NONE,
            5000,
            null,
            (obj, res) => {
                try {
                    var reply = this.bus.call.end (res);
                    uint32 id = 0;
                    reply.get ("(u)", out id);
                    this.token_by_id.set (id.to_string (), token);
                    this.nid_by_token.set (token, id);
                } catch (Error e) {
                    warning ("Could not send reminder: %s", e.message);
                    event_fallback (title, body, token);
                }
            }
        );
    }

    public static bool is_event_token (string token) {
        return token.has_prefix ("event\x1f");
    }

    private void send (string title, string body, string token, bool actions, bool sound) {
        /* Portal path (GApplication notifications). No D-Bus error: the host
         * notification name is simply not on this bus. */
        if (this.bus == null || !this.fdo_ready) {
            fallback (title, body, token, actions, sound);
            return;
        }

        string[] action_list;
        if (actions) {
            action_list = {
                "default", _("Open"),
                "archive", _("Archive"),
                "delete", _("Delete")
            };
        } else {
            action_list = {
                "default", _("Open")
            };
        }

        var hints = new VariantBuilder (new VariantType ("a{sv}"));
        hints.add ("{sv}", "urgency", new Variant.byte (1));
        hints.add ("{sv}", "category", new Variant.string ("email.arrived"));
        hints.add ("{sv}", "desktop-entry", new Variant.string (Config.APP_ID));
        add_sound_hint (hints, sound);

        var replaces = this.nid_by_token.get (token);
        var parameters = new Variant.tuple (new Variant[] {
            new Variant.string (Utils.app_display_name ()),
            new Variant.uint32 (replaces),
            new Variant.string (Config.APP_ID),
            new Variant.string (title),
            new Variant.string (body),
            new Variant.strv (action_list),
            hints.end (),
            new Variant.int32 (-1)
        });

        this.bus.call.begin (
            "org.freedesktop.Notifications",
            "/org/freedesktop/Notifications",
            "org.freedesktop.Notifications",
            "Notify",
            parameters,
            new VariantType ("(u)"),
            DBusCallFlags.NONE,
            5000,
            null,
            (obj, res) => {
                try {
                    var reply = this.bus.call.end (res);
                    uint32 id = 0;
                    reply.get ("(u)", out id);
                    this.token_by_id.set (id.to_string (), token);
                    this.nid_by_token.set (token, id);
                    Utils.sync_log ("notification id=%u “%s”".printf (id, title));
                } catch (Error e) {
                    warning ("Could not send notification: %s", e.message);
                    fallback (title, body, token, actions, sound);
                }
            }
        );
    }

    private async bool fdo_service_available () {
        if (this.bus == null)
            return false;

        const string NAME = "org.freedesktop.Notifications";
        try {
            var owned = yield this.bus.call (
                "org.freedesktop.DBus",
                "/org/freedesktop/DBus",
                "org.freedesktop.DBus",
                "NameHasOwner",
                new Variant ("(s)", NAME),
                new VariantType ("(b)"),
                DBusCallFlags.NONE,
                -1,
                null
            );
            if (owned.get_child_value (0).get_boolean ())
                return true;

            var listed = yield this.bus.call (
                "org.freedesktop.DBus",
                "/org/freedesktop/DBus",
                "org.freedesktop.DBus",
                "ListActivatableNames",
                null,
                new VariantType ("(as)"),
                DBusCallFlags.NONE,
                -1,
                null
            );
            var names = listed.get_child_value (0).get_strv ();
            foreach (unowned string entry in names) {
                if (entry == NAME)
                    return true;
            }
        } catch (Error e) {
            debug ("Notification service probe: %s", e.message);
        }
        return false;
    }

    private void add_sound_hint (VariantBuilder hints, bool sound, string key = "notification-sound") {
        var choice = this.settings.get_string (key);
        if (!sound || choice == "none") {
            hints.add ("{sv}", "suppress-sound", new Variant.boolean (true));
            return;
        }

        /* Flatpak: play in-process. The host notification daemon cannot read
         * /app/share/sounds/… if we pass sound-file, and theme lookup inside
         * the sandbox needs the bundled freedesktop theme. */
        if (Utils.running_in_flatpak ()) {
            hints.add ("{sv}", "suppress-sound", new Variant.boolean (true));
            Utils.play_notification_sound (choice);
            return;
        }

        var path = Utils.notification_sound_filename (choice);
        if (path != null && (Utils.notification_sound_is_file (choice) || choice == Utils.REMINDER_SOUND)) {
            hints.add ("{sv}", "sound-file", new Variant.string (path));
            return;
        }

        var name = choice.length > 0 ? choice : Utils.NOTIFICATION_SOUND_DEFAULT;
        hints.add ("{sv}", "sound-name", new Variant.string (name));
    }

    private void on_action_invoked (
        DBusConnection connection,
        string? sender_name,
        string object_path,
        string interface_name,
        string signal_name,
        Variant parameters
    ) {
        uint32 id = 0;
        string action = "";
        parameters.get ("(us)", out id, out action);
        var token = this.token_by_id.get (id.to_string ());
        if (token == null)
            return;

        if (is_event_token (token)) {
            event_activated (action == "snooze" ? "snooze" : "view", token);
            return;
        }

        string kind = "open";
        if (action == "archive")
            kind = "archive";
        else if (action == "delete")
            kind = "delete";
        activated (kind, token);
    }

    private void on_notification_closed (
        DBusConnection connection,
        string? sender_name,
        string object_path,
        string interface_name,
        string signal_name,
        Variant parameters
    ) {
        uint32 id = 0;
        uint32 reason = 0;
        parameters.get ("(uu)", out id, out reason);
        var token = this.token_by_id.get (id.to_string ());
        this.token_by_id.remove (id.to_string ());
        if (token != null)
            this.nid_by_token.remove (token);
    }

    private static string notification_key (string token) {
        return "mail-%08x".printf ((uint) token.hash ());
    }
}
