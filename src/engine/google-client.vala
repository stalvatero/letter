/**
 * Google Calendar API v3 (REST + JSON) for Letter's engine.
 *
 * The access token comes from GNOME Online Accounts: its Google client asks
 * for the calendar scope, and the Calendar API is enabled on it. Read side
 * only for now; events come back as LetterGraph.GraphEvent so the calendar
 * view keeps one event model for every provider.
 *
 * Sync helpers for worker threads, same MainLoop + Soup pattern as Graph.
 */
public errordomain LetterGoogle.ApiError {
    HTTP,
    JSON
}

/* A calendar of the account, plus the reminder its events use by default. */
public class LetterGoogle.Calendar : LetterGraph.GraphCalendar {
    /* Minutes before the start, -1 when the calendar sets none. */
    public int default_reminder = -1;
}

public class LetterGoogle.Client : Object {
    private const string API = "https://www.googleapis.com/calendar/v3";

    private Soup.Session session;
    private string access_token;

    public Client (string access_token) {
        this.access_token = access_token;
        this.session = new Soup.Session ();
        this.session.timeout = 60;
    }

    /** Every calendar in the user's list (own, subscribed, shared). */
    public GenericArray<Calendar> list_calendars_sync (Cancellable? cancellable = null) throws Error {
        var list = new GenericArray<Calendar> ();
        string? page = null;
        do {
            var url = API + "/users/me/calendarList?maxResults=250";
            if (page != null)
                url += "&pageToken=" + Uri.escape_string (page, null, false);
            var obj = get_json_sync (url, cancellable);
            foreach (var node in items (obj)) {
                var o = node.get_object ();
                var id = text (o, "id");
                if (id.length == 0 || (o.has_member ("deleted") && o.get_boolean_member ("deleted")))
                    continue;
                var role = text (o, "accessRole");
                var name = text (o, "summaryOverride");
                if (name.length == 0)
                    name = text (o, "summary");
                var color = text (o, "backgroundColor");
                list.add (new Calendar () {
                    id = id,
                    name = name.length > 0 ? name : id,
                    color = color.length > 0 ? color : "#4285f4",
                    can_edit = role == "owner" || role == "writer",
                    is_default = o.has_member ("primary") && o.get_boolean_member ("primary"),
                    owner_address = role == "owner" ? "" : id,
                    default_reminder = popup_minutes (o, "defaultReminders"),
                });
            }
            page = text (obj, "nextPageToken");
            if (page.length == 0)
                page = null;
        } while (page != null);
        return list;
    }

    /**
     * Events of one calendar touching [time_min, time_max), repeating events
     * expanded into their occurrences (series id in series_id).
     */
    public void list_events_sync (
        Calendar calendar,
        string time_min,
        string time_max,
        GenericArray<LetterGraph.GraphEvent> into,
        Cancellable? cancellable = null
    ) throws Error {
        string? page = null;
        do {
            var url = "%s/calendars/%s/events?singleEvents=true&maxResults=2500&timeMin=%s&timeMax=%s".printf (
                API,
                Uri.escape_string (calendar.id, null, false),
                Uri.escape_string (time_min, null, false),
                Uri.escape_string (time_max, null, false)
            );
            if (page != null)
                url += "&pageToken=" + Uri.escape_string (page, null, false);
            var obj = get_json_sync (url, cancellable);
            foreach (var node in items (obj)) {
                var hit = event_from_json (node.get_object (), calendar);
                if (hit != null)
                    into.add (hit);
            }
            page = text (obj, "nextPageToken");
            if (page.length == 0)
                page = null;
        } while (page != null);
    }

    internal static LetterGraph.GraphEvent? event_from_json (Json.Object o, Calendar calendar) {
        if (text (o, "status") == "cancelled")
            return null;
        var id = text (o, "id");
        if (id.length == 0)
            return null;
        bool all_day;
        var start = clock (o, "start", out all_day);
        bool end_all_day;
        var end = clock (o, "end", out end_all_day);
        if (start == null || end == null)
            return null;
        /* Letter's all-day events end a minute before the next midnight. */
        if (all_day)
            end = end.add_minutes (-1);
        if (end.compare (start) < 0)
            end = start;

        var reminder = -1;
        if (o.has_member ("reminders") && o.get_member ("reminders").get_node_type () == Json.NodeType.OBJECT) {
            var r = o.get_object_member ("reminders");
            if (r.has_member ("useDefault") && r.get_boolean_member ("useDefault"))
                reminder = calendar.default_reminder;
            else
                reminder = popup_minutes (r, "overrides");
        }

        var organizer = "";
        var is_organizer = true;
        if (o.has_member ("organizer") && o.get_member ("organizer").get_node_type () == Json.NodeType.OBJECT) {
            var org = o.get_object_member ("organizer");
            organizer = person_text (org);
            /* Google sends "self" only when it is true. */
            is_organizer = org.has_member ("self") && org.get_boolean_member ("self");
        }

        string my_response;
        var attendees = attendees_text (o, out my_response);
        var title = text (o, "summary").strip ();
        return new LetterGraph.GraphEvent () {
            id = id,
            calendar_id = calendar.id,
            title = title.length > 0 ? title : _("Event"),
            start_unix = start.to_unix (),
            end_unix = end.to_unix (),
            all_day = all_day,
            location = text (o, "location").strip (),
            notes = plain_text (text (o, "description")),
            reminder = reminder,
            show_as = text (o, "transparency") == "transparent" ? "free" : "busy",
            series_id = text (o, "recurringEventId"),
            attendees = attendees,
            organizer = organizer,
            is_organizer = is_organizer,
            my_response = my_response,
            ical_uid = text (o, "iCalUID"),
        };
    }

    /* {"dateTime": RFC 3339} for timed events, {"date": "YYYY-MM-DD"} for
     * all-day ones (a day, not an instant: local midnight). */
    private static DateTime? clock (Json.Object parent, string member, out bool all_day) {
        all_day = false;
        if (!parent.has_member (member) || parent.get_member (member).get_node_type () != Json.NodeType.OBJECT)
            return null;
        var c = parent.get_object_member (member);
        var when = text (c, "dateTime");
        if (when.length > 0) {
            var parsed = new DateTime.from_iso8601 (when, new TimeZone.utc ());
            return parsed != null ? parsed.to_local () : null;
        }
        var date = text (c, "date");
        int year = 0, month = 0, day = 0;
        if (date.length != 10
            || !int.try_parse (date.substring (0, 4), out year, null, 10)
            || !int.try_parse (date.substring (5, 2), out month, null, 10)
            || !int.try_parse (date.substring (8, 2), out day, null, 10))
            return null;
        all_day = true;
        return new DateTime.local (year, month, day, 0, 0, 0);
    }

    /* Smallest popup reminder in a reminders list, -1 when there is none. */
    private static int popup_minutes (Json.Object o, string member) {
        if (!o.has_member (member) || o.get_member (member).get_node_type () != Json.NodeType.ARRAY)
            return -1;
        var best = -1;
        foreach (var node in o.get_array_member (member).get_elements ()) {
            if (node.get_node_type () != Json.NodeType.OBJECT)
                continue;
            var r = node.get_object ();
            if (text (r, "method") != "popup" || !r.has_member ("minutes"))
                continue;
            var minutes = (int) r.get_int_member ("minutes");
            if (best < 0 || minutes < best)
                best = minutes;
        }
        return best;
    }

    /* Same compact list Graph events carry: [{"name","email","type","response"}].
     * The organizer is not an attendee here; "self" gives the user's answer. */
    private static string attendees_text (Json.Object o, out string my_response) {
        my_response = "";
        if (!o.has_member ("attendees") || o.get_member ("attendees").get_node_type () != Json.NodeType.ARRAY)
            return "";
        var list = new Json.Array ();
        foreach (var node in o.get_array_member ("attendees").get_elements ()) {
            if (node.get_node_type () != Json.NodeType.OBJECT)
                continue;
            var a = node.get_object ();
            var response = response_word (text (a, "responseStatus"));
            if (a.has_member ("self") && a.get_boolean_member ("self"))
                my_response = response;
            if (a.has_member ("organizer") && a.get_boolean_member ("organizer"))
                continue;
            if (a.has_member ("resource") && a.get_boolean_member ("resource"))
                continue;
            var email = text (a, "email");
            if (email.length == 0)
                continue;
            var entry = new Json.Object ();
            entry.set_string_member ("name", text (a, "displayName"));
            entry.set_string_member ("email", email);
            entry.set_string_member ("type",
                a.has_member ("optional") && a.get_boolean_member ("optional") ? "optional" : "required");
            entry.set_string_member ("response", response);
            list.add_object_element (entry);
        }
        if (list.get_length () == 0)
            return "";
        var root = new Json.Node (Json.NodeType.ARRAY);
        root.set_array (list);
        var generator = new Json.Generator ();
        generator.set_root (root);
        return generator.to_data (null);
    }

    /* Google's answers in the words Graph uses. */
    private static string response_word (string google) {
        switch (google) {
        case "accepted":
            return "accepted";
        case "declined":
            return "declined";
        case "tentative":
            return "tentativelyAccepted";
        case "needsAction":
            return "notResponded";
        default:
            return "";
        }
    }

    private static string person_text (Json.Object p) {
        var name = text (p, "displayName");
        var address = text (p, "email");
        if (name.length > 0 && address.length > 0 && name.down () != address.down ())
            return "%s <%s>".printf (name, address);
        return address.length > 0 ? address : name;
    }

    /* Descriptions may be HTML: keep the words, one line per paragraph. */
    internal static string plain_text (string raw) {
        if (raw.index_of_char ('<') < 0)
            return raw.strip ();
        try {
            var breaks = new Regex ("<\\s*(br|/p|/div|/li)\\s*/?>", RegexCompileFlags.CASELESS);
            var tags = new Regex ("<[^>]*>");
            var text = tags.replace (breaks.replace (raw, -1, 0, "\n"), -1, 0, "");
            text = text.replace ("&nbsp;", " ").replace ("&lt;", "<").replace ("&gt;", ">")
                .replace ("&quot;", "\"").replace ("&#39;", "'").replace ("&amp;", "&");
            return text.strip ();
        } catch (RegexError e) {
            return raw.strip ();
        }
    }

    private static List<unowned Json.Node> items (Json.Object obj) {
        if (!obj.has_member ("items") || obj.get_member ("items").get_node_type () != Json.NodeType.ARRAY)
            return new List<unowned Json.Node> ();
        var result = new List<unowned Json.Node> ();
        foreach (unowned var node in obj.get_array_member ("items").get_elements ()) {
            if (node.get_node_type () == Json.NodeType.OBJECT)
                result.append (node);
        }
        return result;
    }

    private static string text (Json.Object o, string member) {
        if (!o.has_member (member))
            return "";
        var node = o.get_member (member);
        if (node == null || node.get_node_type () != Json.NodeType.VALUE || node.get_value_type () != typeof (string))
            return "";
        return node.get_string () ?? "";
    }

    private Json.Object get_json_sync (string url, Cancellable? cancellable) throws Error {
        var msg = new Soup.Message ("GET", url);
        msg.request_headers.append ("Authorization", "Bearer " + this.access_token);
        msg.request_headers.append ("Accept", "application/json");

        Bytes? bytes = null;
        Error? err = null;
        var loop = new MainLoop ();
        this.session.send_and_read_async.begin (msg, Priority.DEFAULT, cancellable, (obj, res) => {
            try {
                bytes = this.session.send_and_read_async.end (res);
            } catch (Error e) {
                err = e;
            }
            loop.quit ();
        });
        loop.run ();
        if (err != null)
            throw new ApiError.HTTP ("Google GET failed: %s".printf (err.message));
        if (bytes == null)
            throw new ApiError.HTTP ("Google GET returned an empty body");
        unowned uint8[] data = bytes.get_data ();
        if (msg.status_code < 200 || msg.status_code >= 300) {
            /* Soup bytes are not NUL-terminated: copy at most 300. */
            var cut = new StringBuilder ();
            cut.append_len ((string) data, data.length.clamp (0, 300));
            var body = cut.str;
            throw new ApiError.HTTP ("Google HTTP %u: %s".printf (msg.status_code, body.make_valid ()));
        }
        var parser = new Json.Parser ();
        try {
            parser.load_from_data ((string) data, data.length);
        } catch (Error e) {
            throw new ApiError.JSON ("Google JSON: %s".printf (e.message));
        }
        var root = parser.get_root ();
        if (root == null || root.get_node_type () != Json.NodeType.OBJECT)
            throw new ApiError.JSON ("Google response is not a JSON object");
        return root.get_object ();
    }
}
