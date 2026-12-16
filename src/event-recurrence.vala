/* How an event repeats. Letter edits the common rules (every day, every
 * weekday, every week or two, every month, every year, until a date);
 * anything else Outlook can express is kept as "custom" and left alone. */
public class Mail.Recurrence : Object {
    /* "daily", "weekdays", "weekly", "monthly", "yearly" or "custom". */
    public string freq = "daily";
    public int interval = 1;
    /* Last day an occurrence may start (YYYY-MM-DD), "" for no end. */
    public string until = "";
    /* Occurrences taken out of the series (YYYY-MM-DD), local calendars. */
    public string[] skip = {};
    /* Outlook's own wording of a custom rule, shown as is. */
    public string custom_label = "";

    public const string[] CHOICES = { "daily", "weekdays", "weekly", "biweekly", "monthly", "yearly" };

    public Recurrence.choice (string choice) {
        if (choice == "biweekly") {
            this.freq = "weekly";
            this.interval = 2;
        } else {
            this.freq = choice;
        }
    }

    /* The editor's name for this rule, or "custom". */
    public string choice_id () {
        if (this.freq == "weekly" && this.interval == 2)
            return "biweekly";
        if (this.interval != 1 || this.freq == "custom")
            return "custom";
        return this.freq;
    }

    public bool editable { get { return choice_id () != "custom"; } }

    public Recurrence copy () {
        var other = new Recurrence ();
        other.freq = this.freq;
        other.interval = this.interval;
        other.until = this.until;
        other.skip = this.skip;
        other.custom_label = this.custom_label;
        return other;
    }

    /* Same rule as far as the server is concerned (skips are local). */
    public bool same_rule (Recurrence? other) {
        return other != null && other.freq == this.freq && other.interval == this.interval
            && other.until == this.until;
    }

    public static bool equal (Recurrence? a, Recurrence? b) {
        if (a == null || b == null)
            return a == null && b == null;
        return a.same_rule (b);
    }

    public static string label_for (string choice, DateTime start) {
        switch (choice) {
        case "daily":
            return _("Every day");
        case "weekdays":
            return _("Every weekday (Monday to Friday)");
        case "weekly":
            return _("Every week on %s").printf (start.format ("%A"));
        case "biweekly":
            return _("Every 2 weeks on %s").printf (start.format ("%A"));
        case "monthly":
            return _("Every month on day %d").printf (start.get_day_of_month ());
        case "yearly":
            return _("Every year on %s").printf (start.format ("%e %B").chug ());
        default:
            return _("Custom");
        }
    }

    public string label (DateTime start) {
        if (choice_id () == "custom")
            return this.custom_label.length > 0 ? this.custom_label : _("Custom repeat");
        return label_for (choice_id (), start);
    }

    /* ---------- occurrences ---------- */

    public bool occurs_on (DateTime first_start, DateTime day) {
        var first = day_only (first_start);
        var d = day_only (day);
        if (d.compare (first) < 0)
            return false;
        var key = d.format ("%Y-%m-%d");
        if (this.until.length > 0 && key > this.until)
            return false;
        foreach (var skipped in this.skip) {
            if (skipped == key)
                return false;
        }
        var step = this.interval < 1 ? 1 : this.interval;
        var days = (int) (d.difference (first) / TimeSpan.DAY);
        switch (this.freq) {
        case "daily":
            return days % step == 0;
        case "weekdays":
            return d.get_day_of_week () <= 5;
        case "weekly":
            return days % 7 == 0 && (days / 7) % step == 0;
        case "monthly":
            var months = (d.get_year () - first.get_year ()) * 12 + d.get_month () - first.get_month ();
            return d.get_day_of_month () == first.get_day_of_month () && months % step == 0;
        case "yearly":
            return d.get_month () == first.get_month ()
                && d.get_day_of_month () == first.get_day_of_month ()
                && (d.get_year () - first.get_year ()) % step == 0;
        default:
            return false;
        }
    }

    /* Start times of occurrences beginning on days in [from, to). */
    public GenericArray<DateTime> starts_between (DateTime first_start, DateTime from, DateTime to, uint limit = 1000) {
        var list = new GenericArray<DateTime> ();
        var day = day_only (from);
        var first = day_only (first_start);
        if (day.compare (first) < 0)
            day = first;
        var end = day_only (to);
        while (day.compare (end) < 0 && list.length < limit) {
            if (occurs_on (first_start, day)) {
                list.add (new DateTime.local (day.get_year (), day.get_month (), day.get_day_of_month (),
                    first_start.get_hour (), first_start.get_minute (), 0));
            }
            day = day.add_days (1);
        }
        return list;
    }

    private static DateTime day_only (DateTime t) {
        return new DateTime.local (t.get_year (), t.get_month (), t.get_day_of_month (), 0, 0, 0);
    }

    /* ---------- storage ---------- */

    public Json.Object to_json () {
        var o = new Json.Object ();
        o.set_string_member ("freq", this.freq);
        o.set_int_member ("interval", this.interval);
        if (this.until.length > 0)
            o.set_string_member ("until", this.until);
        if (this.skip.length > 0) {
            var list = new Json.Array ();
            foreach (var day in this.skip)
                list.add_string_element (day);
            o.set_array_member ("skip", list);
        }
        if (this.custom_label.length > 0)
            o.set_string_member ("label", this.custom_label);
        return o;
    }

    public static Recurrence? from_json (Json.Node? node) {
        if (node == null || node.get_node_type () != Json.NodeType.OBJECT)
            return null;
        var o = node.get_object ();
        var rule = new Recurrence ();
        rule.freq = o.has_member ("freq") ? o.get_string_member ("freq") : "";
        if (rule.freq.length == 0)
            return null;
        rule.interval = o.has_member ("interval") ? (int) o.get_int_member ("interval") : 1;
        rule.until = o.has_member ("until") ? o.get_string_member ("until") : "";
        rule.custom_label = o.has_member ("label") ? o.get_string_member ("label") : "";
        if (o.has_member ("skip")) {
            string[] days = {};
            foreach (var day in o.get_array_member ("skip").get_elements ())
                days += day.get_string ();
            rule.skip = days;
        }
        return rule;
    }

    /* ---------- Microsoft Graph ---------- */

    private const string[] WEEKDAYS = { "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday" };

    /* patternedRecurrence for a series whose first event starts at start. */
    public Json.Object to_graph (DateTime start, string zone) {
        var pattern = new Json.Object ();
        var step = this.interval < 1 ? 1 : this.interval;
        switch (this.freq) {
        case "weekdays":
            pattern.set_string_member ("type", "weekly");
            pattern.set_int_member ("interval", 1);
            var days = new Json.Array ();
            for (int i = 0; i < 5; i++)
                days.add_string_element (WEEKDAYS[i]);
            pattern.set_array_member ("daysOfWeek", days);
            pattern.set_string_member ("firstDayOfWeek", "monday");
            break;
        case "weekly":
            pattern.set_string_member ("type", "weekly");
            pattern.set_int_member ("interval", step);
            var days = new Json.Array ();
            days.add_string_element (WEEKDAYS[start.get_day_of_week () - 1]);
            pattern.set_array_member ("daysOfWeek", days);
            pattern.set_string_member ("firstDayOfWeek", "monday");
            break;
        case "monthly":
            pattern.set_string_member ("type", "absoluteMonthly");
            pattern.set_int_member ("interval", step);
            pattern.set_int_member ("dayOfMonth", start.get_day_of_month ());
            break;
        case "yearly":
            pattern.set_string_member ("type", "absoluteYearly");
            pattern.set_int_member ("interval", step);
            pattern.set_int_member ("dayOfMonth", start.get_day_of_month ());
            pattern.set_int_member ("month", start.get_month ());
            break;
        default:
            pattern.set_string_member ("type", "daily");
            pattern.set_int_member ("interval", step);
            break;
        }
        var range = new Json.Object ();
        range.set_string_member ("startDate", start.format ("%Y-%m-%d"));
        if (this.until.length > 0) {
            range.set_string_member ("type", "endDate");
            range.set_string_member ("endDate", this.until);
        } else {
            range.set_string_member ("type", "noEnd");
        }
        range.set_string_member ("recurrenceTimeZone", zone);
        var root = new Json.Object ();
        root.set_object_member ("pattern", pattern);
        root.set_object_member ("range", range);
        return root;
    }

    public static Recurrence? from_graph (Json.Node? node) {
        if (node == null || node.get_node_type () != Json.NodeType.OBJECT)
            return null;
        var o = node.get_object ();
        if (!o.has_member ("pattern") || o.get_member ("pattern").get_node_type () != Json.NodeType.OBJECT)
            return null;
        var pattern = o.get_object_member ("pattern");
        var type = pattern.has_member ("type") ? pattern.get_string_member ("type") : "";
        var rule = new Recurrence ();
        rule.interval = pattern.has_member ("interval") ? (int) pattern.get_int_member ("interval") : 1;
        string[] days = {};
        if (pattern.has_member ("daysOfWeek") && pattern.get_member ("daysOfWeek").get_node_type () == Json.NodeType.ARRAY) {
            foreach (var day in pattern.get_array_member ("daysOfWeek").get_elements ())
                days += day.get_string ().down ();
        }
        switch (type) {
        case "daily":
            rule.freq = "daily";
            break;
        case "weekly":
            if (days.length == 5 && rule.interval == 1 && !("saturday" in days) && !("sunday" in days))
                rule.freq = "weekdays";
            else if (days.length == 1)
                rule.freq = "weekly";
            else
                rule.freq = "custom";
            break;
        case "absoluteMonthly":
            rule.freq = "monthly";
            break;
        case "absoluteYearly":
            rule.freq = "yearly";
            break;
        default:
            rule.freq = "custom";
            break;
        }
        if (o.has_member ("range") && o.get_member ("range").get_node_type () == Json.NodeType.OBJECT) {
            var range = o.get_object_member ("range");
            var kind = range.has_member ("type") ? range.get_string_member ("type") : "noEnd";
            if (kind == "endDate" && range.has_member ("endDate"))
                rule.until = range.get_string_member ("endDate");
            else if (kind == "numbered")
                rule.freq = "custom";
        }
        if (rule.freq == "custom")
            rule.custom_label = _("Custom repeat (set in Outlook)");
        return rule;
    }

    /* ---------- iCalendar RRULE (Google) ---------- */

    private const string[] BYDAY = { "MO", "TU", "WE", "TH", "FR", "SA", "SU" };

    /* "RRULE:…" for a series whose first event starts at start. An all-day
     * series ends on a date, a timed one at the end of its last day (UTC). */
    public string to_rrule (DateTime start, bool all_day) {
        var step = this.interval < 1 ? 1 : this.interval;
        var rule = new StringBuilder ("RRULE:");
        switch (this.freq) {
        case "weekdays":
            rule.append ("FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR");
            break;
        case "weekly":
            rule.append ("FREQ=WEEKLY;BYDAY=%s".printf (BYDAY[start.get_day_of_week () - 1]));
            break;
        case "monthly":
            rule.append ("FREQ=MONTHLY;BYMONTHDAY=%d".printf (start.get_day_of_month ()));
            break;
        case "yearly":
            rule.append ("FREQ=YEARLY");
            break;
        default:
            rule.append ("FREQ=DAILY");
            break;
        }
        if (step > 1 && this.freq != "weekdays")
            rule.append (";INTERVAL=%d".printf (step));
        int year = 0, month = 0, day = 0;
        if (this.until.length == 10
            && int.try_parse (this.until.substring (0, 4), out year, null, 10)
            && int.try_parse (this.until.substring (5, 2), out month, null, 10)
            && int.try_parse (this.until.substring (8, 2), out day, null, 10)) {
            if (all_day) {
                rule.append (";UNTIL=%04d%02d%02d".printf (year, month, day));
            } else {
                var last = new DateTime.local (year, month, day, 23, 59, 59);
                rule.append (";UNTIL=" + last.to_utc ().format ("%Y%m%dT%H%M%SZ"));
            }
        }
        return rule.str;
    }

    /* Google's recurrence lines. Rules Letter does not edit are "custom". */
    public static Recurrence? from_rrule (string lines) {
        string? found = null;
        foreach (var line in lines.split ("\n")) {
            if (line.strip ().up ().has_prefix ("RRULE:")) {
                found = line.strip ().substring (6);
                break;
            }
        }
        if (found == null)
            return null;
        var rule = new Recurrence ();
        var freq = "";
        string[] days = {};
        var other = false;
        foreach (var part in found.split (";")) {
            var eq = part.index_of_char ('=');
            if (eq <= 0)
                continue;
            var key = part.substring (0, eq).up ();
            var value = part.substring (eq + 1).up ();
            switch (key) {
            case "FREQ":
                freq = value;
                break;
            case "INTERVAL":
                int step = 1;
                if (int.try_parse (value, out step, null, 10) && step > 0)
                    rule.interval = step;
                break;
            case "BYDAY":
                days = value.split (",");
                break;
            case "UNTIL":
                if (value.length >= 8) {
                    int year = 0, month = 0, day = 0;
                    if (int.try_parse (value.substring (0, 4), out year, null, 10)
                        && int.try_parse (value.substring (4, 2), out month, null, 10)
                        && int.try_parse (value.substring (6, 2), out day, null, 10)) {
                        var last = new DateTime.local (year, month, day, 12, 0, 0);
                        /* A UTC end time names the local day it falls on. */
                        if (value.length >= 15 && value.has_suffix ("Z")) {
                            int hour = 0, minute = 0;
                            int.try_parse (value.substring (9, 2), out hour, null, 10);
                            int.try_parse (value.substring (11, 2), out minute, null, 10);
                            last = new DateTime.utc (year, month, day, hour, minute, 0).to_local ();
                        }
                        rule.until = last.format ("%Y-%m-%d");
                    }
                }
                break;
            case "BYMONTHDAY":
            case "BYMONTH":
            case "WKST":
                break;
            default:
                other = true;
                break;
            }
        }
        switch (freq) {
        case "DAILY":
            rule.freq = "daily";
            break;
        case "WEEKLY":
            if (days.length == 5 && rule.interval == 1 && !("SA" in days) && !("SU" in days))
                rule.freq = "weekdays";
            else if (days.length <= 1)
                rule.freq = "weekly";
            else
                rule.freq = "custom";
            break;
        case "MONTHLY":
            rule.freq = days.length == 0 ? "monthly" : "custom";
            break;
        case "YEARLY":
            rule.freq = "yearly";
            break;
        default:
            rule.freq = "custom";
            break;
        }
        if (other)
            rule.freq = "custom";
        return rule;
    }
}
