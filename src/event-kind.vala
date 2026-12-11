/* Event kinds: Letter's own event types. One choice gives an event its
 * icon and, for new events, sensible defaults (length, all day). Ids are
 * stable English words stored with the event; labels are translated. */

namespace Mail.EventKind {
    public const string[] IDS = {
        "meeting", "call", "video", "travel", "meal", "birthday",
        "health", "sport", "holiday", "deadline", "work", "study",
    };

    public bool is_known (string? id) {
        if (id == null || id.length == 0)
            return false;
        foreach (var known in IDS) {
            if (known == id)
                return true;
        }
        return false;
    }

    public string label (string id) {
        switch (id) {
        case "meeting": return _("Meeting");
        case "call": return _("Call");
        case "video": return _("Video call");
        case "travel": return _("Travel");
        case "meal": return _("Lunch or dinner");
        case "birthday": return _("Birthday");
        case "health": return _("Health");
        case "sport": return _("Sport");
        case "holiday": return _("Holiday");
        case "deadline": return _("Deadline");
        case "work": return _("Work");
        case "study": return _("Study");
        default: return C_("event kind", "None");
        }
    }

    /* Icon name, unthemed: callers pass it through Utils.icon (). */
    public string icon (string id) {
        if (!is_known (id))
            return "letter-event-none-symbolic";
        return "letter-event-%s-symbolic".printf (id);
    }

    /* Length a new event of this kind starts with, in minutes; 0 keeps the
     * editor's own default. */
    public int default_minutes (string id) {
        switch (id) {
        case "call":
        case "video":
            return 30;
        case "meeting":
            return 60;
        case "meal":
            return 90;
        default:
            return 0;
        }
    }

    /* Reminder a new event starts with, in minutes before the start (-1
     * none). All-day events remind the day before at 9:00. */
    public int default_reminder (string id, bool all_day) {
        if (id == "holiday")
            return -1;
        return all_day ? ALL_DAY_DAY_BEFORE : 15;
    }

    /* How a new event shows to others (Graph showAs). */
    public string default_show_as (string id, bool all_day) {
        if (id == "travel" || id == "holiday")
            return "oof";
        if (id == "birthday" || all_day)
            return "free";
        return "busy";
    }

    /* Minutes from 9:00 the day before to midnight. */
    public const int ALL_DAY_DAY_BEFORE = 15 * 60;

    public bool default_all_day (string id) {
        return id == "birthday" || id == "holiday" || id == "deadline";
    }

    /* Keywords per kind, most specific kinds first ("call su Teams" is a
     * video call). Words of five letters or more match as prefixes
     * ("riunioni", "compleanno"); shorter ones must match whole. */
    private const string[] RULES = {
        "video:teams videochiamata videocall webex zoom skype meet videoconferenza",
        "birthday:compleann birthday bday",
        "deadline:scadenz deadline consegna bolletta pagamento f24 rata",
        "holiday:ferie vacanz holiday vacation",
        "health:medico dentista visita ospedale doctor dentist fisioterapia farmacia oculista pediatra",
        "travel:volo treno viaggio aeroporto flight trip partenza trasferta hotel",
        "meal:pranzo cena colazione aperitivo lunch dinner breakfast brunch",
        "sport:palestra calcetto corsa gym running tennis padel piscina yoga allenamento",
        "study:esame esami lezion corso università universita study exam lesson course webinar studio",
        "call:chiamat telefonat call telefono phone",
        "meeting:riunion meeting incontro standup stand-up sync review revisione workshop",
        "work:lavoro ufficio progetto cliente work office project",
    };

    /* Best kind for a title, or "" when nothing fits. */
    public string suggest (string title) {
        var words = new GenericArray<string> ();
        var current = new StringBuilder ();
        var folded = title.casefold ();
        int index = 0;
        unichar c;
        while (folded.get_next_char (ref index, out c)) {
            if (c.isalnum () || c == '-') {
                current.append_unichar (c);
            } else if (current.len > 0) {
                words.add (current.str);
                current.truncate ();
            }
        }
        if (current.len > 0)
            words.add (current.str);
        if (words.length == 0)
            return "";
        foreach (var rule in RULES) {
            var colon = rule.index_of_char (':');
            var kind = rule.substring (0, colon);
            foreach (var key in rule.substring (colon + 1).split (" ")) {
                for (uint i = 0; i < words.length; i++) {
                    var word = words[i];
                    if (key.char_count () >= 5 ? word.has_prefix (key) : word == key)
                        return kind;
                }
            }
        }
        return "";
    }
}
