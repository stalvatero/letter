/* Time helpers for the event editor: forgiving time entry, durations and
 * free-slot search. No GTK here, so the rules are unit-tested. */
namespace Mail.CalendarTime {
    public const int STEP_MINUTES = 15;

    /**
     * Reads a clock time the way people type it: "9", "930", "0930",
     * "9:30", "9.30", "9h30", "21:15", "3pm", "3:30 pm", "12am".
     */
    public bool parse_time (string text, out int hour, out int minute) {
        hour = 0;
        minute = 0;
        var t = text.strip ().down ().replace (" ", "");
        if (t.length == 0)
            return false;
        int meridiem = 0; /* 0 none, 1 am, 2 pm */
        foreach (var suffix in new string[] { "a.m.", "p.m.", "am", "pm", "a", "p" }) {
            if (t.has_suffix (suffix) && t.length > suffix.length) {
                meridiem = suffix.has_prefix ("a") ? 1 : 2;
                t = t.substring (0, t.length - suffix.length);
                break;
            }
        }
        string hour_text;
        string minute_text;
        var sep = -1;
        for (int i = 0; i < t.length; i++) {
            var c = t[i];
            if (c == ':' || c == '.' || c == 'h') {
                sep = i;
                break;
            }
        }
        if (sep >= 0) {
            hour_text = t.substring (0, sep);
            minute_text = t.substring (sep + 1);
            if (minute_text.length == 0)
                minute_text = "0";
        } else {
            switch (t.length) {
            case 1:
            case 2:
                hour_text = t;
                minute_text = "0";
                break;
            case 3:
                hour_text = t.substring (0, 1);
                minute_text = t.substring (1);
                break;
            case 4:
                hour_text = t.substring (0, 2);
                minute_text = t.substring (2);
                break;
            default:
                return false;
            }
        }
        if (!all_digits (hour_text) || !all_digits (minute_text) || minute_text.length > 2)
            return false;
        int h = 0, m = 0;
        if (!int.try_parse (hour_text, out h, null, 10) || !int.try_parse (minute_text, out m, null, 10))
            return false;
        if (m < 0 || m > 59)
            return false;
        if (meridiem != 0) {
            if (h < 1 || h > 12)
                return false;
            if (meridiem == 1)
                h = h == 12 ? 0 : h;
            else
                h = h == 12 ? 12 : h + 12;
        }
        if (h < 0 || h > 23)
            return false;
        hour = h;
        minute = m;
        return true;
    }

    private bool all_digits (string text) {
        if (text.length == 0)
            return false;
        for (int i = 0; i < text.length; i++) {
            if (!text[i].isdigit ())
                return false;
        }
        return true;
    }

    /** "15 min", "1 h", "1 h 30 min", "2 days", "1 day 2 h". */
    public string format_duration (int64 minutes) {
        if (minutes < 0)
            minutes = 0;
        var days = (int) (minutes / (24 * 60));
        var hours = (int) ((minutes / 60) % 24);
        var mins = (int) (minutes % 60);
        var parts = new GenericArray<string> ();
        if (days > 0)
            parts.add (ngettext ("%d day", "%d days", days).printf (days));
        if (hours > 0)
            parts.add (_("%d h").printf (hours));
        if (mins > 0 || parts.length == 0)
            parts.add (_("%d min").printf (mins));
        return string.joinv (" ", parts.data);
    }

    /** Rounds up to the next STEP_MINUTES boundary (exact boundaries stay). */
    public DateTime round_up (DateTime t) {
        var base_time = new DateTime.local (t.get_year (), t.get_month (), t.get_day_of_month (), t.get_hour (), t.get_minute (), 0);
        var rem = base_time.get_minute () % STEP_MINUTES;
        if (rem == 0 && t.get_second () == 0)
            return base_time;
        return base_time.add_minutes (STEP_MINUTES - rem);
    }

    /**
     * First start on or after `from` where `length` minutes fit between the
     * busy ranges (unix seconds, pairs), searching until `limit`. Falls
     * back to `from` when the day is full.
     */
    public DateTime first_free (DateTime from, int length, int64[] busy_start, int64[] busy_end, DateTime limit) {
        var candidate = from;
        for (int guard = 0; guard < 200; guard++) {
            var s = candidate.to_unix ();
            var e = s + length * 60;
            if (e > limit.to_unix ())
                return from;
            int64 push_to = -1;
            for (int i = 0; i < busy_start.length; i++) {
                if (busy_start[i] < e && busy_end[i] > s && busy_end[i] > push_to)
                    push_to = busy_end[i];
            }
            if (push_to < 0)
                return candidate;
            candidate = round_up (new DateTime.from_unix_local (push_to));
        }
        return from;
    }
}
