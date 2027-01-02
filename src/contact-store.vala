public class Mail.ContactHit : Object {
    public string name { get; set; default = ""; }
    public string email { get; set; default = ""; }
    public bool from_book { get; set; }
    public int64 last_used { get; set; }
    public int uses { get; set; }
    public string? account_key { get; set; }

    public Recipient to_recipient () {
        return new Recipient () {
            name = this.name,
            email = this.email,
        };
    }
}

/*
 * Addresses for compose, the address picker, search and sender trust, all
 * from Letter's own data: the address books the Contacts view keeps
 * (Google, Microsoft, local) and the addresses the user wrote to. Local
 * and instant; the network is asked only for a Microsoft organisation's
 * directory (search_directory), which is too large to keep.
 *
 * An address keeps how often and how lately it was used whether or not it
 * is in an address book: being in one only adds to its rank.
 */
public class Mail.ContactStore : Object {
    private const uint HARVEST_USES_CAP = 50;
    /* Local books are searched with every account. */
    private const string LOCAL_BOOKS = "local";

    private HashTable<string, Collected> collected;
    private HashTable<string, uint8> harvested_sent;
    private uint save_source;
    private Settings settings;

    /* Lowercase email → the address-book entry; reread when a book file
     * changes on disk. */
    private HashTable<string, BookEntry> book = new HashTable<string, BookEntry> (str_hash, str_equal);
    private int64 books_stamp = -1;

    private class Collected {
        public string email = "";
        public string name = "";
        public int64 last_used;
        public int uses;
        public string? account_key;
    }

    private class BookEntry {
        public string name = "";
        /* Account ids whose books hold it, or LOCAL_BOOKS. */
        public GenericArray<string> accounts = new GenericArray<string> ();
    }

    private class Candidate {
        public string email = "";
        public string name = "";
        public bool in_book;
        public bool name_trusted;
        public int uses;
        public int64 last_used;
        public string? account_key;
        public int score;
    }

    public ContactStore () {
        this.settings = new Settings (Config.APP_ID);
        this.collected = new HashTable<string, Collected> (str_hash, str_equal);
        this.harvested_sent = new HashTable<string, uint8> (str_hash, str_equal);
        load_collected ();
    }

    /** Preferences → Contacts and compose (default true). */
    public bool search_all_accounts () {
        return this.settings.get_boolean ("compose-contacts-all-accounts");
    }

    /* ---------- address books (Letter's copies on disk) ---------- */

    private static string data_file (string name) {
        return Path.build_filename (Environment.get_user_data_dir (), "letter", name);
    }

    private static int64 file_stamp (string path) {
        try {
            var info = File.new_for_path (path).query_info (
                FileAttribute.TIME_MODIFIED + "," + FileAttribute.STANDARD_SIZE,
                FileQueryInfoFlags.NONE, null);
            return (int64) info.get_attribute_uint64 (FileAttribute.TIME_MODIFIED) * 1000003
                + info.get_size ();
        } catch (Error e) {
            return 0;
        }
    }

    /* Reread the books when the Contacts view saved them since. */
    private void ensure_books () {
        var stamp = file_stamp (data_file ("contacts-cache.json")) * 31
            + file_stamp (data_file ("local-address-book.json"));
        if (stamp == this.books_stamp)
            return;
        this.books_stamp = stamp;
        this.book = new HashTable<string, BookEntry> (str_hash, str_equal);

        /* "google:<account>:<folder>", "graph:<account>:<folder>", "gal:<account>". */
        var cache = read_json_object (data_file ("contacts-cache.json"));
        if (cache != null) {
            foreach (var key in cache.get_members ()) {
                var parts = key.split (":");
                var node = cache.get_member (key);
                if (parts.length < 2 || node.get_node_type () != Json.NodeType.ARRAY)
                    continue;
                foreach (var item in node.get_array ().get_elements ()) {
                    if (item.get_node_type () == Json.NodeType.OBJECT)
                        add_book_person (item.get_object (), parts[1]);
                }
            }
        }
        var local = read_json_object (data_file ("local-address-book.json"));
        if (local != null && local.has_member ("books")
            && local.get_member ("books").get_node_type () == Json.NodeType.ARRAY) {
            foreach (var book_node in local.get_array_member ("books").get_elements ()) {
                if (book_node.get_node_type () != Json.NodeType.OBJECT)
                    continue;
                var b = book_node.get_object ();
                if (!b.has_member ("contacts") || b.get_member ("contacts").get_node_type () != Json.NodeType.ARRAY)
                    continue;
                foreach (var item in b.get_array_member ("contacts").get_elements ()) {
                    if (item.get_node_type () == Json.NodeType.OBJECT)
                        add_book_person (item.get_object (), LOCAL_BOOKS);
                }
            }
        }
    }

    private static Json.Object? read_json_object (string path) {
        if (!FileUtils.test (path, FileTest.IS_REGULAR))
            return null;
        try {
            var parser = new Json.Parser ();
            parser.load_from_file (path);
            var root = parser.get_root ();
            if (root != null && root.get_node_type () == Json.NodeType.OBJECT)
                return root.get_object ();
        } catch (Error e) {
            debug ("Address book file %s: %s", path, e.message);
        }
        return null;
    }

    private static string json_text (Json.Object o, string member) {
        if (!o.has_member (member))
            return "";
        var node = o.get_member (member);
        if (node == null || node.get_node_type () != Json.NodeType.VALUE || node.get_value_type () != typeof (string))
            return "";
        return node.get_string ();
    }

    /* A contact as the Contacts view stores it: "email" plus more in
     * "details" labelled "email". */
    private void add_book_person (Json.Object o, string account_id) {
        var name = Utils.sanitize_recipient_text (json_text (o, "name"));
        if (name.length == 0) {
            var given = Utils.sanitize_recipient_text (json_text (o, "given_name"));
            var surname = Utils.sanitize_recipient_text (json_text (o, "surname"));
            name = "%s %s".printf (given, surname).strip ();
        }
        add_book_email (json_text (o, "email"), name, account_id);
        if (o.has_member ("details") && o.get_member ("details").get_node_type () == Json.NodeType.ARRAY) {
            foreach (var node in o.get_array_member ("details").get_elements ()) {
                if (node.get_node_type () != Json.NodeType.OBJECT)
                    continue;
                var detail = node.get_object ();
                if (json_text (detail, "label") == "email")
                    add_book_email (json_text (detail, "value"), name, account_id);
            }
        }
    }

    private void add_book_email (string raw, string name, string account_id) {
        var email = Utils.sanitize_recipient_text (raw).down ();
        if (!usable_collected_email (email))
            return;
        var entry = this.book.get (email);
        if (entry == null) {
            entry = new BookEntry ();
            this.book.set (email, entry);
        }
        if (entry.name.length == 0 && name.down () != email)
            entry.name = name;
        for (uint i = 0; i < entry.accounts.length; i++) {
            if (entry.accounts[i] == account_id)
                return;
        }
        entry.accounts.add (account_id);
    }

    /** The address is in one of the user's address books. */
    public bool in_address_book (string? email) {
        var needle = Utils.normalize_email (email ?? "");
        if (needle == null)
            return false;
        ensure_books ();
        return this.book.contains (needle.down ());
    }

    /**
     * Addresses the user wrote to that are in no address book, most
     * recent first (Preferences → Collected addresses).
     */
    public GenericArray<ContactHit> list_collected () {
        ensure_books ();
        var hits = new GenericArray<ContactHit> ();
        this.collected.foreach ((key, entry) => {
            if (this.book.contains (key))
                return;
            hits.add (new ContactHit () {
                name = entry.name ?? "",
                email = entry.email ?? "",
                from_book = false,
                last_used = entry.last_used,
                uses = entry.uses,
                account_key = entry.account_key,
            });
        });
        hits.sort_with_data ((a, b) => {
            if (a.last_used != b.last_used)
                return a.last_used > b.last_used ? -1 : 1;
            return a.email.collate (b.email);
        });
        return hits;
    }

    /* ---------- search ---------- */

    /**
     * Address books and written-to addresses matching the text, best
     * first. Empty text lists everything by name (the address picker).
     * Prefer: the From account; with "all accounts" off, only its books
     * and history (and the local books) are searched.
     */
    public GenericArray<ContactHit> search_local (string raw, uint limit, Account? prefer = null) {
        ensure_books ();
        var needle = sanitize_query (raw);
        var prefer_key = account_key (prefer);
        var all = search_all_accounts () || prefer_key == null;
        var found = new GenericArray<Candidate> ();

        this.book.foreach ((email, entry) => {
            var in_prefer = prefer_key != null && book_has_account (entry, prefer_key);
            if (!all && !in_prefer && !book_has_account (entry, LOCAL_BOOKS))
                return;
            var c = new Candidate () {
                email = email,
                name = entry.name,
                in_book = true,
                name_trusted = true,
            };
            var used = this.collected.get (email);
            if (used != null) {
                c.uses = used.uses;
                c.last_used = used.last_used;
                c.account_key = used.account_key;
                if (c.name.length == 0)
                    c.name = used.name;
            }
            if (in_prefer)
                c.account_key = prefer_key;
            consider (found, c, needle, prefer_key);
        });
        this.collected.foreach ((email, entry) => {
            if (this.book.contains (email))
                return;
            if (!all && (entry.account_key ?? "") != prefer_key)
                return;
            consider (found, new Candidate () {
                email = email,
                name = entry.name ?? "",
                name_trusted = name_fits_email (entry.name ?? "", email),
                uses = entry.uses,
                last_used = entry.last_used,
                account_key = entry.account_key,
            }, needle, prefer_key);
        });

        if (needle.length == 0) {
            found.sort_with_data ((a, b) => {
                if (a.in_book != b.in_book)
                    return a.in_book ? -1 : 1;
                return (a.name.length > 0 ? a.name : a.email).collate (b.name.length > 0 ? b.name : b.email);
            });
        } else {
            found.sort_with_data ((a, b) => {
                if (a.score != b.score)
                    return b.score - a.score;
                if (a.last_used != b.last_used)
                    return a.last_used > b.last_used ? -1 : 1;
                return a.email.collate (b.email);
            });
        }

        var hits = new GenericArray<ContactHit> ();
        for (uint i = 0; i < found.length && i < limit; i++) {
            var c = found[i];
            hits.add (new ContactHit () {
                name = c.name_trusted ? c.name : "",
                email = c.email,
                from_book = c.in_book,
                last_used = c.last_used,
                uses = c.uses,
                account_key = c.account_key,
            });
        }
        return hits;
    }

    private static bool book_has_account (BookEntry entry, string key) {
        for (uint i = 0; i < entry.accounts.length; i++) {
            if (entry.accounts[i] == key)
                return true;
        }
        return false;
    }

    private static void consider (GenericArray<Candidate> found, Candidate c, string needle, string? prefer_key) {
        c.score = score (c, needle, prefer_key);
        if (c.score >= 0)
            found.add (c);
    }

    /* -1 when the text does not match. The address always counts; a name
     * only when it belongs to the address (a harvested display name may
     * be someone else's). Use and recency then decide among equals, and
     * can lift a much-used contact over a cold better match. */
    private static int score (Candidate c, string needle, string? prefer_key) {
        var points = int.min (c.uses * 12, 180) + recency_points (c.last_used);
        if (c.in_book)
            points += 30;
        if (prefer_key != null && c.account_key == prefer_key)
            points += 60;
        if (needle.length == 0)
            return points;

        var email = c.email;
        var at = email.index_of_char ('@');
        var local = at > 0 ? email.substring (0, at) : email;
        if (local.has_prefix (needle) || email.has_prefix (needle))
            return 500 + points;
        var name = c.name_trusted ? c.name.down () : "";
        if (name.length > 0 && word_prefix (name, needle))
            return 450 + points;
        if (email.contains (needle))
            return 300 + points;
        if (name.length > 0 && name.contains (needle))
            return 150 + points;
        return -1;
    }

    /* "ros" matches "Mario Rossi"; "mario ro" matches it too. */
    private static bool word_prefix (string name, string needle) {
        if (name.has_prefix (needle))
            return true;
        int index = 0;
        unichar c;
        while (name.get_next_char (ref index, out c)) {
            if ((c == ' ' || c == '-' || c == '.' || c == '\'' || c == ',')
                && name.substring (index).has_prefix (needle))
                return true;
        }
        return false;
    }

    /* ---------- organisation directory (network) ---------- */

    /* Microsoft work accounts whose organisation directory compose may
     * search, From account first. */
    private GenericArray<IdentityAccount> directory_accounts (Account? prefer) {
        var list = new GenericArray<IdentityAccount> ();
        if (!IdentityOAuth.microsoft_mail_uses_graph ())
            return list;
        IdentityCatalog catalog;
        try {
            catalog = IdentityCatalog.load ();
        } catch (Error e) {
            return list;
        }
        var prefer_uid = prefer != null ? (prefer.source_uid ?? prefer.uid) : null;
        var all = search_all_accounts () || prefer_uid == null;
        for (uint i = 0; i < catalog.accounts.length; i++) {
            var acc = catalog.accounts[i];
            if (!acc.enabled || !acc.use_contacts)
                continue;
            var kind = (acc.kind ?? "").down ();
            if ((kind != "microsoft" && kind != "ms365") || IdentityOAuth.microsoft_personal (acc))
                continue;
            if (prefer_uid != null && acc.id == prefer_uid)
                list.insert (0, acc);
            else if (all)
                list.add (acc);
        }
        return list;
    }

    /** There is an organisation directory to search for this From. */
    public bool has_directory (Account? prefer) {
        return directory_accounts (prefer).length > 0;
    }

    /**
     * People in the organisation directory of the Microsoft work accounts
     * (one request each) that search_local does not already know. Cancel
     * the previous search when the text changes.
     */
    public async GenericArray<ContactHit> search_directory (string raw, uint limit, Account? prefer,
                                                            Cancellable? cancellable) {
        var hits = new GenericArray<ContactHit> ();
        var needle = sanitize_query (raw);
        var accounts = directory_accounts (prefer);
        if (needle.length < 3 || accounts.length == 0)
            return hits;
        ensure_books ();
        var people = new GenericArray<LetterGraph.PersonHit> ();
        SourceFunc callback = search_directory.callback;
        new Thread<void*> ("letter-directory", () => {
            for (uint i = 0; i < accounts.length; i++) {
                if (cancellable != null && cancellable.is_cancelled ())
                    break;
                try {
                    var token = IdentityOAuth.ensure_microsoft_graph_access_sync (accounts[i]);
                    var batch = new LetterGraph.Client (token).search_users_sync (needle, limit, cancellable);
                    for (uint j = 0; j < batch.length; j++)
                        people.add (batch[j]);
                } catch (Error e) {
                    if (!(e is IOError.CANCELLED))
                        debug ("Directory search “%s”: %s", accounts[i].email, e.message);
                }
            }
            Idle.add ((owned) callback);
            return null;
        });
        yield;
        if (cancellable != null && cancellable.is_cancelled ())
            return hits;
        var seen = new HashTable<string, uint8> (str_hash, str_equal);
        for (uint i = 0; i < people.length && hits.length < limit; i++) {
            var email = Utils.sanitize_recipient_text (people[i].email).down ();
            if (!usable_collected_email (email) || seen.contains (email)
                || this.book.contains (email) || this.collected.contains (email))
                continue;
            seen.set (email, 1);
            hits.add (new ContactHit () {
                name = Utils.sanitize_recipient_text (people[i].name),
                email = email,
                from_book = true,
            });
        }
        return hits;
    }

    public static string? account_key (Account? account) {
        if (account == null)
            return null;
        if (account.source_uid != null && account.source_uid.length > 0)
            return account.source_uid;
        if (account.goa_id != null && account.goa_id.length > 0)
            return account.goa_id;
        return account.uid;
    }

    public void remember_recipients (
        GenericArray<Recipient> recipients,
        Account? account = null
    ) {
        remember_recipient_list (recipients, account, new DateTime.now_utc ().to_unix (), false);
    }

    /** Drop a recent/harvested address from compose suggestions (not address books). */
    public bool forget_collected (string? email) {
        var key = Utils.sanitize_recipient_text (email).down ();
        if (key.length == 0 || !this.collected.contains (key))
            return false;
        this.collected.remove (key);
        queue_save ();
        return true;
    }

    /* Seed from Sent header rows already in RAM/disk — no MIME / Graph. */
    public void harvest_sent_messages (Account account, GenericArray<Message> messages) {
        var key = account_key (account);
        if (key == null || key.length == 0)
            return;
        if (this.harvested_sent.contains (key))
            return;

        var changed = false;
        var pending_address = false;
        for (uint i = 0; i < messages.length; i++) {
            var message = messages[i];
            if (!message.outgoing)
                continue;
            /* Prefer raw To/Cc (with addresses). Fall back to to/cc when they
             * already carry mailboxes. A display name with no mailbox is not
             * collected yet — keep the scan open until to_header is stored. */
            var to_raw = harvest_address_field (message.to_header, message.to);
            var cc_raw = harvest_address_field (message.cc_header, message.cc);
            if (to_raw.length == 0 && cc_raw.length == 0
                && ((message.to != null && message.to.strip ().length > 0)
                    || (message.cc != null && message.cc.strip ().length > 0)))
                pending_address = true;
            if (remember_header_field (to_raw, account, message.date, true))
                changed = true;
            if (remember_header_field (cc_raw, account, message.date, true))
                changed = true;
        }
        if (changed)
            queue_save ();
        if (!pending_address)
            this.harvested_sent.set (key, 1);
    }

    private static string harvest_address_field (string? preferred, string? fallback) {
        if (preferred != null && preferred.contains ("@"))
            return preferred;
        if (fallback != null && fallback.contains ("@"))
            return fallback;
        return "";
    }

    public void remember_outgoing_headers (
        Account? account,
        string? to_raw,
        string? cc_raw,
        int64 date
    ) {
        var when = date > 0 ? date : new DateTime.now_utc ().to_unix ();
        var changed = false;
        if (remember_header_field (to_raw, account, when, true))
            changed = true;
        if (remember_header_field (cc_raw, account, when, true))
            changed = true;
        if (changed)
            queue_save ();
    }

    private bool remember_header_field (
        string? raw,
        Account? account,
        int64 date,
        bool harvest
    ) {
        if (raw == null || raw.strip ().length == 0)
            return false;
        /* Display-only lists (no mailbox) must never be harvested. */
        if (!raw.contains ("@"))
            return false;
        var recipients = Utils.parse_recipient_list (raw);
        return remember_recipient_list (recipients, account, date, harvest);
    }

    private bool remember_recipient_list (
        GenericArray<Recipient> recipients,
        Account? account,
        int64 date,
        bool harvest
    ) {
        var key = account_key (account);
        var changed = false;
        for (uint i = 0; i < recipients.length; i++) {
            var email = Utils.sanitize_recipient_text (recipients[i].email).down ();
            if (!usable_collected_email (email))
                continue;
            var name = sanitize_collected_name (
                Utils.sanitize_recipient_text (recipients[i].name),
                email
            );
            var entry = this.collected.get (email);
            if (entry == null) {
                entry = new Collected ();
                entry.email = email;
                entry.uses = 0;
                this.collected.set (email, entry);
            }
            if (name.length > 0 && name_fits_email (name, email)) {
                if (entry.name.length == 0 || !name_fits_email (entry.name, email))
                    entry.name = name;
                else if (entry.name != name && name_fits_email (name, email))
                    entry.name = name;
            }
            if (date > entry.last_used)
                entry.last_used = date;
            if (harvest) {
                if (entry.uses < (int) HARVEST_USES_CAP)
                    entry.uses++;
            } else {
                entry.uses++;
                entry.last_used = date;
            }
            if (key != null && key.length > 0)
                entry.account_key = key;
            changed = true;
        }
        if (changed && !harvest)
            queue_save ();
        return changed;
    }

    private static bool usable_collected_email (string email) {
        if (email.length == 0 || !email.contains ("@"))
            return false;
        if (email.contains (" ") || email.contains (",") || email.contains (";"))
            return false;
        var at = email.index_of_char ('@');
        if (at <= 0 || at >= email.length - 1)
            return false;
        if (email.index_of_char ('@', at + 1) >= 0)
            return false;
        return email.substring (at + 1).contains (".");
    }

    /* "Last, First" is fine; "Ada Ada, Bob Bob, …" is a glued To: display list. */
    private static bool looks_like_merged_people_name (string name) {
        if (name.contains ("@"))
            return true;
        var parts = name.split (",");
        if (parts.length < 2)
            return false;
        int person_like = 0;
        foreach (var part in parts) {
            var token = part.strip ();
            if (token.length == 0)
                continue;
            if (token.contains (" "))
                person_like++;
        }
        return person_like >= 2;
    }

    /* Drop names that clearly do not belong to this mailbox (harvest glued
     * the wrong display name onto someone else's address). */
    private static bool name_fits_email (string name, string email) {
        if (name.length == 0)
            return true;
        if (looks_like_merged_people_name (name))
            return false;
        var at = email.index_of_char ('@');
        if (at <= 0)
            return false;
        var local = email.substring (0, at).down ();
        var local_spaced = local
            .replace (".", " ")
            .replace ("_", " ")
            .replace ("-", " ");
        var local_compact = local
            .replace (".", "")
            .replace ("_", "")
            .replace ("-", "");
        var name_d = name.down ();
        foreach (var raw_token in name_d.split (" ")) {
            var token = raw_token.strip ();
            if (token.length < 3)
                continue;
            if (local_spaced.contains (token) || local_compact.contains (token))
                return true;
        }
        foreach (var raw_token in local_spaced.split (" ")) {
            var token = raw_token.strip ();
            if (token.length < 3)
                continue;
            if (name_d.contains (token))
                return true;
        }
        return false;
    }

    private static string sanitize_collected_name (string name, string email = "") {
        if (name.length == 0 || looks_like_merged_people_name (name))
            return "";
        if (email.length > 0 && !name_fits_email (name, email))
            return "";
        return name;
    }


    private static int recency_points (int64 last_used) {
        if (last_used <= 0)
            return 0;
        var now = new DateTime.now_utc ().to_unix ();
        var age = now - last_used;
        if (age < 0)
            age = 0;
        if (age < 7 * 24 * 3600)
            return 100;
        if (age < 30 * 24 * 3600)
            return 70;
        if (age < 180 * 24 * 3600)
            return 40;
        if (age < 365 * 24 * 3600)
            return 20;
        return 5;
    }

    private static string sanitize_query (string raw) {
        var builder = new StringBuilder ();
        unichar c;
        int index = 0;
        while (raw.get_next_char (ref index, out c)) {
            if (c == '"' || c == '\\' || c == '(' || c == ')')
                continue;
            builder.append_unichar (c);
        }
        return builder.str.strip ().down ();
    }

    private static string collected_path () {
        return Path.build_filename (Environment.get_user_data_dir (), "letter", "collected-addresses.tsv");
    }

    private void load_collected () {
        var path = collected_path ();
        string contents;
        try {
            FileUtils.get_contents (path, out contents);
        } catch (Error e) {
            return;
        }

        var cleaned = false;
        foreach (var line in contents.split ("\n")) {
            if (line.length == 0 || line.has_prefix ("#"))
                continue;
            var parts = line.split ("\t", 5);
            if (parts.length < 1 || parts[0].length == 0)
                continue;
            var email = parts[0].down ();
            if (!usable_collected_email (email)) {
                cleaned = true;
                continue;
            }
            var entry = new Collected ();
            entry.email = email;
            var name = parts.length > 1 ? unescape_field (parts[1]) : "";
            entry.name = sanitize_collected_name (name, email);
            if (name.length > 0 && entry.name.length == 0)
                cleaned = true;
            entry.last_used = parts.length > 2 ? int64.parse (parts[2]) : 0;
            entry.uses = parts.length > 3 ? int.parse (parts[3]) : 1;
            if (parts.length > 4 && parts[4].length > 0)
                entry.account_key = parts[4];
            this.collected.set (entry.email, entry);
        }
        if (cleaned)
            queue_save ();
    }

    private void queue_save () {
        if (this.save_source != 0)
            return;
        this.save_source = Timeout.add (400, () => {
            this.save_source = 0;
            save_collected ();
            return Source.REMOVE;
        });
    }

    private void save_collected () {
        var dir = Path.get_dirname (collected_path ());
        try {
            File.new_for_path (dir).make_directory_with_parents ();
        } catch (Error e) {
            if (!(e is IOError.EXISTS))
                warning ("Could not create address cache: %s", e.message);
        }

        var builder = new StringBuilder ("# letter collected addresses\n");
        this.collected.foreach ((key, entry) => {
            builder.append (entry.email);
            builder.append_c ('\t');
            builder.append (escape_field (entry.name));
            builder.append_c ('\t');
            builder.append (entry.last_used.to_string ());
            builder.append_c ('\t');
            builder.append (entry.uses.to_string ());
            builder.append_c ('\t');
            builder.append (entry.account_key ?? "");
            builder.append_c ('\n');
        });
        try {
            FileUtils.set_contents (collected_path (), builder.str);
        } catch (Error e) {
            warning ("Could not save collected addresses: %s", e.message);
        }
    }

    private static string escape_field (string? raw) {
        if (raw == null || raw.length == 0)
            return "";
        return raw.replace ("\\", "\\\\").replace ("\t", "\\t").replace ("\n", "\\n");
    }

    private static string unescape_field (string raw) {
        var builder = new StringBuilder ();
        var escaped = false;
        unichar c;
        int index = 0;
        while (raw.get_next_char (ref index, out c)) {
            if (!escaped && c == '\\') {
                escaped = true;
                continue;
            }
            if (escaped) {
                if (c == 't')
                    builder.append_c ('\t');
                else if (c == 'n')
                    builder.append_c ('\n');
                else
                    builder.append_unichar (c);
                escaped = false;
                continue;
            }
            builder.append_unichar (c);
        }
        return builder.str;
    }
}
