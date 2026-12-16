/**
 * Google contacts over CardDAV, for Letter's engine.
 *
 * The People API is not enabled on GNOME Online Accounts' Google client,
 * CardDAV is (the "carddav" scope). Google refuses addressbook-query, so a
 * book is read as PROPFIND (who is in it) plus addressbook-multiget (their
 * vCards). Contacts come back as LetterGraph.BookContact, the model the
 * contacts view already shows; a contact's id is its resource name.
 *
 * Changes are written as vCard 3.0. An update starts from the card on the
 * server and replaces only what Letter edits (names, emails, phones,
 * company, title, address, notes, categories): the picture, birthday,
 * labels and anything else Google keeps stay as they were.
 *
 * Sync helpers for worker threads, same MainLoop + Soup pattern as Graph.
 */
public class LetterGoogle.ContactBook : Object {
    /* Server path of the collection, ending in "/". */
    public string href = "";
    public string name = "";
    public bool is_default;
}

public class LetterGoogle.Contacts : Object {
    private const string HOST = "https://www.googleapis.com";
    private const int BATCH = 200;

    private Soup.Session session;
    private string access_token;

    public Contacts (string access_token) {
        this.access_token = access_token;
        this.session = new Soup.Session ();
        this.session.timeout = 60;
    }

    /** The account's address books ("default" is My Contacts). */
    public GenericArray<ContactBook> list_books_sync (string email, Cancellable? cancellable = null) throws Error {
        var home = "/carddav/v1/principals/%s/lists/".printf (Uri.escape_string (email, "@", false));
        var body = "<?xml version=\"1.0\" encoding=\"utf-8\"?>"
            + "<d:propfind xmlns:d=\"DAV:\"><d:prop><d:resourcetype/><d:displayname/></d:prop></d:propfind>";
        var answers = dav_sync ("PROPFIND", home, "1", body, cancellable);
        var books = new GenericArray<ContactBook> ();
        for (uint i = 0; i < answers.length; i++) {
            var a = answers[i];
            if (!a.addressbook)
                continue;
            var is_default = a.href.has_suffix ("/default/");
            books.add (new ContactBook () {
                href = a.href,
                name = a.displayname.strip (),
                is_default = is_default,
            });
        }
        books.sort_with_data ((x, y) => {
            if (x.is_default != y.is_default)
                return x.is_default ? -1 : 1;
            return x.name.collate (y.name);
        });
        return books;
    }

    /**
     * Every contact of a book, sorted by name. Pictures sent inside the
     * vCards land in photos (contact id → image bytes).
     */
    public GenericArray<LetterGraph.BookContact> list_contacts_sync (
        string book_href,
        HashTable<string, Bytes> photos,
        Cancellable? cancellable = null
    ) throws Error {
        var listing = "<?xml version=\"1.0\" encoding=\"utf-8\"?>"
            + "<d:propfind xmlns:d=\"DAV:\"><d:prop><d:getetag/></d:prop></d:propfind>";
        var members = dav_sync ("PROPFIND", book_href, "1", listing, cancellable);
        var hrefs = new GenericArray<string> ();
        for (uint i = 0; i < members.length; i++) {
            if (!members[i].href.has_suffix ("/"))
                hrefs.add (members[i].href);
        }

        var people = new GenericArray<LetterGraph.BookContact> ();
        for (uint start = 0; start < hrefs.length; start += BATCH) {
            if (cancellable != null && cancellable.is_cancelled ())
                throw new IOError.CANCELLED ("cancelled");
            var body = new StringBuilder ("<?xml version=\"1.0\" encoding=\"utf-8\"?>");
            body.append ("<c:addressbook-multiget xmlns:d=\"DAV:\" xmlns:c=\"urn:ietf:params:xml:ns:carddav\">");
            body.append ("<d:prop><d:getetag/><c:address-data/></d:prop>");
            for (uint i = start; i < hrefs.length && i < start + BATCH; i++)
                body.append ("<d:href>%s</d:href>".printf (Markup.escape_text (hrefs[i])));
            body.append ("</c:addressbook-multiget>");
            var cards = dav_sync ("REPORT", book_href, "1", body.str, cancellable);
            for (uint i = 0; i < cards.length; i++) {
                if (cards[i].address_data.length == 0)
                    continue;
                Bytes? photo;
                var person = contact_from_vcard (cards[i].address_data, out photo);
                if (person == null)
                    continue;
                person.id = resource_name (cards[i].href);
                if (photo != null && person.id.length > 0)
                    photos.set (person.id, photo);
                people.add (person);
            }
        }
        people.sort_with_data ((a, b) => a.name.collate (b.name));
        return people;
    }

    /* ---------- changes ---------- */

    /** A new contact in a book; returns its id (resource name). */
    public string create_contact_sync (string book_href, LetterGraph.BookContact person,
                                       Bytes? photo = null, Cancellable? cancellable = null) throws Error {
        var name = Uuid.string_random ();
        var card = vcard_for (person, null, name, photo);
        var href = book_href + name;
        var answer = http_sync ("PUT", href, card, "text/vcard; charset=utf-8", "*", null, cancellable);
        if (answer.status != 201 && answer.status != 204 && answer.status != 200)
            throw http_error ("PUT", answer);
        /* Google may file the card under a name of its own. */
        var location = answer.location;
        return location.length > 0 ? resource_name (location) : name;
    }

    /** The contact on the server with Letter's fields replaced. */
    public void update_contact_sync (string book_href, string id, LetterGraph.BookContact person,
                                     Bytes? photo = null, Cancellable? cancellable = null) throws Error {
        var href = book_href + Uri.escape_string (id, null, false);
        var current = http_sync ("GET", href, null, null, null, null, cancellable);
        if (current.status != 200)
            throw http_error ("GET", current);
        var card = vcard_for (person, current.body, id, photo);
        var answer = http_sync ("PUT", href, card, "text/vcard; charset=utf-8",
            null, current.etag.length > 0 ? current.etag : null, cancellable);
        if (answer.status < 200 || answer.status >= 300)
            throw http_error ("PUT", answer);
    }

    public void delete_contact_sync (string book_href, string id, Cancellable? cancellable = null) throws Error {
        var answer = http_sync ("DELETE", book_href + Uri.escape_string (id, null, false),
            null, null, null, null, cancellable);
        if (answer.status < 200 || answer.status >= 300)
            throw http_error ("DELETE", answer);
    }

    /* Names Letter writes; every other line of a card is kept. */
    private const string[] MANAGED = { "FN", "N", "EMAIL", "TEL", "ORG", "TITLE", "NOTE", "CATEGORIES", "ADR" };

    /**
     * The vCard 3.0 text for a contact. With previous (the card on the
     * server) its other lines are kept, and an email, phone or address
     * that did not change keeps its line (type, label) as it was. A JPEG
     * photo replaces the card's picture.
     */
    internal static string vcard_for (LetterGraph.BookContact person, string? previous, string uid,
                                      Bytes? photo = null) {
        var kept = new GenericArray<string> ();
        var old_emails = new GenericArray<Line> ();
        var old_phones = new GenericArray<Line> ();
        var old_adrs = new GenericArray<Line> ();
        var raw_of = new HashTable<Line, string> (direct_hash, direct_equal);
        string[] old_n = {};
        var has_uid = false;
        if (previous != null) {
            foreach (var raw in unfold (previous)) {
                var l = parse_line (raw);
                if (l == null)
                    continue;
                if (l.name == "BEGIN" || l.name == "END" || l.name == "VERSION" || l.name == "REV"
                    || l.name == "PRODID")
                    continue;
                if (l.name == "UID")
                    has_uid = true;
                if (l.name == "PHOTO" && photo != null)
                    continue;
                if (l.name in MANAGED) {
                    raw_of.set (l, raw);
                    if (l.name == "EMAIL")
                        old_emails.add (l);
                    else if (l.name == "TEL")
                        old_phones.add (l);
                    else if (l.name == "ADR")
                        old_adrs.add (l);
                    else if (l.name == "N")
                        old_n = split_components (l.value);
                    continue;
                }
                kept.add (raw);
            }
        }

        var lines = new GenericArray<string> ();
        var used_groups = new HashTable<string, bool> (str_hash, str_equal);
        lines.add ("FN:" + escape (person.name.strip ()));
        string[] n = { person.surname.strip (), person.given_name.strip (), "", "", "" };
        for (int i = 2; i < 5 && i < old_n.length; i++)
            n[i] = old_n[i];
        var n_text = new StringBuilder ("N:");
        for (int i = 0; i < 5; i++)
            n_text.append ((i > 0 ? ";" : "") + escape (n[i]));
        lines.add (n_text.str);

        var emails = new GenericArray<string> ();
        var phones = new GenericArray<string> ();
        if (person.email.strip ().length > 0)
            emails.add (person.email.strip ());
        if (person.phone.strip ().length > 0)
            phones.add (person.phone.strip ());
        for (uint i = 0; i < person.details.length; i++) {
            var d = person.details[i];
            if (d.label == "email")
                emails.add (d.value.strip ());
            else if (d.label == "phone")
                phones.add (d.value.strip ());
        }
        for (uint i = 0; i < emails.length; i++)
            lines.add (reuse_or (old_emails, emails[i], raw_of, used_groups,
                "EMAIL;TYPE=INTERNET%s:%s".printf (i == 0 ? ",PREF" : "", escape (emails[i]))));
        for (uint i = 0; i < phones.length; i++)
            lines.add (reuse_or (old_phones, phones[i], raw_of, used_groups,
                "TEL;TYPE=CELL%s:%s".printf (i == 0 ? ",PREF" : "", escape (phones[i]))));

        if (person.company.strip ().length > 0 || person.department.strip ().length > 0)
            lines.add ("ORG:%s;%s".printf (escape (person.company.strip ()), escape (person.department.strip ())));
        if (person.job_title.strip ().length > 0)
            lines.add ("TITLE:" + escape (person.job_title.strip ()));
        if (person.notes.strip ().length > 0)
            lines.add ("NOTE:" + escape (person.notes.strip ()));
        if (person.categories.length > 0) {
            var tags = new StringBuilder ("CATEGORIES:");
            for (uint i = 0; i < person.categories.length; i++)
                tags.append ((i > 0 ? "," : "") + escape (person.categories[i]));
            lines.add (tags.str);
        }

        /* The address Letter shows is one of the ADR lines (the preferred,
         * else the first): the others stay; that one changes or goes. */
        Line? shown = null;
        for (uint i = 0; i < old_adrs.length; i++) {
            if (format_address (split_components (old_adrs[i].value)).length == 0)
                continue;
            if (shown == null || (old_adrs[i].pref && !shown.pref))
                shown = old_adrs[i];
        }
        for (uint i = 0; i < old_adrs.length; i++) {
            if (old_adrs[i] == shown)
                continue;
            lines.add (raw_of.get (old_adrs[i]));
            if (old_adrs[i].group.length > 0)
                used_groups.set (old_adrs[i].group.down (), true);
        }
        var address = person.address.strip ();
        if (shown != null && format_address (split_components (shown.value)) == address) {
            lines.add (raw_of.get (shown));
            if (shown.group.length > 0)
                used_groups.set (shown.group.down (), true);
        } else if (address.length > 0) {
            lines.add ("ADR;TYPE=HOME:;;%s;;;;".printf (escape (address)));
        }

        /* Labels (itemN.X-ABLabel) follow their line: gone with it. */
        var out_text = new StringBuilder ("BEGIN:VCARD\r\nVERSION:3.0\r\n");
        if (!has_uid)
            out_text.append (fold ("UID:" + escape (uid)));
        foreach (var raw in kept) {
            var l = parse_line (raw);
            if (l != null && l.group.length > 0 && !used_groups.contains (l.group.down ())
                && group_had_managed (previous, l.group))
                continue;
            out_text.append (fold (raw));
        }
        foreach (var line in lines)
            out_text.append (fold (line));
        if (photo != null)
            out_text.append (fold ("PHOTO;ENCODING=b;TYPE=JPEG:" + Base64.encode (photo.get_data ())));
        out_text.append ("END:VCARD\r\n");
        return out_text.str;
    }

    /* The old line for this value (same text), else the new one. */
    private static string reuse_or (GenericArray<Line> old, string value, HashTable<Line, string> raw_of,
                                    HashTable<string, bool> used_groups, string fresh) {
        var want = value.strip ().down ();
        for (uint i = 0; i < old.length; i++) {
            var have = unescape (old[i].value).strip ();
            if (have.has_prefix ("tel:"))
                have = have.substring (4);
            if (have.down () != want)
                continue;
            var raw = raw_of.get (old[i]);
            if (old[i].group.length > 0)
                used_groups.set (old[i].group.down (), true);
            old.remove_index (i);
            return raw;
        }
        return fresh;
    }

    private static bool group_had_managed (string? previous, string group) {
        if (previous == null)
            return false;
        foreach (var raw in unfold (previous)) {
            var l = parse_line (raw);
            if (l != null && l.group.down () == group.down () && l.name in MANAGED)
                return true;
        }
        return false;
    }

    internal static string escape (string raw) {
        return raw.replace ("\\", "\\\\").replace ("\r\n", "\n").replace ("\n", "\\n")
            .replace (",", "\\,").replace (";", "\\;");
    }

    /* Lines of at most 75 octets, cut between characters. */
    private static string fold (string line) {
        if (line.length <= 75)
            return line + "\r\n";
        var out_text = new StringBuilder ();
        var width = 0;
        unichar c;
        int index = 0;
        int last = 0;
        while (line.get_next_char (ref index, out c)) {
            var size = index - last;
            if (width + size > (out_text.len == 0 ? 75 : 74)) {
                out_text.append ("\r\n ");
                width = 0;
            }
            out_text.append_len (line.offset (last), size);
            width += size;
            last = index;
        }
        out_text.append ("\r\n");
        return out_text.str;
    }

    /* Last path segment, without a ".vcf" ending. */
    internal static string resource_name (string href) {
        var path = href;
        while (path.has_suffix ("/"))
            path = path.substring (0, path.length - 1);
        var slash = path.last_index_of_char ('/');
        var name = slash >= 0 ? path.substring (slash + 1) : path;
        if (name.has_suffix (".vcf"))
            name = name.substring (0, name.length - 4);
        return Uri.unescape_string (name) ?? name;
    }

    /* ---------- vCard 3.0 / 4.0 ---------- */

    private class Line {
        public string group = "";
        public string name = "";
        public string[] types = {};
        public bool pref;
        public bool base64;
        public string value = "";
    }

    internal static LetterGraph.BookContact? contact_from_vcard (string text, out Bytes? photo) {
        photo = null;
        var person = new LetterGraph.BookContact ();
        var emails = new GenericArray<Line> ();
        var phones = new GenericArray<Line> ();
        var address = "";
        var address_pref = false;
        foreach (var line in unfold (text)) {
            var l = parse_line (line);
            if (l == null)
                continue;
            switch (l.name) {
            case "FN":
                person.name = unescape (l.value).strip ();
                break;
            case "N":
                var n = split_components (l.value);
                person.surname = n.length > 0 ? n[0].strip () : "";
                person.given_name = n.length > 1 ? n[1].strip () : "";
                break;
            case "EMAIL":
                if (unescape (l.value).strip ().length > 0)
                    emails.add (l);
                break;
            case "TEL":
                if (unescape (l.value).strip ().length > 0)
                    phones.add (l);
                break;
            case "ORG":
                var org = split_components (l.value);
                person.company = org.length > 0 ? org[0].strip () : "";
                person.department = org.length > 1 ? org[1].strip () : "";
                break;
            case "TITLE":
                person.job_title = unescape (l.value).strip ();
                break;
            case "NOTE":
                person.notes = unescape (l.value).strip ();
                break;
            case "ADR":
                if (address.length == 0 || (l.pref && !address_pref)) {
                    var formatted = format_address (split_components (l.value));
                    if (formatted.length > 0) {
                        address = formatted;
                        address_pref = l.pref;
                    }
                }
                break;
            case "BDAY":
                var day = format_birthday (unescape (l.value).strip ());
                if (day.length > 0)
                    person.add_detail (_("Birthday"), day, "other");
                break;
            case "URL":
                person.add_detail (_("Website"), unescape (l.value).strip (), "other");
                break;
            case "CATEGORIES":
                foreach (var tag in split_list (l.value))
                    person.add_category (tag);
                break;
            case "PHOTO":
                if (l.base64) {
                    var raw = Base64.decode (l.value.replace (" ", ""));
                    if (raw.length > 0)
                        photo = new Bytes (raw);
                } else if (l.value.has_prefix ("data:") && l.value.contains (";base64,")) {
                    var raw = Base64.decode (l.value.substring (l.value.index_of (";base64,") + 8));
                    if (raw.length > 0)
                        photo = new Bytes (raw);
                }
                break;
            }
        }
        person.address = address;
        order_preferred (emails);
        order_preferred (phones);
        for (uint i = 0; i < emails.length; i++) {
            var value = unescape (emails[i].value).strip ();
            if (i == 0)
                person.email = value;
            else
                person.add_detail ("email", value);
        }
        for (uint i = 0; i < phones.length; i++) {
            var value = unescape (phones[i].value).strip ();
            if (value.has_prefix ("tel:"))
                value = value.substring (4);
            if (i == 0)
                person.phone = value;
            else
                person.add_detail ("phone", value);
        }
        if (person.name.length == 0)
            person.join_name ();
        person.split_name_if_needed ();
        if (person.name.length == 0 && person.email.length == 0
            && person.phone.length == 0 && person.company.length == 0)
            return null;
        if (person.name.length == 0)
            person.name = person.email.length > 0 ? person.email
                : (person.phone.length > 0 ? person.phone : person.company);
        return person;
    }

    /* The preferred entry first; the rest keep their order. */
    private static void order_preferred (GenericArray<Line> lines) {
        for (uint i = 0; i < lines.length; i++) {
            if (!lines[i].pref)
                continue;
            if (i > 0) {
                var top = lines[i];
                lines.remove_index (i);
                lines.insert (0, top);
            }
            return;
        }
    }

    /* Folded lines joined back: a line starting with a space or tab goes on
     * with the previous one. */
    private static string[] unfold (string text) {
        string[] lines = {};
        var current = new StringBuilder ();
        var started = false;
        foreach (var raw in text.replace ("\r\n", "\n").replace ("\r", "\n").split ("\n")) {
            if (raw.length > 0 && (raw[0] == ' ' || raw[0] == '\t')) {
                current.append (raw.substring (1));
                continue;
            }
            if (started)
                lines += current.str;
            current.truncate (0);
            current.append (raw);
            started = true;
        }
        if (started && current.len > 0)
            lines += current.str;
        return lines;
    }

    /* "item1.TEL;TYPE=CELL,PREF:+39…" → name TEL, types, pref, value. */
    private static Line? parse_line (string line) {
        var colon = -1;
        var quoted = false;
        for (int i = 0; i < line.length; i++) {
            if (line[i] == '"')
                quoted = !quoted;
            else if (line[i] == ':' && !quoted) {
                colon = i;
                break;
            }
        }
        if (colon <= 0)
            return null;
        var head = line.substring (0, colon).split (";");
        var l = new Line () {
            value = line.substring (colon + 1),
        };
        var name = head[0].up ();
        var dot = name.last_index_of_char ('.');
        l.name = dot >= 0 ? name.substring (dot + 1) : name;
        l.group = dot >= 0 ? name.substring (0, dot) : "";
        for (int i = 1; i < head.length; i++) {
            var param = head[i];
            var eq = param.index_of_char ('=');
            var key = (eq >= 0 ? param.substring (0, eq) : "TYPE").up ();
            var value = eq >= 0 ? param.substring (eq + 1).replace ("\"", "") : param;
            if (key == "TYPE") {
                foreach (var t in value.split (",")) {
                    var type = t.strip ().up ();
                    if (type == "PREF")
                        l.pref = true;
                    else if (type.length > 0)
                        l.types += type;
                }
            } else if (key == "PREF") {
                l.pref = true;
            } else if (key == "ENCODING" && (value.up () == "B" || value.up () == "BASE64")) {
                l.base64 = true;
            }
        }
        return l;
    }

    internal static string unescape (string raw) {
        if (raw.index_of_char ('\\') < 0)
            return raw;
        var out_text = new StringBuilder ();
        for (int i = 0; i < raw.length; i++) {
            var c = raw[i];
            if (c == '\\' && i + 1 < raw.length) {
                var next = raw[i + 1];
                if (next == 'n' || next == 'N')
                    out_text.append_c ('\n');
                else
                    out_text.append_c (next);
                i++;
            } else {
                out_text.append_c (c);
            }
        }
        return out_text.str;
    }

    /* Structured value split on unescaped ";" (N, ORG, ADR). */
    private static string[] split_components (string raw) {
        return split_on (raw, ';');
    }

    /* List value split on unescaped "," (CATEGORIES). */
    private static string[] split_list (string raw) {
        return split_on (raw, ',');
    }

    private static string[] split_on (string raw, char sep) {
        string[] parts = {};
        var current = new StringBuilder ();
        for (int i = 0; i < raw.length; i++) {
            var c = raw[i];
            if (c == '\\' && i + 1 < raw.length) {
                current.append_c (c);
                current.append_c (raw[i + 1]);
                i++;
            } else if (c == sep) {
                parts += unescape (current.str);
                current.truncate (0);
            } else {
                current.append_c (c);
            }
        }
        parts += unescape (current.str);
        return parts;
    }

    /* ADR: PO box; extended; street; locality; region; postal code; country.
     * Same order the Outlook address uses: street, city, region, code, country. */
    private static string format_address (string[] adr) {
        int[] order = { 2, 1, 0, 3, 4, 5, 6 };
        var parts = new GenericArray<string> ();
        foreach (var index in order) {
            if (index >= adr.length)
                continue;
            var value = adr[index].replace ("\n", ", ").strip ();
            if (value.length > 0)
                parts.add (value);
        }
        var joined = new StringBuilder ();
        for (uint i = 0; i < parts.length; i++) {
            if (i > 0)
                joined.append (", ");
            joined.append (parts[i]);
        }
        return joined.str;
    }

    /* "1980-04-21", "19800421" or "--04-21" (no year) as a local date. */
    private static string format_birthday (string raw) {
        var digits = raw.replace ("-", "");
        if (digits.length >= 8 && digits.length > 0 && digits[0].isdigit ()) {
            int year = 0, month = 0, day = 0;
            if (int.try_parse (digits.substring (0, 4), out year, null, 10)
                && int.try_parse (digits.substring (4, 2), out month, null, 10)
                && int.try_parse (digits.substring (6, 2), out day, null, 10)
                && month >= 1 && month <= 12 && day >= 1 && day <= 31) {
                var date = new DateTime.local (year, month, day, 12, 0, 0);
                if (date != null)
                    return date.format ("%x");
            }
        }
        if (digits.length == 4 && raw.has_prefix ("--")) {
            int month = 0, day = 0;
            if (int.try_parse (digits.substring (0, 2), out month, null, 10)
                && int.try_parse (digits.substring (2, 2), out day, null, 10)
                && month >= 1 && month <= 12 && day >= 1 && day <= 31) {
                var date = new DateTime.local (2000, month, day, 12, 0, 0);
                if (date != null)
                    return date.format ("%e %B").strip ();
            }
        }
        return "";
    }

    /* ---------- WebDAV ---------- */

    internal class Answer {
        public string href = "";
        public string displayname = "";
        public string etag = "";
        public string address_data = "";
        public bool addressbook;
    }

    /* A 207 multistatus as one Answer per <response>. */
    internal static GenericArray<Answer> parse_multistatus (string xml) throws Error {
        return new MultistatusReader ().read (xml);
    }

    /* Prefixes differ between servers: elements are matched on their local
     * name. GMarkup hands this reader back as the callbacks' target. */
    private class MultistatusReader {
        private const MarkupParser PARSER = { on_start, on_end, on_text, null, null };

        private GenericArray<Answer> answers = new GenericArray<Answer> ();
        private Answer? current;
        private GenericArray<string> path = new GenericArray<string> ();
        private StringBuilder text = new StringBuilder ();

        public GenericArray<Answer> read (string xml) throws Error {
            var context = new MarkupParseContext (PARSER, MarkupParseFlags.TREAT_CDATA_AS_TEXT, this, null);
            context.parse (xml, -1);
            context.end_parse ();
            return this.answers;
        }

        private void on_start (MarkupParseContext context, string element, string[] names, string[] values) throws MarkupError {
            var local = local_name (element);
            this.path.add (local);
            this.text.truncate (0);
            if (local == "response")
                this.current = new Answer ();
            else if (local == "addressbook" && this.current != null && in_element (this.path, "resourcetype"))
                this.current.addressbook = true;
        }

        private void on_end (MarkupParseContext context, string element) throws MarkupError {
            var local = local_name (element);
            if (this.current != null) {
                switch (local) {
                case "href":
                    if (this.path.length >= 2 && this.path[this.path.length - 2] == "response")
                        this.current.href = this.text.str.strip ();
                    break;
                case "displayname":
                    this.current.displayname = this.text.str;
                    break;
                case "getetag":
                    this.current.etag = this.text.str.strip ();
                    break;
                case "address-data":
                    this.current.address_data = this.text.str;
                    break;
                case "response":
                    this.answers.add (this.current);
                    this.current = null;
                    break;
                }
            }
            if (this.path.length > 0)
                this.path.remove_index (this.path.length - 1);
            this.text.truncate (0);
        }

        private void on_text (MarkupParseContext context, string chunk, size_t size) throws MarkupError {
            this.text.append_len (chunk, (ssize_t) size);
        }
    }

    private static string local_name (string element) {
        var colon = element.last_index_of_char (':');
        return colon >= 0 ? element.substring (colon + 1) : element;
    }

    private static bool in_element (GenericArray<string> path, string name) {
        for (uint i = 0; i < path.length; i++) {
            if (path[i] == name)
                return true;
        }
        return false;
    }

    private class Reply {
        public uint status;
        public string body = "";
        public string etag = "";
        public string location = "";
    }

    private static Error http_error (string method, Reply answer) {
        var cut = answer.body.length > 300 ? answer.body.substring (0, 300) : answer.body;
        return new ApiError.HTTP ("CardDAV %s HTTP %u: %s".printf (method, answer.status, cut.make_valid ()));
    }

    private Reply http_sync (string method, string href, string? body, string? type,
                             string? if_none_match, string? if_match, Cancellable? cancellable) throws Error {
        var msg = new Soup.Message (method, href.has_prefix ("http") ? href : HOST + href);
        if (msg == null)
            throw new ApiError.HTTP ("Bad CardDAV address");
        msg.request_headers.append ("Authorization", "Bearer " + this.access_token);
        if (if_none_match != null)
            msg.request_headers.append ("If-None-Match", if_none_match);
        if (if_match != null)
            msg.request_headers.append ("If-Match", if_match);
        if (body != null)
            msg.set_request_body_from_bytes (type, new Bytes (body.data));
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
            throw new ApiError.HTTP ("CardDAV %s failed: %s".printf (method, err.message));
        var reply = new Reply () { status = msg.status_code };
        if (bytes != null) {
            unowned uint8[] data = bytes.get_data ();
            var text = new StringBuilder ();
            text.append_len ((string) data, data.length);
            reply.body = text.str.make_valid ();
        }
        reply.etag = msg.response_headers.get_one ("ETag") ?? "";
        reply.location = msg.response_headers.get_one ("Location") ?? "";
        return reply;
    }

    private GenericArray<Answer> dav_sync (
        string method,
        string href,
        string depth,
        string body,
        Cancellable? cancellable
    ) throws Error {
        var msg = new Soup.Message (method, href.has_prefix ("http") ? href : HOST + href);
        if (msg == null)
            throw new ApiError.HTTP ("Bad CardDAV address");
        msg.request_headers.append ("Authorization", "Bearer " + this.access_token);
        msg.request_headers.append ("Depth", depth);
        msg.set_request_body_from_bytes ("application/xml; charset=utf-8", new Bytes (body.data));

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
            throw new ApiError.HTTP ("CardDAV %s failed: %s".printf (method, err.message));
        if (bytes == null)
            throw new ApiError.HTTP ("CardDAV %s returned an empty body".printf (method));
        unowned uint8[] data = bytes.get_data ();
        var cut = new StringBuilder ();
        if (msg.status_code != 207) {
            cut.append_len ((string) data, data.length.clamp (0, 300));
            throw new ApiError.HTTP ("CardDAV HTTP %u: %s".printf (msg.status_code, cut.str.make_valid ()));
        }
        cut.append_len ((string) data, data.length);
        try {
            return parse_multistatus (cut.str.make_valid ());
        } catch (Error e) {
            throw new ApiError.JSON ("CardDAV XML: %s".printf (e.message));
        }
    }
}
