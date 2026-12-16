/* Event recurrence: occurrences and the Microsoft Graph pattern. */

DateTime at (int y, int m, int d, int h = 9, int min = 0) {
    return new DateTime.local (y, m, d, h, min, 0);
}

void expect (bool ok, string what) {
    if (!ok)
        error ("%s", what);
}

void test_occurrences () {
    /* Thursday 10 December 2026, 9:00. */
    var first = at (2026, 12, 10);
    var weekly = new Mail.Recurrence.choice ("weekly");
    expect (weekly.occurs_on (first, at (2026, 12, 17)), "weekly next Thursday");
    expect (!weekly.occurs_on (first, at (2026, 12, 18)), "weekly not Friday");
    expect (!weekly.occurs_on (first, at (2026, 12, 3)), "never before the first");

    var biweekly = new Mail.Recurrence.choice ("biweekly");
    expect (!biweekly.occurs_on (first, at (2026, 12, 17)), "biweekly skips a week");
    expect (biweekly.occurs_on (first, at (2026, 12, 24)), "biweekly two weeks on");

    var weekdays = new Mail.Recurrence.choice ("weekdays");
    expect (weekdays.occurs_on (first, at (2026, 12, 11)), "weekdays Friday");
    expect (!weekdays.occurs_on (first, at (2026, 12, 12)), "weekdays not Saturday");

    var monthly = new Mail.Recurrence.choice ("monthly");
    expect (monthly.occurs_on (first, at (2027, 2, 10)), "monthly same day");
    expect (!monthly.occurs_on (first, at (2027, 2, 11)), "monthly other day");

    var yearly = new Mail.Recurrence.choice ("yearly");
    expect (yearly.occurs_on (first, at (2027, 12, 10)), "yearly");

    var daily = new Mail.Recurrence.choice ("daily");
    daily.until = "2026-12-12";
    daily.skip = { "2026-12-11" };
    var starts = daily.starts_between (first, at (2026, 12, 1, 0), at (2026, 12, 31, 0));
    expect (starts.length == 2, "daily until with a skip: %u".printf (starts.length));
    expect (starts[1].get_day_of_month () == 12 && starts[1].get_hour () == 9, "keeps the hour");
}

void test_graph () {
    var first = at (2026, 12, 10);
    var weekly = new Mail.Recurrence.choice ("biweekly");
    weekly.until = "2027-03-31";
    var o = weekly.to_graph (first, "W. Europe Standard Time");
    var pattern = o.get_object_member ("pattern");
    expect (pattern.get_string_member ("type") == "weekly", "weekly type");
    expect (pattern.get_int_member ("interval") == 2, "interval");
    expect (pattern.get_array_member ("daysOfWeek").get_string_element (0) == "thursday", "weekday");
    var range = o.get_object_member ("range");
    expect (range.get_string_member ("type") == "endDate", "end date");
    expect (range.get_string_member ("startDate") == "2026-12-10", "start date");

    var node = new Json.Node (Json.NodeType.OBJECT);
    node.set_object (o);
    var back = Mail.Recurrence.from_graph (node);
    expect (back != null && back.choice_id () == "biweekly" && back.until == "2027-03-31", "round trip");

    var weekdays = new Mail.Recurrence.choice ("weekdays").to_graph (first, "UTC");
    var wnode = new Json.Node (Json.NodeType.OBJECT);
    wnode.set_object (weekdays);
    expect (Mail.Recurrence.from_graph (wnode).choice_id () == "weekdays", "weekdays round trip");

    var parser = new Json.Parser ();
    try {
        parser.load_from_data ("""{"pattern":{"type":"relativeMonthly","interval":1,"daysOfWeek":["monday"],"index":"first"},"range":{"type":"noEnd","startDate":"2026-12-07"}}""");
    } catch (Error e) {
        error ("%s", e.message);
    }
    var custom = Mail.Recurrence.from_graph (parser.get_root ());
    expect (custom != null && !custom.editable, "relative monthly stays custom");

    var stored = Mail.Recurrence.from_json (wnode);
    expect (stored == null, "a Graph pattern is not a stored rule");
    var keep = new Json.Node (Json.NodeType.OBJECT);
    keep.set_object (weekly.to_json ());
    expect (Mail.Recurrence.equal (Mail.Recurrence.from_json (keep), weekly), "storage round trip");
}

void test_rrule () {
    var monday = new DateTime.local (2026, 12, 14, 9, 30, 0);
    var weekly = new Mail.Recurrence.choice ("biweekly");
    assert (weekly.to_rrule (monday, false) == "RRULE:FREQ=WEEKLY;BYDAY=MO;INTERVAL=2");
    var work = new Mail.Recurrence.choice ("weekdays");
    work.until = "2027-01-31";
    assert (work.to_rrule (monday, true) == "RRULE:FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR;UNTIL=20270131");
    var timed = work.to_rrule (monday, false);
    assert (timed.has_prefix ("RRULE:FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR;UNTIL=20270131T") || timed.has_prefix ("RRULE:FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR;UNTIL=20270201T"));
    assert (new Mail.Recurrence.choice ("monthly").to_rrule (monday, false) == "RRULE:FREQ=MONTHLY;BYMONTHDAY=14");

    /* Back: every rule Letter writes reads as the same choice. */
    foreach (var choice in Mail.Recurrence.CHOICES) {
        var rule = new Mail.Recurrence.choice (choice);
        rule.until = "2027-03-01";
        var back = Mail.Recurrence.from_rrule (rule.to_rrule (monday, false));
        assert (back != null && back.choice_id () == choice);
        assert (back.until == "2027-03-01");
        back = Mail.Recurrence.from_rrule ("EXDATE;TZID=Europe/Rome:20261221T093000\n" + rule.to_rrule (monday, true));
        assert (back != null && back.choice_id () == choice && back.until == "2027-03-01");
    }
    var counted = Mail.Recurrence.from_rrule ("RRULE:FREQ=DAILY;COUNT=5");
    assert (counted != null && counted.choice_id () == "custom");
    var two_days = Mail.Recurrence.from_rrule ("RRULE:FREQ=WEEKLY;BYDAY=TU,TH");
    assert (two_days != null && two_days.choice_id () == "custom");
    assert (Mail.Recurrence.from_rrule ("EXDATE:20261221") == null);
}

int main (string[] args) {
    Intl.setlocale (LocaleCategory.ALL, "C");
    Test.init (ref args);
    Test.add_func ("/recurrence/occurrences", test_occurrences);
    Test.add_func ("/recurrence/graph", test_graph);
    Test.add_func ("/recurrence/rrule", test_rrule);
    return Test.run ();
}
