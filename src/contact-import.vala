/**
 * Contacts from a file: vCard (one or many cards) or CSV.
 *
 * CSV has no standard columns: each column is given a Letter field, first
 * guessed from its header (Outlook, Google, Thunderbird and Letter's own
 * export, in English and Italian), then changed by the user in the import
 * dialog while a preview shows the contacts as they will be saved.
 */
public enum Mail.ImportField {
    IGNORE,
    FULL_NAME,
    GIVEN_NAME,
    SURNAME,
    EMAIL,
    PHONE,
    COMPANY,
    DEPARTMENT,
    JOB_TITLE,
    ADDRESS,
    STREET,
    CITY,
    REGION,
    POSTAL_CODE,
    COUNTRY,
    NOTES,
    CATEGORIES,
    BIRTHDAY,
    WEBSITE;

    public const int COUNT = 19;

    public string label () {
        switch (this) {
        case FULL_NAME: return _("Full name");
        case GIVEN_NAME: return _("Name");
        case SURNAME: return _("Surname");
        case EMAIL: return _("Email");
        case PHONE: return _("Phone");
        case COMPANY: return _("Company");
        case DEPARTMENT: return _("Department");
        case JOB_TITLE: return _("Job title");
        case ADDRESS: return _("Address (whole)");
        case STREET: return _("Street");
        case CITY: return _("City");
        case REGION: return _("Province or state");
        case POSTAL_CODE: return _("Postal code");
        case COUNTRY: return _("Country");
        case NOTES: return _("Notes");
        case CATEGORIES: return _("Categories");
        case BIRTHDAY: return _("Birthday");
        case WEBSITE: return _("Website");
        default: return _("Do not import");
        }
    }
}

/* One contact read from a file, with the picture a vCard carried. */
public class Mail.ImportedContact : Object {
    public LetterGraph.BookContact person;
    public Bytes? photo;
}

public class Mail.ContactImport : Object {
    /* ---------- reading the file ---------- */

    /* Text of the file: UTF-8 (a BOM dropped), else Windows-1252, which
     * Excel and Outlook still write. */
    public static string decode (uint8[] data) {
        unowned uint8[] bytes = data;
        var start = 0;
        if (bytes.length >= 3 && bytes[0] == 0xEF && bytes[1] == 0xBB && bytes[2] == 0xBF)
            start = 3;
        var text = new StringBuilder ();
        text.append_len ((string) ((uint8*) bytes + start), bytes.length - start);
        if (text.str.validate ())
            return text.str;
        try {
            return convert (text.str, text.len, "UTF-8", "WINDOWS-1252");
        } catch (ConvertError e) {
            return text.str.make_valid ();
        }
    }

    public static bool looks_like_vcard (string text) {
        return text.strip ().up ().has_prefix ("BEGIN:VCARD");
    }

    /* Every card of a .vcf file. */
    public static GenericArray<ImportedContact> from_vcards (string text) {
        var found = new GenericArray<ImportedContact> ();
        var card = new StringBuilder ();
        var inside = false;
        foreach (var raw in text.replace ("\r\n", "\n").split ("\n")) {
            var line = raw.strip ().up ();
            if (line == "BEGIN:VCARD") {
                inside = true;
                card.truncate (0);
            }
            if (inside)
                card.append (raw).append ("\n");
            if (line == "END:VCARD" && inside) {
                inside = false;
                Bytes? photo;
                var person = LetterGoogle.Contacts.contact_from_vcard (card.str, out photo);
                if (person != null)
                    found.add (new ImportedContact () { person = person, photo = photo });
            }
        }
        return found;
    }

    /* RFC 4180 rows. The separator is the one of , ; and tab that the
     * first line uses most (outside quotes). Empty rows are dropped. */
    public static GenericArray<GenericArray<string>> parse_csv (string text) {
        var sep = guess_separator (text);
        var rows = new GenericArray<GenericArray<string>> ();
        var row = new GenericArray<string> ();
        var cell = new StringBuilder ();
        var quoted = false;
        var i = 0;
        while (i < text.length) {
            var c = text[i];
            if (quoted) {
                if (c == '"') {
                    if (i + 1 < text.length && text[i + 1] == '"') {
                        cell.append_c ('"');
                        i += 2;
                        continue;
                    }
                    quoted = false;
                } else {
                    cell.append_c (c);
                }
                i++;
                continue;
            }
            if (c == '"') {
                quoted = true;
            } else if (c == sep) {
                row.add (cell.str);
                cell.truncate (0);
            } else if (c == '\n' || c == '\r') {
                if (c == '\r' && i + 1 < text.length && text[i + 1] == '\n')
                    i++;
                row.add (cell.str);
                cell.truncate (0);
                add_row (rows, row);
                row = new GenericArray<string> ();
            } else {
                cell.append_c (c);
            }
            i++;
        }
        if (cell.len > 0 || row.length > 0) {
            row.add (cell.str);
            add_row (rows, row);
        }
        return rows;
    }

    private static void add_row (GenericArray<GenericArray<string>> rows, GenericArray<string> row) {
        for (uint i = 0; i < row.length; i++) {
            if (row[i].strip ().length > 0) {
                rows.add (row);
                return;
            }
        }
    }

    private static char guess_separator (string text) {
        int comma = 0, semicolon = 0, tab = 0;
        var quoted = false;
        for (int i = 0; i < text.length; i++) {
            var c = text[i];
            if (c == '"')
                quoted = !quoted;
            else if (!quoted && (c == '\n' || c == '\r'))
                break;
            else if (!quoted && c == ',')
                comma++;
            else if (!quoted && c == ';')
                semicolon++;
            else if (!quoted && c == '\t')
                tab++;
        }
        if (tab > comma && tab > semicolon)
            return '\t';
        return semicolon > comma ? ';' : ',';
    }

    /* ---------- columns ---------- */

    /* The field a column header names, IGNORE when it is not known. */
    public static ImportField guess (string header) {
        var h = header.strip ().down ().replace ("_", " ").replace ("-", " ");
        while (h.contains ("  "))
            h = h.replace ("  ", " ");
        /* Google: "E-mail 1 - Value", "Phone 2 - Value"; labels and types
         * of those columns are not data. */
        if (h.has_suffix (" type") || h.has_suffix (" label") || h.has_suffix (" tipo"))
            return ImportField.IGNORE;
        if (h.has_suffix (" value"))
            h = h.substring (0, h.length - 6).strip ();
        if (h.has_suffix (" valore"))
            h = h.substring (0, h.length - 7).strip ();

        string[] full = { "name", "full name", "display name", "nome completo", "nome visualizzato", "file as" };
        string[] given = { "first name", "given name", "nome", "first", "firstname", "givenname" };
        string[] surname = { "last name", "family name", "surname", "cognome", "last", "lastname", "familyname" };
        string[] company = { "company", "organization", "organisation", "organization name", "organization 1 name",
                             "azienda", "società", "ditta", "organizzazione" };
        string[] department = { "department", "organization department", "organization 1 department", "reparto" };
        string[] title = { "job title", "title", "organization title", "organization 1 title", "ruolo",
                           "posizione", "qualifica" };
        string[] notes = { "notes", "note", "nota" };
        string[] categories = { "categories", "category", "labels", "group membership", "groups", "categorie",
                                "categoria", "etichette", "gruppi" };
        string[] birthday = { "birthday", "birth date", "date of birth", "compleanno", "data di nascita" };
        string[] website = { "web page", "website", "web site", "web address", "sito web", "pagina web", "url",
                             "website 1", "personal web page", "business web page" };
        string[] street = { "street", "home street", "business street", "address 1 street", "via", "indirizzo via",
                            "home address", "work address", "via (ufficio)", "via (abitazione)" };
        string[] city = { "city", "home city", "business city", "address 1 city", "città", "comune", "località" };
        string[] region = { "state", "region", "province", "home state", "business state", "address 1 region",
                            "provincia", "regione" };
        string[] postal = { "postal code", "zip", "zip code", "home postal code", "business postal code",
                            "address 1 postal code", "cap", "codice postale" };
        string[] country = { "country", "country/region", "home country/region", "business country/region",
                             "address 1 country", "paese", "nazione", "stato" };
        string[] address = { "address", "indirizzo", "address 1 formatted", "formatted address" };

        if (h in full) return ImportField.FULL_NAME;
        if (h in given) return ImportField.GIVEN_NAME;
        if (h in surname) return ImportField.SURNAME;
        if (h in company) return ImportField.COMPANY;
        if (h in department) return ImportField.DEPARTMENT;
        if (h in title) return ImportField.JOB_TITLE;
        if (h in notes) return ImportField.NOTES;
        if (h in categories) return ImportField.CATEGORIES;
        if (h in birthday) return ImportField.BIRTHDAY;
        if (h in website) return ImportField.WEBSITE;
        if (h in street) return ImportField.STREET;
        if (h in city) return ImportField.CITY;
        if (h in region) return ImportField.REGION;
        if (h in postal) return ImportField.POSTAL_CODE;
        if (h in country) return ImportField.COUNTRY;
        if (h in address) return ImportField.ADDRESS;
        if (h.contains ("mail") && !h.contains ("display") && !h.contains ("visualizzato"))
            return ImportField.EMAIL;
        if (h.contains ("phone") || h.contains ("telefono") || h.contains ("mobile") || h.contains ("cellulare")
            || h.contains ("fax") || h == "tel" || h == "tel." || h.has_prefix ("tel "))
            return ImportField.PHONE;
        return ImportField.IGNORE;
    }

    /* ---------- rows to contacts ---------- */

    public static GenericArray<ImportedContact> from_rows (
        GenericArray<GenericArray<string>> rows,
        uint first,
        ImportField[] map
    ) {
        var found = new GenericArray<ImportedContact> ();
        for (uint r = first; r < rows.length; r++) {
            var person = from_row (rows[r], map);
            if (person != null)
                found.add (new ImportedContact () { person = person });
        }
        return found;
    }

    public static LetterGraph.BookContact? from_row (GenericArray<string> row, ImportField[] map) {
        var p = new LetterGraph.BookContact ();
        var emails = new GenericArray<string> ();
        var phones = new GenericArray<string> ();
        string street = "", city = "", region = "", postal = "", country = "", whole = "";
        for (int i = 0; i < map.length && i < row.length; i++) {
            var value = row[i].strip ();
            if (value.length == 0)
                continue;
            switch (map[i]) {
            case ImportField.FULL_NAME:
                p.name = value;
                break;
            case ImportField.GIVEN_NAME:
                p.given_name = join (p.given_name, value, " ");
                break;
            case ImportField.SURNAME:
                p.surname = join (p.surname, value, " ");
                break;
            case ImportField.EMAIL:
                foreach (var part in value.split_set (";, "))
                    if (part.contains ("@"))
                        add_unique (emails, part.strip ().strip ().replace ("<", "").replace (">", "")
                            .replace ("(", "").replace (")", "").replace ("mailto:", ""));
                break;
            case ImportField.PHONE:
                foreach (var part in value.split (":::"))
                    add_unique (phones, part.strip ());
                break;
            case ImportField.COMPANY:
                p.company = value;
                break;
            case ImportField.DEPARTMENT:
                p.department = value;
                break;
            case ImportField.JOB_TITLE:
                p.job_title = value;
                break;
            case ImportField.ADDRESS:
                whole = join (whole, value.replace ("\r", "").replace ("\n", ", "), ", ");
                break;
            case ImportField.STREET:
                street = join (street, value.replace ("\n", ", "), ", ");
                break;
            case ImportField.CITY:
                city = value;
                break;
            case ImportField.REGION:
                region = value;
                break;
            case ImportField.POSTAL_CODE:
                postal = value;
                break;
            case ImportField.COUNTRY:
                country = value;
                break;
            case ImportField.NOTES:
                p.notes = join (p.notes, value, "\n");
                break;
            case ImportField.CATEGORIES:
                /* Google: "* myContacts ::: Amici"; Outlook: "Amici;Lavoro". */
                foreach (var part in value.replace (":::", ";").split_set (";,")) {
                    var tag = part.strip ();
                    if (tag.length > 0 && !tag.has_prefix ("*"))
                        p.add_category (tag);
                }
                break;
            case ImportField.BIRTHDAY:
                p.add_detail (_("Birthday"), value, "other");
                break;
            case ImportField.WEBSITE:
                p.add_detail (_("Website"), value, "other");
                break;
            default:
                break;
            }
        }
        if (emails.length > 0)
            p.email = emails[0];
        for (uint i = 1; i < emails.length; i++)
            p.add_detail ("email", emails[i]);
        if (phones.length > 0)
            p.phone = phones[0];
        for (uint i = 1; i < phones.length; i++)
            p.add_detail ("phone", phones[i]);
        var parts = whole.length > 0 ? whole : join_all ({ street, city, region, postal, country });
        p.address = parts;

        if (p.name.length == 0)
            p.join_name ();
        p.split_name_if_needed ();
        if (p.name.length == 0 && p.email.length == 0 && p.phone.length == 0 && p.company.length == 0)
            return null;
        if (p.name.length == 0)
            p.name = p.email.length > 0 ? p.email : (p.company.length > 0 ? p.company : p.phone);
        return p;
    }

    private static string join (string a, string b, string sep) {
        return a.length == 0 ? b : a + sep + b;
    }

    private static string join_all (string[] parts) {
        var out_text = "";
        foreach (var part in parts)
            if (part.length > 0)
                out_text = join (out_text, part, ", ");
        return out_text;
    }

    private static void add_unique (GenericArray<string> list, string value) {
        if (value.length == 0)
            return;
        for (uint i = 0; i < list.length; i++)
            if (list[i].down () == value.down ())
                return;
        list.add (value);
    }

    /* Same person already in the book: an email in common, or the same
     * name and phone. */
    public static bool already_in (LetterGraph.BookContact p, GenericArray<LetterGraph.BookContact> book) {
        var mine = emails_of (p);
        for (uint i = 0; i < book.length; i++) {
            var other = book[i];
            foreach (var e in emails_of (other))
                if (e in mine)
                    return true;
            if (mine.length == 0 && p.name.casefold () == other.name.casefold ()
                && digits (p.phone) == digits (other.phone))
                return true;
        }
        return false;
    }

    private static string[] emails_of (LetterGraph.BookContact p) {
        string[] list = {};
        if (p.email.strip ().length > 0)
            list += p.email.strip ().down ();
        for (uint i = 0; i < p.details.length; i++)
            if (p.details[i].label == "email")
                list += p.details[i].value.strip ().down ();
        return list;
    }

    private static string digits (string phone) {
        var out_text = new StringBuilder ();
        for (int i = 0; i < phone.length; i++)
            if (phone[i].isdigit ())
                out_text.append_c (phone[i]);
        return out_text.str;
    }
}

/**
 * The import sheet: for CSV, a field per column with a sample from the
 * file, and a live preview of the first contacts; for vCard, the preview
 * alone. Import hands the contacts back to the address book.
 */
public class Mail.ContactImportDialog : Adw.Dialog {
    public signal void import_requested (GenericArray<ImportedContact> contacts, bool skip_known);

    private const int PREVIEW = 6;

    private GenericArray<GenericArray<string>>? rows;
    private GenericArray<ImportedContact>? cards;
    private ImportField[] map = {};
    private bool has_header = true;
    private Adw.PreferencesGroup columns_group;
    private Adw.PreferencesGroup preview_group;
    private GenericArray<Gtk.Widget> preview_rows = new GenericArray<Gtk.Widget> ();
    private GenericArray<Adw.ComboRow> combos = new GenericArray<Adw.ComboRow> ();
    private Adw.SwitchRow skip_row;
    private Gtk.Button import_button;

    public ContactImportDialog.for_csv (string file_name, string destination,
                                        GenericArray<GenericArray<string>> rows) {
        this.rows = rows;
        var width = 0;
        for (uint r = 0; r < rows.length; r++)
            width = int.max (width, (int) rows[r].length);
        /* A header row names fields; a data row has an @ or many digits. */
        var guessed = 0;
        this.map = new ImportField[width];
        for (int c = 0; c < width; c++) {
            var head = rows.length > 0 && c < rows[0].length ? rows[0][c] : "";
            this.map[c] = ContactImport.guess (head);
            if (this.map[c] != ImportField.IGNORE)
                guessed++;
        }
        this.has_header = guessed > 0;
        if (!this.has_header) {
            for (int c = 0; c < width; c++)
                this.map[c] = guess_from_values (c);
        }
        build (file_name, destination);
    }

    public ContactImportDialog.for_vcards (string file_name, string destination,
                                           GenericArray<ImportedContact> cards) {
        this.cards = cards;
        build (file_name, destination);
    }

    private void build (string file_name, string destination) {
        title = _("Import contacts");
        content_width = 720;
        content_height = 640;

        var page = new Adw.PreferencesPage ();
        var intro = new Adw.PreferencesGroup () {
            title = file_name,
            description = _("Into %s").printf (destination),
        };
        this.skip_row = new Adw.SwitchRow () {
            title = _("Skip contacts already in the address book"),
            subtitle = _("Same email address, or same name and phone"),
            active = true,
        };
        intro.add (this.skip_row);
        if (this.rows != null) {
            var header_row = new Adw.SwitchRow () {
                title = _("First row holds the column names"),
                active = this.has_header,
            };
            header_row.notify["active"].connect (() => {
                this.has_header = header_row.active;
                rebuild_columns ();
                refresh_preview ();
            });
            intro.add (header_row);
        }
        page.add (intro);

        if (this.rows != null) {
            this.columns_group = new Adw.PreferencesGroup () {
                title = _("Columns"),
                description = _("Choose the Letter field for each column of the file. Columns set to “Do not import” are left out."),
            };
            page.add (this.columns_group);
            rebuild_columns ();
        }

        this.preview_group = new Adw.PreferencesGroup () {
            title = _("Preview"),
        };
        page.add (this.preview_group);

        var cancel = new Gtk.Button.with_label (_("Cancel")) {
            valign = Gtk.Align.CENTER,
        };
        cancel.clicked.connect (() => close ());
        this.import_button = new Gtk.Button.with_label (_("Import")) {
            valign = Gtk.Align.CENTER,
        };
        this.import_button.add_css_class ("suggested-action");
        this.import_button.clicked.connect (() => {
            var all = contacts ();
            if (all.length == 0)
                return;
            import_requested (all, this.skip_row.active);
            close ();
        });
        var header = new Adw.HeaderBar () {
            show_start_title_buttons = false,
            show_end_title_buttons = false,
            title_widget = new Adw.WindowTitle (_("Import contacts"), ""),
        };
        header.pack_start (cancel);
        header.pack_end (this.import_button);
        var toolbar = new Adw.ToolbarView () {
            content = page,
        };
        toolbar.add_top_bar (header);
        child = toolbar;
        refresh_preview ();
    }

    /* Without names in the first row: what the values look like. */
    private ImportField guess_from_values (int column) {
        int mails = 0, phones = 0, filled = 0;
        for (uint r = 0; r < this.rows.length && r < 20; r++) {
            if (column >= this.rows[r].length)
                continue;
            var v = this.rows[r][column].strip ();
            if (v.length == 0)
                continue;
            filled++;
            if (v.contains ("@") && !v.contains (" "))
                mails++;
            var digits = 0;
            for (int i = 0; i < v.length; i++)
                if (v[i].isdigit ())
                    digits++;
            if (digits >= 6 && digits * 2 >= v.length)
                phones++;
        }
        if (filled > 0 && mails * 2 > filled)
            return ImportField.EMAIL;
        if (filled > 0 && phones * 2 > filled)
            return ImportField.PHONE;
        return column == 0 ? ImportField.FULL_NAME : ImportField.IGNORE;
    }

    private void rebuild_columns () {
        foreach (var combo in this.combos)
            this.columns_group.remove (combo);
        this.combos = new GenericArray<Adw.ComboRow> ();
        string[] labels = {};
        for (int f = 0; f < ImportField.COUNT; f++)
            labels += ((ImportField) f).label ();
        for (int c = 0; c < this.map.length; c++) {
            /* Outlook writes ninety columns, most of them empty. */
            if (!column_has_data (c))
                continue;
            var head = this.has_header && this.rows.length > 0 && c < this.rows[0].length
                ? this.rows[0][c].strip () : "";
            var combo = new Adw.ComboRow () {
                title = head.length > 0 ? head : _("Column %d").printf (c + 1),
                subtitle = sample (c),
                model = new Gtk.StringList (labels),
                selected = (uint) this.map[c],
                use_subtitle = false,
            };
            combo.subtitle_lines = 1;
            var column = c;
            combo.notify["selected"].connect (() => {
                this.map[column] = (ImportField) combo.selected;
                refresh_preview ();
            });
            this.combos.add (combo);
            this.columns_group.add (combo);
        }
    }

    private bool column_has_data (int column) {
        for (uint r = this.has_header ? 1 : 0; r < this.rows.length; r++) {
            if (column < this.rows[r].length && this.rows[r][column].strip ().length > 0)
                return true;
        }
        return false;
    }

    /* The first values of a column, for the user to recognise it. */
    private string sample (int column) {
        var values = new GenericArray<string> ();
        for (uint r = this.has_header ? 1 : 0; r < this.rows.length && values.length < 3; r++) {
            if (column < this.rows[r].length && this.rows[r][column].strip ().length > 0)
                values.add (this.rows[r][column].strip ().replace ("\n", " "));
        }
        if (values.length == 0)
            return _("(empty)");
        var text = new StringBuilder ();
        for (uint i = 0; i < values.length; i++)
            text.append ((i > 0 ? " · " : "") + values[i]);
        return text.str;
    }

    private GenericArray<ImportedContact> contacts () {
        if (this.cards != null)
            return this.cards;
        return ContactImport.from_rows (this.rows, this.has_header ? 1 : 0, this.map);
    }

    private void refresh_preview () {
        foreach (var row in this.preview_rows)
            this.preview_group.remove (row);
        this.preview_rows = new GenericArray<Gtk.Widget> ();
        var all = contacts ();
        this.preview_group.description = all.length == 0
            ? _("No contacts to import with these columns.")
            : ngettext ("%u contact will be imported.", "%u contacts will be imported.", all.length).printf (all.length);
        this.import_button.sensitive = all.length > 0;
        for (uint i = 0; i < all.length && i < PREVIEW; i++) {
            var p = all[i].person;
            var details = new StringBuilder ();
            foreach (var part in new string[] { p.email, p.phone, p.company, p.job_title, p.address }) {
                if (part.length > 0)
                    details.append ((details.len > 0 ? " · " : "") + part);
            }
            var extra = (int) p.details.length + (int) p.categories.length;
            if (extra > 0)
                details.append ((details.len > 0 ? " · " : "")
                    + ngettext ("%d more field", "%d more fields", extra).printf (extra));
            var row = new Adw.ActionRow () {
                title = p.name,
                subtitle = details.str,
                use_markup = false,
                subtitle_lines = 2,
            };
            var avatar = new Adw.Avatar (32, p.name, true);
            if (all[i].photo != null) {
                try {
                    avatar.custom_image = Gdk.Texture.from_bytes (all[i].photo);
                } catch (Error e) {
                }
            }
            row.add_prefix (avatar);
            this.preview_rows.add (row);
            this.preview_group.add (row);
        }
        if (all.length > PREVIEW) {
            var more = new Adw.ActionRow () {
                title = ngettext ("… and %u more", "… and %u more", all.length - PREVIEW).printf (all.length - PREVIEW),
            };
            more.add_css_class ("dim-label");
            this.preview_rows.add (more);
            this.preview_group.add (more);
        }
    }
}
