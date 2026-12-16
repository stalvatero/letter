public enum Mail.InvitationStatus {
    ACCEPTED,
    TENTATIVE,
    DECLINED
}

public enum Mail.InvitationKind {
    REQUEST,
    REPLY,
    CANCEL
}

public class Mail.Invitation : Object {
    public string ics { get; set; default = ""; }
    public string uid { get; set; default = ""; }
    public string summary { get; set; default = ""; }
    public string when_text { get; set; default = ""; }
    public string? location { get; set; }
    public string? organizer { get; set; }
    public InvitationKind kind { get; set; default = InvitationKind.REQUEST; }
    public InvitationStatus response { get; set; default = InvitationStatus.ACCEPTED; }
    public bool has_response { get; set; default = false; }
    /* Outlook mail: the calendar event (or series) it stands for. */
    public string graph_event_id { get; set; default = ""; }
    /* An answer proposing another time (0 when none). */
    public int64 proposed_start { get; set; default = 0; }
    public int64 proposed_end { get; set; default = 0; }
    /* Who answered (answer mail): the sender's name. */
    public string proposer { get; set; default = ""; }

    public bool has_proposal {
        get { return this.kind == InvitationKind.REPLY && this.proposed_end > this.proposed_start && this.proposed_start > 0; }
    }

    public bool can_respond {
        get { return this.kind == InvitationKind.REQUEST; }
    }

    public string fallback_text () {
        switch (this.kind) {
        case InvitationKind.CANCEL:
            return _("This meeting was cancelled.");
        case InvitationKind.REPLY:
            if (!this.has_response)
                return _("This is a meeting response.");
            switch (this.response) {
            case InvitationStatus.ACCEPTED:
                return _("This meeting was accepted.");
            case InvitationStatus.TENTATIVE:
                return _("This meeting was marked as tentative.");
            case InvitationStatus.DECLINED:
                return _("This meeting was declined.");
            }
            return _("This is a meeting response.");
        default:
            return _("This message is a meeting invitation.");
        }
    }
}

public class Mail.SystemCalendar : Object {
    public string uid = "";
    public string name = "";
    public string account_name = "";
    public string color = "#3584e4";
}

public class Mail.SystemEvent : Object {
    public string uid = "";
    public string title = "";
    public int64 start_unix;
    public int64 end_unix;
    public bool all_day;
    public string location = "";
    public string notes = "";
    public string calendar_key = "";
}

public class Mail.CalendarStore : Object {
    private E.SourceRegistry? registry;
    private HashTable<string, ECal.Client> clients;

    public CalendarStore () {
        this.clients = new HashTable<string, ECal.Client> (str_hash, str_equal);
    }

    public void bind_registry (E.SourceRegistry? registry) {
        this.registry = registry;
        this.clients.remove_all ();
    }

    public GenericArray<SystemCalendar> system_calendars () {
        var list = new GenericArray<SystemCalendar> ();
        if (this.registry == null)
            return list;
        foreach (var source in this.registry.list_sources (E.SOURCE_EXTENSION_CALENDAR)) {
            var calendar = (E.SourceCalendar) source.get_extension (E.SOURCE_EXTENSION_CALENDAR);
            var color = calendar.dup_color ();
            if (color == null || color.length == 0)
                color = "#3584e4";
            var account = _("On this computer");
            var parent = this.registry.ref_source (source.get_parent ());
            if (parent != null) {
                var parent_name = parent.dup_display_name ();
                if (parent_name != null && parent_name.strip ().length > 0)
                    account = parent_name.strip ();
            }
            var name = source.dup_display_name ();
            list.add (new SystemCalendar () {
                uid = source.get_uid (),
                name = name != null && name.strip ().length > 0 ? name.strip () : source.get_uid (),
                account_name = account,
                color = color,
            });
        }
        list.sort_with_data ((a, b) => {
            var accounts = a.account_name.collate (b.account_name);
            if (accounts != 0)
                return accounts;
            return a.name.collate (b.name);
        });
        return list;
    }

    public void collect_instances_sync (
        string uid,
        time_t start,
        time_t end,
        GenericArray<SystemEvent> into
    ) throws GLib.Error {
        var client = open_ephemeral_sync (uid);
        client.generate_instances_sync (start, end, null, (comp, instance_start, instance_end) => {
            var title = text_or (comp.get_summary (), _("Event"));
            var hit = new SystemEvent () {
                uid = text_or (comp.get_uid (), ""),
                title = title,
                start_unix = local_stamp (instance_start),
                end_unix = local_stamp (instance_end),
                all_day = instance_start.is_date (),
                location = text_or (comp.get_location (), ""),
                notes = text_or (comp.get_description (), ""),
                calendar_key = "eds:" + uid,
            };
            into.add (hit);
            return true;
        });
    }

    private ECal.Client open_ephemeral_sync (string uid) throws GLib.Error {
        if (this.registry == null)
            throw new IOError.NOT_FOUND (_("No calendar is available for this account."));
        var source = this.registry.ref_source (uid);
        if (source == null)
            throw new IOError.NOT_FOUND (_("No calendar is available for this account."));
        var raw = ECal.Client.connect_sync (source, ECal.ClientSourceType.EVENTS, 3, null);
        var client = raw as ECal.Client;
        if (client == null)
            throw new IOError.FAILED (_("Could not open the calendar."));
        return client;
    }

    private static string text_or (string? value, string fallback) {
        if (value == null)
            return fallback;
        var trimmed = value.strip ();
        return trimmed.length > 0 ? trimmed : fallback;
    }

    private static int64 local_stamp (ICal.Time time) {
        var hour = time.is_date () ? 0 : time.get_hour ();
        var minute = time.is_date () ? 0 : time.get_minute ();
        var local = new DateTime.local (time.get_year (), time.get_month (), time.get_day (), hour, minute, 0);
        if (local == null)
            return time.as_timet ();
        return local.to_unix ();
    }

    public async void respond (
        Invitation invitation,
        string attendee_email,
        string? mail_source_uid,
        InvitationStatus status,
        Cancellable? cancellable = null
    ) throws Error {
        if (invitation.kind != InvitationKind.REQUEST)
            return;

        var partstat = partstat_from_status (status);
        var client = yield ensure_client (mail_source_uid, cancellable);
        var vcal = parse_vcalendar (invitation.ics);
        if (vcal == null)
            throw new IOError.INVALID_ARGUMENT (_("This invitation could not be read."));

        var reply = make_reply (vcal, attendee_email, partstat);
        yield client.receive_objects (reply, ECal.OperationFlags.NONE, cancellable);

        if (!client.check_save_schedules ())
            return;

        try {
            SList<string>? users = null;
            ICal.Component? modified = null;
            yield client.send_objects (reply, ECal.OperationFlags.NONE, cancellable, out users, out modified);
        } catch (Error send_error) {
            debug ("Calendar send_objects: %s", send_error.message);
        }
    }

    /* Outlook meeting mail, as Graph describes it. */
    public static Invitation? from_graph (string meeting_type, LetterGraph.GraphEvent? event, string? subject) {
        InvitationKind kind;
        var has_response = false;
        var response = InvitationStatus.ACCEPTED;
        switch (meeting_type) {
        case "meetingRequest":
            kind = InvitationKind.REQUEST;
            break;
        case "meetingCancelled":
            kind = InvitationKind.CANCEL;
            break;
        case "meetingAccepted":
            kind = InvitationKind.REPLY;
            has_response = true;
            break;
        case "meetingTenativelyAccepted":
        case "meetingTentativelyAccepted":
            kind = InvitationKind.REPLY;
            has_response = true;
            response = InvitationStatus.TENTATIVE;
            break;
        case "meetingDeclined":
            kind = InvitationKind.REPLY;
            has_response = true;
            response = InvitationStatus.DECLINED;
            break;
        default:
            return null;
        }
        if (kind == InvitationKind.REQUEST && event != null) {
            switch (event.my_response) {
            case "accepted":
                has_response = true;
                break;
            case "tentativelyAccepted":
                has_response = true;
                response = InvitationStatus.TENTATIVE;
                break;
            case "declined":
                has_response = true;
                response = InvitationStatus.DECLINED;
                break;
            }
        }
        var when = "";
        string? place = null;
        var title = subject ?? _("Meeting");
        if (event != null) {
            var start = new DateTime.from_unix_local (event.start_unix);
            var end = new DateTime.from_unix_local (event.end_unix);
            if (event.all_day) {
                when = start.format ("%a %-d %b");
            } else {
                when = start.format ("%a %-d %b, %H:%M");
                if (start.get_day_of_year () == end.get_day_of_year () && start.get_year () == end.get_year ())
                    when += "–%s".printf (end.format ("%H:%M"));
                else
                    when += " – %s".printf (end.format ("%a %-d %b, %H:%M"));
            }
            place = event.location.length > 0 ? event.location : null;
            if (event.title.length > 0)
                title = event.title;
        }
        var organizer = event != null && event.organizer.length > 0 ? Utils.email_from_header (event.organizer) : null;
        return new Invitation () {
            uid = event != null ? event.ical_uid : "",
            summary = title,
            when_text = when,
            location = place,
            organizer = organizer,
            kind = kind,
            response = response,
            has_response = has_response,
            graph_event_id = event != null ? event.id : "",
            proposed_start = event != null ? event.proposed_start : 0,
            proposed_end = event != null ? event.proposed_end : 0,
        };
    }

    public static Invitation? parse (string? ics) {
        if (ics == null || ics.strip ().length == 0)
            return null;

        var vcal = parse_vcalendar (ics);
        if (vcal == null)
            return null;

        var method = vcal.get_method ();
        var kind = kind_from_method (method);
        if (kind == null)
            return null;

        var vevent = find_vevent (vcal);
        if (vevent == null)
            return null;

        var uid = vevent.get_uid () ?? "";
        if (uid.length == 0)
            return null;

        var summary = vevent.get_summary () ?? _("Meeting");
        var location = vevent.get_location ();
        if (location != null && location.strip ().length == 0)
            location = null;

        string? organizer = null;
        var organizer_prop = vevent.get_first_property (ICal.PropertyKind.ORGANIZER_PROPERTY);
        if (organizer_prop != null)
            organizer = mailto_email (organizer_prop.get_organizer ());

        InvitationStatus response;
        var has_response = status_from_vevent (vevent, out response);
        if (kind == InvitationKind.CANCEL)
            has_response = false;

        return new Invitation () {
            ics = ics,
            uid = uid,
            summary = summary,
            when_text = format_when (vcal, vevent),
            location = location,
            organizer = organizer,
            kind = kind,
            response = response,
            has_response = has_response,
        };
    }

    private static InvitationKind? kind_from_method (ICal.PropertyMethod method) {
        switch (method) {
        case ICal.PropertyMethod.REQUEST:
        case ICal.PropertyMethod.PUBLISH:
        case ICal.PropertyMethod.NONE:
            return InvitationKind.REQUEST;
        case ICal.PropertyMethod.REPLY:
        case ICal.PropertyMethod.COUNTER:
            return InvitationKind.REPLY;
        case ICal.PropertyMethod.CANCEL:
            return InvitationKind.CANCEL;
        default:
            return null;
        }
    }

    private static bool status_from_vevent (ICal.Component vevent, out InvitationStatus response) {
        response = InvitationStatus.ACCEPTED;
        var prop = vevent.get_first_property (ICal.PropertyKind.ATTENDEE_PROPERTY);
        while (prop != null) {
            var param = prop.get_first_parameter (ICal.ParameterKind.PARTSTAT_PARAMETER);
            if (param != null) {
                var mapped = status_from_partstat (param.get_partstat ());
                if (mapped != null) {
                    response = mapped;
                    return true;
                }
            }
            prop = vevent.get_next_property (ICal.PropertyKind.ATTENDEE_PROPERTY);
        }
        return false;
    }

    private static InvitationStatus? status_from_partstat (ICal.ParameterPartstat partstat) {
        switch (partstat) {
        case ICal.ParameterPartstat.ACCEPTED:
            return InvitationStatus.ACCEPTED;
        case ICal.ParameterPartstat.TENTATIVE:
            return InvitationStatus.TENTATIVE;
        case ICal.ParameterPartstat.DECLINED:
            return InvitationStatus.DECLINED;
        default:
            return null;
        }
    }

    private async ECal.Client ensure_client (string? mail_source_uid, Cancellable? cancellable) throws Error {
        if (this.registry == null)
            throw new IOError.NOT_FOUND (_("No calendar is available for this account."));

        var source = calendar_source (mail_source_uid);
        if (source == null)
            throw new IOError.NOT_FOUND (_("No calendar is available for this account."));

        var uid = source.get_uid ();
        var existing = this.clients.get (uid);
        if (existing != null)
            return existing;

        var raw = yield ECal.Client.connect (source, ECal.ClientSourceType.EVENTS, 3, cancellable);
        var client = raw as ECal.Client;
        if (client == null)
            throw new IOError.FAILED (_("Could not open the calendar."));

        this.clients.set (uid, client);
        return client;
    }

    private E.Source? calendar_source (string? mail_source_uid) {
        if (this.registry == null)
            return null;

        string? parent = null;
        if (mail_source_uid != null) {
            var mail = this.registry.ref_source (mail_source_uid);
            if (mail != null)
                parent = mail.get_parent ();
        }

        foreach (var source in this.registry.list_enabled (E.SOURCE_EXTENSION_CALENDAR)) {
            if (!source.get_writable ())
                continue;
            if (parent != null && source.get_parent () == parent)
                return source;
        }

        var fallback = this.registry.ref_default_calendar ();
        if (fallback != null && fallback.get_enabled () && fallback.get_writable ())
            return fallback;
        return null;
    }

    /* ---------- answers without Evolution (Letter's engine) ---------- */

    private static ICal.ParameterPartstat partstat_from_word (string response) {
        switch (response) {
        case "accepted":
            return ICal.ParameterPartstat.ACCEPTED;
        case "tentativelyAccepted":
            return ICal.ParameterPartstat.TENTATIVE;
        default:
            return ICal.ParameterPartstat.DECLINED;
        }
    }

    /* METHOD:REPLY for the organiser: the event as it was sent, with the
     * one attendee who answers. Null when the request cannot be read. */
    public static string? reply_ics (string request_ics, string attendee_email, string response) {
        var vcal = parse_vcalendar (request_ics);
        if (vcal == null)
            return null;
        var reply = make_reply (vcal, attendee_email, partstat_from_word (response));
        var vevent = find_vevent (reply);
        if (vevent == null)
            return null;
        var me = attendee_email.down ();
        var prop = vevent.get_first_property (ICal.PropertyKind.ATTENDEE_PROPERTY);
        while (prop != null) {
            var next = vevent.get_next_property (ICal.PropertyKind.ATTENDEE_PROPERTY);
            if (mailto_email (prop.get_attendee ()) != me)
                vevent.remove_property (prop);
            prop = next;
        }
        /* Bulky parts the organiser already has. */
        foreach (var kind in new ICal.PropertyKind[] {
                ICal.PropertyKind.DESCRIPTION_PROPERTY, ICal.PropertyKind.ATTACH_PROPERTY }) {
            var drop = vevent.get_first_property (kind);
            while (drop != null) {
                var next = vevent.get_next_property (kind);
                vevent.remove_property (drop);
                drop = next;
            }
        }
        return reply.as_ical_string ();
    }

    /* The organiser of a request, "" when it names none. */
    public static string organizer_of (string request_ics) {
        var vcal = parse_vcalendar (request_ics);
        var vevent = vcal != null ? find_vevent (vcal) : null;
        if (vevent == null)
            return "";
        var prop = vevent.get_first_property (ICal.PropertyKind.ORGANIZER_PROPERTY);
        return prop != null ? mailto_email (prop.get_organizer ()) : "";
    }

    /**
     * A mailed request as a Google Calendar event resource (events.import),
     * with the user's answer on their own attendee entry. Null when the
     * request has no readable event.
     */
    public static Json.Object? google_import_body (string request_ics, string attendee_email,
                                                   string response, string zone) {
        var vcal = parse_vcalendar (request_ics);
        var vevent = vcal != null ? find_vevent (vcal) : null;
        if (vevent == null)
            return null;
        var uid = vevent.get_uid () ?? "";
        var start = vevent.get_dtstart ();
        if (uid.length == 0 || start == null || start.is_null_time () || !start.is_valid_time ())
            return null;
        var end = vevent.get_dtend ();
        if (end == null || end.is_null_time () || !end.is_valid_time ())
            end = start;

        var body = new Json.Object ();
        body.set_string_member ("iCalUID", uid);
        body.set_string_member ("summary", vevent.get_summary () ?? _("Meeting"));
        var location = vevent.get_location ();
        if (location != null && location.strip ().length > 0)
            body.set_string_member ("location", location.strip ());
        var description = vevent.get_description ();
        if (description != null && description.strip ().length > 0)
            body.set_string_member ("description", description.strip ());
        body.set_int_member ("sequence", vevent.get_sequence ());
        body.set_object_member ("start", google_time (vcal, start, zone, false));
        body.set_object_member ("end", google_time (vcal, end, zone, start.is_date () && end == start));

        var organizer_prop = vevent.get_first_property (ICal.PropertyKind.ORGANIZER_PROPERTY);
        if (organizer_prop != null) {
            var organizer = new Json.Object ();
            organizer.set_string_member ("email", mailto_email (organizer_prop.get_organizer ()));
            var cn = organizer_prop.get_first_parameter (ICal.ParameterKind.CN_PARAMETER);
            if (cn != null && (cn.get_cn () ?? "").length > 0)
                organizer.set_string_member ("displayName", cn.get_cn ());
            body.set_object_member ("organizer", organizer);
        }

        var me = attendee_email.down ();
        var attendees = new Json.Array ();
        var listed = false;
        var prop = vevent.get_first_property (ICal.PropertyKind.ATTENDEE_PROPERTY);
        while (prop != null) {
            var email = mailto_email (prop.get_attendee ());
            if (email.length > 0) {
                var a = new Json.Object ();
                a.set_string_member ("email", email);
                var cn = prop.get_first_parameter (ICal.ParameterKind.CN_PARAMETER);
                if (cn != null && (cn.get_cn () ?? "").length > 0 && cn.get_cn ().down () != email)
                    a.set_string_member ("displayName", cn.get_cn ());
                var role = prop.get_first_parameter (ICal.ParameterKind.ROLE_PARAMETER);
                if (role != null && role.get_role () == ICal.ParameterRole.OPTPARTICIPANT)
                    a.set_boolean_member ("optional", true);
                if (email == me) {
                    a.set_string_member ("responseStatus", google_word (response));
                    listed = true;
                } else {
                    var stat = prop.get_first_parameter (ICal.ParameterKind.PARTSTAT_PARAMETER);
                    a.set_string_member ("responseStatus", stat != null ? google_partstat (stat.get_partstat ()) : "needsAction");
                }
                attendees.add_object_element (a);
            }
            prop = vevent.get_next_property (ICal.PropertyKind.ATTENDEE_PROPERTY);
        }
        if (!listed && me.length > 0) {
            var a = new Json.Object ();
            a.set_string_member ("email", me);
            a.set_string_member ("responseStatus", google_word (response));
            attendees.add_object_element (a);
        }
        body.set_array_member ("attendees", attendees);

        var rule = vevent.get_first_property (ICal.PropertyKind.RRULE_PROPERTY);
        if (rule != null) {
            var lines = new Json.Array ();
            var text = rule.as_ical_string ().strip ();
            lines.add_string_element (text.replace ("\r\n ", "").replace ("\n ", ""));
            body.set_array_member ("recurrence", lines);
        }
        return body;
    }

    /* All-day: a date. Timed: the instant in UTC, labelled with the local
     * zone (Outlook names its zones its own way). */
    private static Json.Object google_time (ICal.Component vcal, ICal.Time time, string zone, bool next_day) {
        var o = new Json.Object ();
        if (time.is_date ()) {
            var day = new DateTime.local (time.get_year (), time.get_month (), time.get_day (), 12, 0, 0);
            if (next_day)
                day = day.add_days (1);
            o.set_string_member ("date", day.format ("%Y-%m-%d"));
            return o;
        }
        var local = to_local_datetime (vcal, time) ?? new DateTime.now_local ();
        o.set_string_member ("dateTime", local.to_utc ().format ("%Y-%m-%dT%H:%M:%SZ"));
        o.set_string_member ("timeZone", zone.length > 0 ? zone : "UTC");
        return o;
    }

    private static string google_word (string response) {
        switch (response) {
        case "":
            return "needsAction";
        case "accepted":
            return "accepted";
        case "tentativelyAccepted":
            return "tentative";
        default:
            return "declined";
        }
    }

    private static string google_partstat (ICal.ParameterPartstat partstat) {
        switch (partstat) {
        case ICal.ParameterPartstat.ACCEPTED:
            return "accepted";
        case ICal.ParameterPartstat.TENTATIVE:
            return "tentative";
        case ICal.ParameterPartstat.DECLINED:
            return "declined";
        default:
            return "needsAction";
        }
    }

    private static ICal.Component make_reply (
        ICal.Component vcal,
        string attendee_email,
        ICal.ParameterPartstat partstat
    ) {
        var reply = vcal.clone ();
        reply.set_method (ICal.PropertyMethod.REPLY);
        var vevent = find_vevent (reply);
        if (vevent == null)
            return reply;

        vevent.set_dtstamp (new ICal.Time.current_with_zone (
            ICal.Timezone.get_utc_timezone ()
        ));
        apply_partstat (vevent, attendee_email, partstat);
        return reply;
    }

    private static void apply_partstat (
        ICal.Component vevent,
        string attendee_email,
        ICal.ParameterPartstat partstat
    ) {
        var me = attendee_email.down ();
        var found = false;
        var prop = vevent.get_first_property (ICal.PropertyKind.ATTENDEE_PROPERTY);
        while (prop != null) {
            var next = vevent.get_next_property (ICal.PropertyKind.ATTENDEE_PROPERTY);
            var email = mailto_email (prop.get_attendee ());
            if (email == me) {
                found = true;
                prop.remove_parameter_by_kind (ICal.ParameterKind.PARTSTAT_PARAMETER);
                prop.remove_parameter_by_kind (ICal.ParameterKind.RSVP_PARAMETER);
                prop.add_parameter (new ICal.Parameter.partstat (partstat));
                prop.add_parameter (new ICal.Parameter.rsvp (ICal.ParameterRsvp.TRUE));
            }
            prop = next;
        }

        if (found)
            return;

        var attendee = new ICal.Property.attendee ("mailto:" + me);
        attendee.add_parameter (new ICal.Parameter.partstat (partstat));
        attendee.add_parameter (new ICal.Parameter.rsvp (ICal.ParameterRsvp.TRUE));
        vevent.add_property (attendee);
    }

    private static ICal.Component? parse_vcalendar (string ics) {
        var parsed = ECal.util_parse_ics_string (ics);
        if (parsed == null)
            parsed = new ICal.Component.from_string (ics);
        if (parsed == null || !parsed.is_valid ())
            return null;
        if (parsed.isa () == ICal.ComponentKind.VCALENDAR_COMPONENT)
            return parsed;
        if (parsed.isa () == ICal.ComponentKind.VEVENT_COMPONENT) {
            var wrap = new ICal.Component (ICal.ComponentKind.VCALENDAR_COMPONENT);
            wrap.set_method (ICal.PropertyMethod.REQUEST);
            wrap.add_component (parsed);
            return wrap;
        }
        return null;
    }

    private static ICal.Component? find_vevent (ICal.Component root) {
        if (root.isa () == ICal.ComponentKind.VEVENT_COMPONENT)
            return root;
        return root.get_first_component (ICal.ComponentKind.VEVENT_COMPONENT);
    }

    private static string format_when (ICal.Component vcal, ICal.Component vevent) {
        var start = vevent.get_dtstart ();
        var end = vevent.get_dtend ();
        if (start == null || start.is_null_time () || !start.is_valid_time ())
            return "";

        var start_dt = to_local_datetime (vcal, start);
        if (start_dt == null)
            return "";

        if (start.is_date ())
            return start_dt.format ("%a %-d %b");

        var text = start_dt.format ("%a %-d %b, %H:%M");
        if (end != null && !end.is_null_time () && end.is_valid_time ()) {
            var end_dt = to_local_datetime (vcal, end);
            if (end_dt != null) {
                if (end_dt.get_day_of_year () == start_dt.get_day_of_year ()
                    && end_dt.get_year () == start_dt.get_year ())
                    text += "–%s".printf (end_dt.format ("%H:%M"));
                else
                    text += " – %s".printf (end_dt.format ("%a %-d %b, %H:%M"));
            }
        }
        return text;
    }

    /* DTSTART/DTEND often carry TZID=Europe/Rome without attaching the zone
     * object. as_timet() then treats wall-clock as UTC and from_unix_local
     * shifts again (e.g. 16:30 Rome → 18:30). Resolve the zone first. */
    private static DateTime? to_local_datetime (ICal.Component? vcal, ICal.Time time) {
        if (time == null || time.is_null_time () || !time.is_valid_time ())
            return null;

        var zone = resolve_timezone (vcal, time);
        var epoch = time.as_timet_with_zone (zone);
        return new DateTime.from_unix_utc ((int64) epoch).to_local ();
    }

    private static ICal.Timezone resolve_timezone (ICal.Component? vcal, ICal.Time time) {
        var zone = time.get_timezone ();
        if (zone != null)
            return zone;

        var tzid = time.get_tzid ();
        if (tzid != null && tzid.length > 0) {
            if (vcal != null) {
                zone = vcal.get_timezone (tzid);
                if (zone != null)
                    return zone;
            }

            zone = ICal.Timezone.get_builtin_timezone_from_tzid (tzid);
            if (zone != null)
                return zone;

            zone = ICal.Timezone.get_builtin_timezone (tzid);
            if (zone != null)
                return zone;

            var location = timezone_location_from_tzid (tzid);
            if (location != null) {
                zone = ICal.Timezone.get_builtin_timezone (location);
                if (zone != null)
                    return zone;
            }
        }

        var system = ECal.system_timezone_get_location ();
        if (system != null && system.length > 0) {
            zone = ICal.Timezone.get_builtin_timezone (system);
            if (zone != null)
                return zone;
        }

        return ICal.Timezone.get_utc_timezone ();
    }

    private static string? timezone_location_from_tzid (string tzid) {
        /* TZID values like "/freeassociation.sourceforge.net/Europe/Rome". */
        var parts = tzid.split ("/");
        if (parts.length >= 2) {
            var continent = parts[parts.length - 2];
            var city = parts[parts.length - 1];
            if (continent.length > 0 && city.length > 0
                && continent.get_char (0).isalpha () && city.get_char (0).isalpha ())
                return "%s/%s".printf (continent, city);
        }
        return null;
    }

    private static string mailto_email (string? raw) {
        if (raw == null)
            return "";
        var value = raw.strip ();
        if (value.down ().has_prefix ("mailto:"))
            value = value.substring (7);
        return Utils.sanitize_recipient_text (value).down ();
    }

    private static ICal.ParameterPartstat partstat_from_status (InvitationStatus status) {
        switch (status) {
        case InvitationStatus.ACCEPTED:
            return ICal.ParameterPartstat.ACCEPTED;
        case InvitationStatus.TENTATIVE:
            return ICal.ParameterPartstat.TENTATIVE;
        case InvitationStatus.DECLINED:
            return ICal.ParameterPartstat.DECLINED;
        }
        return ICal.ParameterPartstat.NEEDSACTION;
    }
}
