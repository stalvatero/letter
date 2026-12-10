/* Event editor time rules: forgiving entry, durations, free slots. */

void expect_time (string text, int hour, int minute) {
    int h, m;
    if (!Mail.CalendarTime.parse_time (text, out h, out m))
        error ("“%s” should parse", text);
    if (h != hour || m != minute)
        error ("“%s” → %02d:%02d, expected %02d:%02d", text, h, m, hour, minute);
}

void expect_reject (string text) {
    int h, m;
    if (Mail.CalendarTime.parse_time (text, out h, out m))
        error ("“%s” should be rejected (got %02d:%02d)", text, h, m);
}

void test_parse () {
    expect_time ("9", 9, 0);
    expect_time ("09", 9, 0);
    expect_time ("930", 9, 30);
    expect_time ("0930", 9, 30);
    expect_time ("1530", 15, 30);
    expect_time ("9:30", 9, 30);
    expect_time ("9.30", 9, 30);
    expect_time ("9h30", 9, 30);
    expect_time ("21:15", 21, 15);
    expect_time ("08:09", 8, 9);
    expect_time ("3pm", 15, 0);
    expect_time ("3:30 pm", 15, 30);
    expect_time ("12am", 0, 0);
    expect_time ("12pm", 12, 0);
    expect_time (" 7 ", 7, 0);
    expect_time ("18:", 18, 0);
}

void test_reject () {
    expect_reject ("");
    expect_reject ("24");
    expect_reject ("25:00");
    expect_reject ("9:60");
    expect_reject ("13pm");
    expect_reject ("abc");
    expect_reject ("12345");
    expect_reject ("9:5x");
}

void test_duration () {
    assert (Mail.CalendarTime.format_duration (15) == "15 min");
    assert (Mail.CalendarTime.format_duration (60) == "1 h");
    assert (Mail.CalendarTime.format_duration (90) == "1 h 30 min");
    assert (Mail.CalendarTime.format_duration (24 * 60) == "1 day");
    assert (Mail.CalendarTime.format_duration (2 * 24 * 60 + 120) == "2 days 2 h");
    assert (Mail.CalendarTime.format_duration (0) == "0 min");
}

void test_round_up () {
    var t = new DateTime.local (2026, 12, 10, 9, 7, 0);
    var r = Mail.CalendarTime.round_up (t);
    assert (r.get_hour () == 9 && r.get_minute () == 15);
    var exact = new DateTime.local (2026, 12, 10, 9, 30, 0);
    assert (Mail.CalendarTime.round_up (exact).get_minute () == 30);
    var late = new DateTime.local (2026, 12, 10, 9, 50, 0);
    var l = Mail.CalendarTime.round_up (late);
    assert (l.get_hour () == 10 && l.get_minute () == 0);
}

void test_first_free () {
    var day = new DateTime.local (2026, 12, 10, 0, 0, 0);
    var from = day.add_hours (9);
    var limit = day.add_days (1);
    /* Busy 9:00–10:00 and 10:00–10:30 → first free hour is 10:30. */
    int64[] s = { day.add_hours (9).to_unix (), day.add_hours (10).to_unix () };
    int64[] e = { day.add_hours (10).to_unix (), day.add_minutes (630).to_unix () };
    var free = Mail.CalendarTime.first_free (from, 60, s, e, limit);
    assert (free.get_hour () == 10 && free.get_minute () == 30);
    /* Nothing busy: stays put. */
    int64[] none = {};
    assert (Mail.CalendarTime.first_free (from, 60, none, none, limit).get_hour () == 9);
    /* No room before the limit: falls back to the start. */
    int64[] all_s = { day.to_unix () };
    int64[] all_e = { limit.to_unix () };
    assert (Mail.CalendarTime.first_free (from, 60, all_s, all_e, limit).get_hour () == 9);
}

int main (string[] args) {
    Environment.set_variable ("LANGUAGE", "C", true);
    Test.init (ref args);
    Test.add_func ("/calendar-time/parse", test_parse);
    Test.add_func ("/calendar-time/reject", test_reject);
    Test.add_func ("/calendar-time/duration", test_duration);
    Test.add_func ("/calendar-time/round-up", test_round_up);
    Test.add_func ("/calendar-time/first-free", test_first_free);
    return Test.run ();
}
