/* Microsoft Graph JSON → LetterGraph headers / folders. Objects are trimmed
 * copies of real /messages/delta and /mailFolders responses. */

using LetterGraph;

Json.Object parse (string json) {
    var parser = new Json.Parser ();
    try {
        parser.load_from_data (json);
    } catch (Error e) {
        error ("bad fixture: %s", e.message);
    }
    return parser.get_root ().get_object ();
}

void test_full_header () {
    var h = Client.header_from_object (parse ("""{
        "id": "AAMkAD1",
        "subject": "Fattura dicembre",
        "from": {"emailAddress": {"name": "Ufficio Acquisti", "address": "acquisti@example.com"}},
        "toRecipients": [
            {"emailAddress": {"name": "Anna", "address": "anna@example.com"}},
            {"emailAddress": {"name": "", "address": "bob@example.com"}}
        ],
        "receivedDateTime": "2026-12-09T09:10:37Z",
        "isRead": false,
        "flag": {"flagStatus": "flagged"},
        "hasAttachments": true,
        "internetMessageId": "<x1@example.com>",
        "conversationId": "AAQkAD-conv",
        "bodyPreview": "In allegato la fattura"
    }"""));
    assert (h.id == "AAMkAD1");
    assert (h.subject == "Fattura dicembre");
    assert (h.from != null && h.from.contains ("acquisti@example.com"));
    assert (h.to != null && h.to.contains ("anna@example.com") && h.to.contains ("bob@example.com"));
    assert (h.received == "2026-12-09T09:10:37Z");
    assert (!h.seen);
    assert (h.flagged);
    assert (h.has_attachment);
    assert (h.internet_message_id == "<x1@example.com>");
    assert (h.preview == "In allegato la fattura");
    var all = HeaderField.SUBJECT | HeaderField.FROM | HeaderField.TO | HeaderField.DATE
        | HeaderField.SEEN | HeaderField.FLAGGED | HeaderField.ATTACH | HeaderField.PREVIEW
        | HeaderField.MSGID | HeaderField.CONVERSATION | HeaderField.PARSED;
    assert (h.present == all);
}

/* Delta pages often carry only what changed. The presence mask is what
 * stops the merge from wiping the rest. */
void test_partial_header () {
    var h = Client.header_from_object (parse ("""{
        "id": "AAMkAD1",
        "isRead": true
    }"""));
    assert (h.seen);
    assert (h.present == (HeaderField.PARSED | HeaderField.SEEN));
}

void test_null_members () {
    var h = Client.header_from_object (parse ("""{
        "id": "AAMkAD2",
        "subject": null,
        "flag": {"flagStatus": "notFlagged"},
        "from": null
    }"""));
    assert (h.subject == null);
    assert (!h.flagged);
    assert ((h.present & HeaderField.SUBJECT) == 0);
    assert ((h.present & HeaderField.FROM) == 0);
}

void test_folder () {
    var f = Client.folder_from_object (parse ("""{
        "id": "AQMkAD-inbox",
        "displayName": "Posta in arrivo",
        "parentFolderId": "AQMkAD-root",
        "childFolderCount": 2,
        "unreadItemCount": 5,
        "totalItemCount": 1234
    }"""), null);
    assert (f.id == "AQMkAD-inbox");
    assert (f.display_name == "Posta in arrivo");
    assert (f.parent_id == "AQMkAD-root");
    assert (f.total_item_count == 1234);
    assert (f.unread_item_count == 5);
    assert (f.child_folder_count == 2);

    var child = Client.folder_from_object (parse ("""{"id": "c", "displayName": "Clienti"}"""), "AQMkAD-inbox");
    assert (child.parent_id == "AQMkAD-inbox");
    assert (child.total_item_count == 0);
}

/* Graph event times: runs under TZ=Europe/Rome (set in main). */
void test_event_utc () {
    var e = Client.graph_event_from_json (parse ("""{
        "id": "ev1", "subject": "Call",
        "isAllDay": false,
        "start": {"dateTime": "2026-12-10T08:30:00.0000000", "timeZone": "UTC"},
        "end": {"dateTime": "2026-12-10T09:00:00.0000000", "timeZone": "UTC"}
    }"""), "cal");
    assert (e != null);
    var start = new DateTime.from_unix_local (e.start_unix);
    assert (start.get_hour () == 9 && start.get_minute () == 30);
}

void test_event_named_zone () {
    var e = Client.graph_event_from_json (parse ("""{
        "id": "ev2", "subject": "Lunch",
        "isAllDay": false,
        "start": {"dateTime": "2026-07-01T12:00:00.0000000", "timeZone": "America/New_York"},
        "end": {"dateTime": "2026-07-01T13:00:00.0000000", "timeZone": "America/New_York"}
    }"""), "cal");
    assert (e != null);
    var start = new DateTime.from_unix_local (e.start_unix);
    assert (start.get_hour () == 18);
}

void test_event_all_day_shifted () {
    /* Midnight Rome rendered in UTC: still 10 December. */
    var e = Client.graph_event_from_json (parse ("""{
        "id": "ev3", "subject": "Holiday",
        "isAllDay": true,
        "start": {"dateTime": "2026-12-09T23:00:00.0000000", "timeZone": "UTC"},
        "end": {"dateTime": "2026-12-10T23:00:00.0000000", "timeZone": "UTC"}
    }"""), "cal");
    assert (e != null);
    var start = new DateTime.from_unix_local (e.start_unix);
    var end = new DateTime.from_unix_local (e.end_unix);
    assert (start.get_day_of_month () == 10 && start.get_hour () == 0);
    assert (end.get_day_of_month () == 10);
}

void test_event_leading_zeros () {
    /* "08"/"09" must read as decimal, not invalid octal. */
    var e = Client.graph_event_from_json (parse ("""{
        "id": "ev4", "subject": "August",
        "isAllDay": false,
        "start": {"dateTime": "2026-08-09T08:09:00.0000000", "timeZone": "UTC"},
        "end": {"dateTime": "2026-08-09T09:08:00.0000000", "timeZone": "UTC"}
    }"""), "cal");
    assert (e != null);
    var start = new DateTime.from_unix_utc (e.start_unix);
    assert (start.get_month () == 8 && start.get_day_of_month () == 9);
    assert (start.get_hour () == 8 && start.get_minute () == 9);
}

void test_event_write_timed_utc () {
    var start = new DateTime.local (2026, 12, 10, 9, 30, 0);
    var json = Client.calendar_event_json ("Call", start, start.add_minutes (30), false, "", "");
    var o = parse (json);
    var s = o.get_object_member ("start");
    assert (s.get_string_member ("timeZone") == "UTC");
    assert (s.get_string_member ("dateTime") == "2026-12-10T08:30:00");
}

void test_event_write_all_day () {
    var start = new DateTime.local (2026, 12, 10, 0, 0, 0);
    var end = start.add_days (1).add_minutes (-1);
    var json = Client.calendar_event_json ("Holiday", start, end, true, "", "");
    var o = parse (json);
    assert (o.get_object_member ("start").get_string_member ("dateTime") == "2026-12-10T00:00:00");
    assert (o.get_object_member ("end").get_string_member ("dateTime") == "2026-12-11T00:00:00");
}

void test_event_kind_roundtrip () {
    var start = new DateTime.local (2026, 12, 10, 9, 30, 0);
    var json = Client.calendar_event_json ("Call", start, start.add_minutes (30), false, "", null, "call");
    var o = parse (json);
    assert (!o.has_member ("body"));
    var props = o.get_array_member ("singleValueExtendedProperties");
    assert (props.get_length () == 1);
    assert (props.get_object_element (0).get_string_member ("value") == "call");
    var untouched = parse (Client.calendar_event_json ("Call", start, start.add_minutes (30), false, "", "x"));
    assert (!untouched.has_member ("singleValueExtendedProperties"));
    assert (untouched.get_object_member ("body").get_string_member ("content") == "x");

    var e = Client.graph_event_from_json (parse ("""{
        "id": "k1", "subject": "Volo",
        "start": {"dateTime": "2026-12-10T08:00:00.0000000", "timeZone": "UTC"},
        "end": {"dateTime": "2026-12-10T10:00:00.0000000", "timeZone": "UTC"},
        "singleValueExtendedProperties": [
            {"id": "String {45C4DC6C-2D77-46D4-8653-C1C4912C9493} Name LetterKind", "value": "travel"}
        ]
    }"""), "cal");
    assert (e != null && e.kind == "travel");
    var plain = Client.graph_event_from_json (parse ("""{
        "id": "k2", "subject": "Volo",
        "start": {"dateTime": "2026-12-10T08:00:00.0000000", "timeZone": "UTC"},
        "end": {"dateTime": "2026-12-10T10:00:00.0000000", "timeZone": "UTC"}
    }"""), "cal");
    assert (plain != null && plain.kind == "");
}

void test_event_reminder_show_as () {
    var start = new DateTime.local (2026, 12, 10, 9, 30, 0);
    var o = parse (Client.calendar_event_json ("Call", start, start.add_minutes (30), false, "", null, null, 15, "tentative"));
    assert (o.get_boolean_member ("isReminderOn"));
    assert (o.get_int_member ("reminderMinutesBeforeStart") == 15);
    assert (o.get_string_member ("showAs") == "tentative");
    var off = parse (Client.calendar_event_json ("Call", start, start.add_minutes (30), false, "", null, null, -1, null));
    assert (!off.get_boolean_member ("isReminderOn"));
    assert (!off.has_member ("showAs"));
    var untouched = parse (Client.calendar_event_json ("Call", start, start.add_minutes (30), false, "", null));
    assert (!untouched.has_member ("isReminderOn"));

    var e = Client.graph_event_from_json (parse ("""{
        "id": "r1", "subject": "Sync",
        "start": {"dateTime": "2026-12-10T08:00:00.0000000", "timeZone": "UTC"},
        "end": {"dateTime": "2026-12-10T09:00:00.0000000", "timeZone": "UTC"},
        "isReminderOn": true, "reminderMinutesBeforeStart": 30, "showAs": "oof"
    }"""), "cal");
    assert (e.reminder == 30 && e.show_as == "oof");
    var silent = Client.graph_event_from_json (parse ("""{
        "id": "r2", "subject": "Sync",
        "start": {"dateTime": "2026-12-10T08:00:00.0000000", "timeZone": "UTC"},
        "end": {"dateTime": "2026-12-10T09:00:00.0000000", "timeZone": "UTC"},
        "isReminderOn": false, "reminderMinutesBeforeStart": 15
    }"""), "cal");
    assert (silent.reminder == -1 && silent.show_as == "busy");
}

void test_event_attendees () {
    var e = Client.graph_event_from_json (parse ("""{
        "id": "m1", "subject": "Review", "iCalUId": "040000008200E00074C5B7101A82E008",
        "start": {"dateTime": "2026-12-10T08:00:00.0000000", "timeZone": "UTC"},
        "end": {"dateTime": "2026-12-10T09:00:00.0000000", "timeZone": "UTC"},
        "isOrganizer": false,
        "responseStatus": {"response": "tentativelyAccepted"},
        "organizer": {"emailAddress": {"name": "Ada", "address": "ada@example.com"}},
        "attendees": [
            {"type": "required", "status": {"response": "accepted"}, "emailAddress": {"name": "Bob", "address": "bob@example.com"}},
            {"type": "optional", "status": {"response": "none"}, "emailAddress": {"name": "", "address": "eve@example.com"}}
        ]
    }"""), "cal");
    assert (e != null);
    assert (!e.is_organizer);
    assert (e.my_response == "tentativelyAccepted");
    assert (e.ical_uid == "040000008200E00074C5B7101A82E008");
    assert (e.organizer == "Ada <ada@example.com>");
    var list = new Json.Parser ();
    try {
        list.load_from_data (e.attendees);
    } catch (Error err) {
        error ("%s", err.message);
    }
    var people = list.get_root ().get_array ();
    assert (people.get_length () == 2);
    assert (people.get_object_element (0).get_string_member ("response") == "accepted");
    assert (people.get_object_element (1).get_string_member ("type") == "optional");

    var start = new DateTime.local (2026, 12, 10, 9, 30, 0);
    var o = parse (Client.calendar_event_json ("Review", start, start.add_minutes (30), false, "", null,
        null, null, null, null, false, e.attendees));
    var sent = o.get_array_member ("attendees");
    assert (sent.get_length () == 2);
    assert (sent.get_object_element (1).get_object_member ("emailAddress").get_string_member ("address") == "eve@example.com");
    assert (sent.get_object_element (1).get_string_member ("type") == "optional");
    var none = parse (Client.calendar_event_json ("Review", start, start.add_minutes (30), false, "", null));
    assert (!none.has_member ("attendees"));
}

void test_meeting_invitation () {
    var e = Client.graph_event_from_json (parse ("""{
        "id": "ev1", "subject": "Sync", "iCalUId": "040000008200E00074C5B7101A82E00800000000AB",
        "isCancelled": true,
        "start": {"dateTime": "2026-12-10T08:00:00.0000000", "timeZone": "UTC"},
        "end": {"dateTime": "2026-12-10T09:00:00.0000000", "timeZone": "UTC"},
        "isOrganizer": false, "responseStatus": {"response": "notResponded"},
        "organizer": {"emailAddress": {"name": "Ada", "address": "ada@example.com"}}
    }"""), "", true);
    assert (e != null);
    var inv = Mail.CalendarStore.from_graph ("meetingRequest", e, "Sync");
    assert (inv != null && inv.kind == Mail.InvitationKind.REQUEST);
    assert (!inv.has_response);
    assert (inv.graph_event_id == "ev1");
    assert (inv.organizer == "ada@example.com");
    e.my_response = "declined";
    inv = Mail.CalendarStore.from_graph ("meetingRequest", e, "Sync");
    assert (inv.has_response && inv.response == Mail.InvitationStatus.DECLINED);
    assert (Mail.CalendarStore.from_graph ("meetingCancelled", e, "Sync").kind == Mail.InvitationKind.CANCEL);
    assert (Mail.CalendarStore.from_graph ("none", e, "Sync") == null);
    e.proposed_start = 1797267600;
    e.proposed_end = 1797271200;
    var answer = Mail.CalendarStore.from_graph ("meetingTenativelyAccepted", e, "Sync");
    assert (answer.kind == Mail.InvitationKind.REPLY && answer.has_proposal);
    assert (answer.response == Mail.InvitationStatus.TENTATIVE);
    int64 from, to;
    assert (Client.proposed_slot (parse ("""{"proposedNewTime": {
        "start": {"dateTime": "2026-12-14T17:45:00.0000000", "timeZone": "UTC"},
        "end": {"dateTime": "2026-12-14T18:45:00.0000000", "timeZone": "UTC"}}}"""), out from, out to));
    assert (to - from == 3600);
    assert (Client.is_meeting_message ("#microsoft.graph.eventMessageRequest"));
    assert (!Client.is_meeting_message ("#microsoft.graph.message"));
}

void test_event_body_and_html_notes () {
    var body = Client.event_body_from_json (parse ("""{
        "body": {"contentType": "html", "content": "<html><body><p>Hi <img src='cid:pic1'></p></body></html>"},
        "attachments": [
            {"@odata.type": "#microsoft.graph.fileAttachment", "id": "a1", "name": "plan.pdf", "contentType": "application/pdf", "size": 3, "isInline": false, "contentBytes": "YWJj"},
            {"@odata.type": "#microsoft.graph.fileAttachment", "id": "a2", "name": "pic.png", "contentType": "image/png", "size": 3, "isInline": true, "contentId": "pic1", "contentBytes": "YWJj"},
            {"@odata.type": "#microsoft.graph.itemAttachment", "id": "a3", "name": "Mail", "contentType": "message/rfc822", "size": 10, "isInline": false}
        ]
    }"""));
    assert (body.is_html);
    assert (body.files.length == 3);
    assert (body.files[0].data != null && body.files[0].data.get_size () == 3);
    assert (body.files[1].is_inline && body.files[1].content_id == "pic1");
    assert (body.files[2].data == null);
    var start = new DateTime.local (2026, 12, 10, 9, 30, 0);
    var o = parse (Client.calendar_event_json ("Notes", start, start.add_minutes (30), false, "",
        Client.HTML_NOTES + "<p><b>Hi</b></p>", null));
    assert (o.get_object_member ("body").get_string_member ("contentType") == "html");
    assert (o.get_object_member ("body").get_string_member ("content") == "<p><b>Hi</b></p>");
    var plain = parse (Client.calendar_event_json ("Notes", start, start.add_minutes (30), false, "", "Hi", null));
    assert (plain.get_object_member ("body").get_string_member ("contentType") == "text");
}

int main (string[] args) {
    Environment.set_variable ("TZ", "Europe/Rome", true);
    Test.init (ref args);
    Test.add_func ("/graph-json/full-header", test_full_header);
    Test.add_func ("/graph-json/partial-header", test_partial_header);
    Test.add_func ("/graph-json/null-members", test_null_members);
    Test.add_func ("/graph-json/folder", test_folder);
    Test.add_func ("/graph-json/event-utc", test_event_utc);
    Test.add_func ("/graph-json/event-kind", test_event_kind_roundtrip);
    Test.add_func ("/graph-json/event-reminder", test_event_reminder_show_as);
    Test.add_func ("/graph-json/event-named-zone", test_event_named_zone);
    Test.add_func ("/graph-json/event-all-day-shifted", test_event_all_day_shifted);
    Test.add_func ("/graph-json/event-leading-zeros", test_event_leading_zeros);
    Test.add_func ("/graph-json/event-attendees", test_event_attendees);
    Test.add_func ("/graph-json/meeting-invitation", test_meeting_invitation);
    Test.add_func ("/graph-json/event-body", test_event_body_and_html_notes);
    Test.add_func ("/graph-json/event-write-timed-utc", test_event_write_timed_utc);
    Test.add_func ("/graph-json/event-write-all-day", test_event_write_all_day);
    return Test.run ();
}
