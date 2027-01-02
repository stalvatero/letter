/**
 * Google Calendar API v3 (REST + JSON) for Letter's engine.
 *
 * The access token comes from GNOME Online Accounts: its Google client asks
 * for the calendar scope, and the Calendar API is enabled on it. Events come
 * back as LetterGraph.GraphEvent, and changes go out from the same fields
 * the pending journal keeps for Microsoft, so the calendar view keeps one
 * event model for every provider.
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
    /* Letter's event kind, in the event's private extended properties. */
    private const string KIND_KEY = "letterKind";
    /* Same marker the Graph client puts in front of HTML notes. */
    private const string HTML_NOTES = "\x1ehtml:";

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

        var kind = "";
        if (o.has_member ("extendedProperties") && o.get_member ("extendedProperties").get_node_type () == Json.NodeType.OBJECT) {
            var props = o.get_object_member ("extendedProperties");
            if (props.has_member ("private") && props.get_member ("private").get_node_type () == Json.NodeType.OBJECT)
                kind = text (props.get_object_member ("private"), KIND_KEY);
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
            kind = kind,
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

    /* ---------- series ---------- */

    /* The first event and rule of a series. The rule stays in Google's
     * words ("RRULE:…" lines): Mail.Recurrence.from_rrule reads it. */
    public LetterGraph.GraphSeries? get_series_sync (string calendar_id, string series_id,
                                                    Cancellable? cancellable = null) throws Error {
        var o = request_sync ("GET", event_url (calendar_id, series_id), null, cancellable);
        if (o == null || !o.has_member ("recurrence") || o.get_member ("recurrence").get_node_type () != Json.NodeType.ARRAY)
            return null;
        var lines = new StringBuilder ();
        foreach (var node in o.get_array_member ("recurrence").get_elements ()) {
            if (node.get_node_type () != Json.NodeType.VALUE)
                continue;
            if (lines.len > 0)
                lines.append_c ('\n');
            lines.append (node.get_string () ?? "");
        }
        bool all_day, end_all_day;
        var start = clock (o, "start", out all_day);
        var end = clock (o, "end", out end_all_day);
        if (start == null || end == null)
            return null;
        if (all_day)
            end = end.add_minutes (-1);
        return new LetterGraph.GraphSeries () {
            id = series_id,
            recurrence = lines.str,
            start_unix = start.to_unix (),
            end_unix = end.to_unix (),
            all_day = all_day,
            ical_uid = text (o, "iCalUID"),
        };
    }

    /* ---------- changes ---------- */

    /**
     * Creates (event_id null) or updates one event from the pending
     * journal's fields; returns the event's id. Guests get Google's mail.
     */
    public string save_event_sync (string calendar_id, string? event_id, Json.Object fields,
                                   Cancellable? cancellable = null) throws Error {
        Json.Object? current = null;
        /* A rule alone (a series cut short) must match the series' kind of
         * start; changed guests keep the answers they gave. */
        var needs_current = event_id != null
            && ((fields.has_member ("recurrence") && !fields.has_member ("start"))
                || fields.has_member ("attendees"));
        if (needs_current)
            current = request_sync ("GET", event_url (calendar_id, event_id), null, cancellable);
        var body = event_body (fields, current);
        var url = event_id == null
            ? "%s/calendars/%s/events?sendUpdates=all".printf (API, Uri.escape_string (calendar_id, null, false))
            : event_url (calendar_id, event_id) + "?sendUpdates=all";
        var saved = request_sync (event_id == null ? "POST" : "PATCH", url, body, cancellable);
        var id = saved != null ? text (saved, "id") : "";
        return id.length > 0 ? id : (event_id ?? "");
    }

    public void delete_event_sync (string calendar_id, string event_id, Cancellable? cancellable = null) throws Error {
        request_sync ("DELETE", event_url (calendar_id, event_id) + "?sendUpdates=all", null, cancellable);
    }

    /* The user's answer to an invitation: their own attendee entry changes,
     * and Google tells the organiser. */
    public void respond_sync (string calendar_id, string event_id, string response,
                              Cancellable? cancellable = null, bool notify = true) throws Error {
        var o = request_sync ("GET", event_url (calendar_id, event_id), null, cancellable);
        if (o == null || !o.has_member ("attendees") || o.get_member ("attendees").get_node_type () != Json.NodeType.ARRAY)
            throw new ApiError.HTTP ("Google event has no guests: HTTP 404 ");
        /* Only the user's own entry travels (attendeesOmitted): a guest
         * may change nothing else, and Google refuses the whole list on
         * events it keeps for guests (eventTypeRestriction). */
        var mine = new Json.Array ();
        foreach (var node in o.get_array_member ("attendees").get_elements ()) {
            if (node.get_node_type () != Json.NodeType.OBJECT)
                continue;
            var a = node.get_object ();
            if (a.has_member ("self") && a.get_boolean_member ("self") && text (a, "email").length > 0) {
                var entry = new Json.Object ();
                entry.set_string_member ("email", text (a, "email"));
                entry.set_string_member ("responseStatus", google_response (response));
                mine.add_object_element (entry);
            }
        }
        if (mine.get_length () == 0)
            throw new ApiError.HTTP ("Not invited to this Google event: HTTP 404 ");
        var body = new Json.Object ();
        body.set_boolean_member ("attendeesOmitted", true);
        body.set_array_member ("attendees", mine);
        request_sync ("PATCH", event_url (calendar_id, event_id) + (notify ? "?sendUpdates=all" : "?sendUpdates=none"),
            body, cancellable);
    }

    /* A mailed invitation put into a calendar as the copy Google keeps for
     * guests (events.import): created, or updated when the UID is known.
     * Google mails nobody. Returns the event's id. An invitation from an
     * unknown sender comes in hidden until it is answered: import it
     * unanswered, then answer (respond_sync) to show it. */
    public string import_event_sync (string calendar_id, Json.Object body,
                                     Cancellable? cancellable = null) throws Error {
        var url = "%s/calendars/%s/events/import".printf (API, Uri.escape_string (calendar_id, null, false));
        var saved = request_sync ("POST", url, body, cancellable);
        return saved != null ? text (saved, "id") : "";
    }

    /* An invitation mailed to the user, found by its iCalendar UID in the
     * main calendar, hidden ones included: Google keeps an invitation
     * from an unknown sender out of sight until it is answered. Null
     * when Google has not put it there. */
    public string? find_event_by_uid_sync (string uid, out string calendar_id,
                                           Cancellable? cancellable = null) throws Error {
        calendar_id = "primary";
        var url = "%s/calendars/primary/events?showHiddenInvitations=true&iCalUID=%s".printf (API,
            Uri.escape_string (uid, null, false));
        var obj = request_sync ("GET", url, null, cancellable);
        if (obj == null)
            return null;
        foreach (var node in items (obj)) {
            var id = text (node.get_object (), "id");
            if (id.length > 0)
                return id;
        }
        return null;
    }

    /* Calendar API words for Letter's (Graph's) answers. */
    private static string google_response (string response) {
        switch (response) {
        case "accept":
        case "accepted":
            return "accepted";
        case "decline":
        case "declined":
            return "declined";
        case "tentativelyAccept":
        case "tentativelyAccepted":
        case "tentative":
            return "tentative";
        default:
            return "needsAction";
        }
    }

    /* The journal's fields (title, start, end, all_day, location, notes,
     * kind, reminder, show_as, recurrence, attendees) as an event resource. */
    internal static Json.Object event_body (Json.Object f, Json.Object? current) {
        var body = new Json.Object ();
        if (f.has_member ("title"))
            body.set_string_member ("summary", f.get_string_member ("title"));
        if (f.has_member ("location"))
            body.set_string_member ("location", f.get_string_member ("location"));
        if (f.has_member ("notes_plain"))
            body.set_string_member ("description", f.get_string_member ("notes_plain"));
        else if (f.has_member ("notes")) {
            var notes = f.get_string_member ("notes");
            body.set_string_member ("description",
                notes.has_prefix (HTML_NOTES) ? plain_text (notes.substring (HTML_NOTES.length)) : notes);
        }
        var all_day = f.has_member ("all_day") && f.get_boolean_member ("all_day");
        if (f.has_member ("start") && f.has_member ("end")) {
            var start = new DateTime.from_unix_local (f.get_int_member ("start"));
            var end = new DateTime.from_unix_local (f.get_int_member ("end"));
            body.set_object_member ("start", when (start, all_day, false));
            body.set_object_member ("end", when (end, all_day, true));
        }
        if (f.has_member ("kind")) {
            var props = new Json.Object ();
            var mine = new Json.Object ();
            var kind = f.get_string_member ("kind");
            if (kind.length > 0)
                mine.set_string_member (KIND_KEY, kind);
            else
                mine.set_null_member (KIND_KEY);
            props.set_object_member ("private", mine);
            body.set_object_member ("extendedProperties", props);
        }
        if (f.has_member ("reminder")) {
            var minutes = (int) f.get_int_member ("reminder");
            var reminders = new Json.Object ();
            reminders.set_boolean_member ("useDefault", false);
            var overrides = new Json.Array ();
            if (minutes >= 0) {
                var popup = new Json.Object ();
                popup.set_string_member ("method", "popup");
                popup.set_int_member ("minutes", minutes);
                overrides.add_object_element (popup);
            }
            reminders.set_array_member ("overrides", overrides);
            body.set_object_member ("reminders", reminders);
        }
        if (f.has_member ("show_as"))
            body.set_string_member ("transparency", f.get_string_member ("show_as") == "free" ? "transparent" : "opaque");
        if (f.has_member ("recurrence")) {
            var lines = new Json.Array ();
            var wire = f.get_string_member ("recurrence");
            if (wire.length > 0) {
                var series_all_day = all_day;
                DateTime? first = null;
                if (f.has_member ("start"))
                    first = new DateTime.from_unix_local (f.get_int_member ("start"));
                else if (current != null) {
                    first = clock (current, "start", out series_all_day);
                }
                Mail.Recurrence? rule = null;
                try {
                    var parser = new Json.Parser ();
                    parser.load_from_data (wire);
                    rule = Mail.Recurrence.from_graph (parser.get_root ());
                } catch (Error e) {
                    rule = null;
                }
                if (rule != null && rule.editable && first != null)
                    lines.add_string_element (rule.to_rrule (first, series_all_day));
            }
            body.set_array_member ("recurrence", lines);
        }
        if (f.has_member ("attendees"))
            body.set_array_member ("attendees", attendee_list (f.get_string_member ("attendees"), current));
        return body;
    }

    /* All-day: a date, the end one past the last day. Timed: the instant,
     * labelled with the local zone so a series keeps its wall-clock time. */
    private static Json.Object when (DateTime t, bool all_day, bool is_end) {
        var o = new Json.Object ();
        if (all_day) {
            var day = is_end ? t.add_minutes (1) : t;
            o.set_string_member ("date", day.format ("%Y-%m-%d"));
            /* PATCH from a timed event: clear the other form. */
            o.set_null_member ("dateTime");
            return o;
        }
        var zone = local_zone ();
        if (zone.length > 0) {
            o.set_string_member ("dateTime", t.format ("%Y-%m-%dT%H:%M:%S%:z"));
            o.set_string_member ("timeZone", zone);
        } else {
            o.set_string_member ("dateTime", t.to_utc ().format ("%Y-%m-%dT%H:%M:%SZ"));
            o.set_string_member ("timeZone", "UTC");
        }
        o.set_null_member ("date");
        return o;
    }

    /* The IANA name of the local zone, "" when the system does not say. */
    internal static string local_zone () {
        var id = new TimeZone.local ().get_identifier ();
        if (id.index_of_char ('/') > 0 && !id.has_prefix ("/") && !id.has_prefix (":"))
            return id;
        try {
            var target = FileUtils.read_link ("/etc/localtime");
            var at = target.index_of ("zoneinfo/");
            if (at >= 0)
                return target.substring (at + 9);
        } catch (Error e) {
        }
        return "";
    }

    /* Letter's compact guest list as Google attendees. Guests already on
     * the event keep their answers. */
    private static Json.Array attendee_list (string compact, Json.Object? current) {
        var known = new HashTable<string, string> (str_hash, str_equal);
        if (current != null && current.has_member ("attendees")
            && current.get_member ("attendees").get_node_type () == Json.NodeType.ARRAY) {
            foreach (var node in current.get_array_member ("attendees").get_elements ()) {
                if (node.get_node_type () != Json.NodeType.OBJECT)
                    continue;
                var a = node.get_object ();
                known.set (text (a, "email").down (), text (a, "responseStatus"));
            }
        }
        var list = new Json.Array ();
        if (compact.strip ().length == 0)
            return list;
        try {
            var parser = new Json.Parser ();
            parser.load_from_data (compact);
            var root = parser.get_root ();
            if (root == null || root.get_node_type () != Json.NodeType.ARRAY)
                return list;
            foreach (var node in root.get_array ().get_elements ()) {
                if (node.get_node_type () != Json.NodeType.OBJECT)
                    continue;
                var a = node.get_object ();
                var email = text (a, "email").strip ();
                if (email.length == 0)
                    continue;
                var entry = new Json.Object ();
                entry.set_string_member ("email", email);
                var name = text (a, "name").strip ();
                if (name.length > 0)
                    entry.set_string_member ("displayName", name);
                if (text (a, "type") == "optional")
                    entry.set_boolean_member ("optional", true);
                var answer = known.get (email.down ());
                if (answer != null && answer.length > 0)
                    entry.set_string_member ("responseStatus", answer);
                list.add_object_element (entry);
            }
        } catch (Error e) {
        }
        return list;
    }

    private static string event_url (string calendar_id, string event_id) {
        return "%s/calendars/%s/events/%s".printf (API,
            Uri.escape_string (calendar_id, null, false), Uri.escape_string (event_id, null, false));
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
        var o = request_sync ("GET", url, null, cancellable);
        if (o == null)
            throw new ApiError.JSON ("Google response is not a JSON object");
        return o;
    }

    /* One call; the answer's JSON object, null for an empty answer (204). */
    private Json.Object? request_sync (string method, string url, Json.Object? body, Cancellable? cancellable) throws Error {
        var msg = new Soup.Message (method, url);
        msg.request_headers.append ("Authorization", "Bearer " + this.access_token);
        msg.request_headers.append ("Accept", "application/json");
        if (body != null) {
            var node = new Json.Node (Json.NodeType.OBJECT);
            node.set_object (body);
            var generator = new Json.Generator ();
            generator.set_root (node);
            msg.set_request_body_from_bytes ("application/json", new Bytes (generator.to_data (null).data));
        }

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
            throw new ApiError.HTTP ("Google %s failed: %s".printf (method, err.message));
        if (bytes == null)
            throw new ApiError.HTTP ("Google %s returned an empty body".printf (method));
        unowned uint8[] data = bytes.get_data ();
        if (msg.status_code < 200 || msg.status_code >= 300) {
            /* Soup bytes are not NUL-terminated: copy at most 300. */
            var cut = new StringBuilder ();
            cut.append_len ((string) data, data.length.clamp (0, 300));
            throw new ApiError.HTTP ("Google HTTP %u: %s".printf (msg.status_code, cut.str.make_valid ()));
        }
        if (data.length == 0)
            return null;
        var parser = new Json.Parser ();
        try {
            parser.load_from_data ((string) data, data.length);
        } catch (Error e) {
            throw new ApiError.JSON ("Google JSON: %s".printf (e.message));
        }
        var root = parser.get_root ();
        if (root == null || root.get_node_type () != Json.NodeType.OBJECT)
            return null;
        return root.get_object ();
    }
}
