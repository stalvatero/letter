/* Google Calendar API v3 JSON → LetterGraph.GraphEvent. Fixtures are
 * trimmed copies of the shapes /calendars/{id}/events returns. */

Json.Object parse (string json) {
    var parser = new Json.Parser ();
    try {
        parser.load_from_data (json);
    } catch (Error e) {
        error ("bad fixture: %s", e.message);
    }
    return parser.get_root ().get_object ();
}

LetterGoogle.Calendar calendar () {
    return new LetterGoogle.Calendar () {
        id = "primary@example.com",
        name = "Personale",
        default_reminder = 30,
    };
}

void test_timed_meeting () {
    var e = LetterGoogle.Client.event_from_json (parse ("""{
        "id": "abc123_20261216T090000Z",
        "status": "confirmed",
        "summary": "Riunione di progetto",
        "location": "Sala A",
        "description": "<p>Ordine del giorno</p><p>Budget &amp; tempi</p>",
        "start": {"dateTime": "2026-12-16T10:00:00+01:00", "timeZone": "Europe/Rome"},
        "end": {"dateTime": "2026-12-16T11:30:00+01:00", "timeZone": "Europe/Rome"},
        "recurringEventId": "abc123",
        "iCalUID": "abc123@google.com",
        "organizer": {"email": "anna@example.com", "displayName": "Anna"},
        "attendees": [
            {"email": "anna@example.com", "organizer": true, "responseStatus": "accepted"},
            {"email": "me@example.com", "self": true, "responseStatus": "tentative"},
            {"email": "bob@example.com", "optional": true, "responseStatus": "needsAction"}
        ],
        "reminders": {"useDefault": false, "overrides": [
            {"method": "email", "minutes": 5},
            {"method": "popup", "minutes": 15},
            {"method": "popup", "minutes": 60}
        ]}
    }"""), calendar ());
    assert (e != null);
    assert (e.title == "Riunione di progetto");
    assert (e.calendar_id == "primary@example.com");
    assert (!e.all_day);
    assert (e.start_unix == new DateTime.utc (2026, 12, 16, 9, 0, 0).to_unix ());
    assert (e.end_unix - e.start_unix == 90 * 60);
    assert (e.location == "Sala A");
    assert (e.notes == "Ordine del giorno\nBudget & tempi");
    assert (e.reminder == 15);
    assert (e.series_id == "abc123");
    assert (e.ical_uid == "abc123@google.com");
    assert (e.organizer == "Anna <anna@example.com>");
    assert (!e.is_organizer);
    assert (e.my_response == "tentativelyAccepted");
    assert (!e.attendees.contains ("anna@example.com"));
    assert (e.attendees.contains ("\"optional\""));
    assert (e.attendees.contains ("notResponded"));
}

void test_all_day_default_reminder () {
    var e = LetterGoogle.Client.event_from_json (parse ("""{
        "id": "day1",
        "summary": "Ferie",
        "transparency": "transparent",
        "start": {"date": "2026-12-24"},
        "end": {"date": "2026-12-27"},
        "reminders": {"useDefault": true}
    }"""), calendar ());
    assert (e != null);
    assert (e.all_day);
    var start = new DateTime.from_unix_local (e.start_unix);
    var end = new DateTime.from_unix_local (e.end_unix);
    assert (start.get_day_of_month () == 24 && start.get_hour () == 0);
    /* Exclusive end date → a minute before midnight of the last day. */
    assert (end.get_day_of_month () == 26 && end.get_hour () == 23 && end.get_minute () == 59);
    assert (e.show_as == "free");
    assert (e.reminder == 30);
    assert (e.is_organizer);
    assert (e.attendees == "");
}

void test_cancelled_and_untitled () {
    assert (LetterGoogle.Client.event_from_json (parse ("""{
        "id": "gone", "status": "cancelled",
        "start": {"date": "2026-12-24"}, "end": {"date": "2026-12-25"}
    }"""), calendar ()) == null);
    var e = LetterGoogle.Client.event_from_json (parse ("""{
        "id": "x", "start": {"dateTime": "2026-12-16T08:00:00Z"},
        "end": {"dateTime": "2026-12-16T08:30:00Z"}
    }"""), calendar ());
    assert (e != null && e.title.length > 0);
    assert (e.reminder == -1);
}

int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/google/timed-meeting", test_timed_meeting);
    Test.add_func ("/google/all-day", test_all_day_default_reminder);
    Test.add_func ("/google/cancelled-untitled", test_cancelled_and_untitled);
    return Test.run ();
}
