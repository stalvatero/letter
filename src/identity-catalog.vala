/**
 * On-disk Letter Identity account catalog (Phase 1).
 * Passwords live in libsecret — never in this JSON.
 *
 * Path: $XDG_DATA_HOME/letter/identity/accounts.json
 */
public class Mail.IdentityAccount : Object {
    public string id { get; set; }
    public string kind { get; set; default = "imap"; }
    /**
     * "password" (IMAP LOGIN), "oauth2" (XOAUTH2 with Letter's own client)
     * or "goa" (XOAUTH2 with a token from GNOME Online Accounts).
     */
    public string auth_method { get; set; default = "password"; }
    /** GOA account id when auth_method is "goa". */
    public string? goa_id { get; set; }
    /**
     * Local label in the account rail / Preferences — not the From: header.
     * e.g. “Gmail personale”.
     */
    public string display_name { get; set; }
    /**
     * Name recipients see on sent mail (From). Null/empty → use display_name
     * for older catalogs that only stored one field.
     */
    public string? sender_name { get; set; }
    public string email { get; set; }
    public string username { get; set; }
    public string imap_host { get; set; }
    public uint imap_port { get; set; default = 993; }
    public bool imap_tls { get; set; default = true; }
    public string? smtp_host { get; set; }
    public uint smtp_port { get; set; default = 465; }
    public bool smtp_tls { get; set; default = true; }
    public bool enabled { get; set; default = true; }
    /* What the user uses the account for in Letter. Calendars and contacts
     * only count where Letter syncs them (can_calendar, can_contacts). */
    public bool use_mail { get; set; default = true; }
    public bool use_calendar { get; set; default = true; }
    public bool use_contacts { get; set; default = true; }
    /**
     * Last Microsoft Graph scope string successfully consented for this
     * account (IdentityOAuth.MICROSOFT_GRAPH_SCOPE). Null/stale → in-place
     * re-consent; library stays on the same id.
     */
    public string? graph_scope_stamp { get; set; }

    /** Signs in with XOAUTH2 — Letter's own OAuth or a GOA token (an
     * IMAP/SMTP account of GOA signs in with its password instead). */
    public bool uses_oauth2 () {
        var m = (this.auth_method ?? "password").down ();
        return m == "oauth2" || (m == "goa" && !uses_goa_password ());
    }

    /** IMAP/SMTP account of GOA: servers and password come from GOA. */
    public bool uses_goa_password () {
        return uses_goa () && (this.kind ?? "imap").down () == "imap";
    }

    /** Gmail signed in through GOA (calendar and contacts by token). */
    public bool is_goa_google () {
        return uses_goa () && (this.kind ?? "").down () == "google";
    }

    /** The access token comes from GNOME Online Accounts. */
    public bool uses_goa () {
        return (this.auth_method ?? "password").down () == "goa";
    }

    /** Letter's engine syncs this account's calendars: Microsoft (Graph)
     * and Gmail signed in through Online Accounts. */
    public bool can_calendar () {
        return is_goa_google () || to_account_backend () == "letter-graph";
    }

    /** Same providers as calendars. */
    public bool can_contacts () {
        return can_calendar ();
    }

    /** From: display name for outgoing mail. */
    public string effective_sender_name () {
        var s = this.sender_name != null ? this.sender_name.strip () : "";
        if (s.length > 0)
            return s;
        return this.display_name ?? this.email ?? "";
    }

    private string to_account_backend () {
        var k = (this.kind ?? "imap").down ();
        /* A GOA token is a Graph token: GOA Microsoft accounts are Graph. */
        if ((k == "microsoft" || k == "ms365")
            && (IdentityOAuth.microsoft_mail_uses_graph () || uses_goa ()))
            return "letter-graph";
        return "letter-imap";
    }

    public Account to_account () {
        AccountKind ak = AccountKind.IMAP;
        var k = (this.kind ?? "imap").down ();
        var host = (this.imap_host ?? "").down ();
        /* Gmail IMAP must be GOOGLE so UI hides virtual Bookmarks and uses
         * Starred (Speciali) — same as GOA Gmail accounts. */
        if (k == "google"
            || host.contains ("gmail.com")
            || host.contains ("googlemail.com"))
            ak = AccountKind.GOOGLE;
        else if (k == "microsoft" || k == "ms365"
            || host.contains ("outlook.")
            || host.contains ("office365.")
            || host.contains ("hotmail."))
            ak = AccountKind.MICROSOFT;

        /* Omit nullables set to null (Vala `_g_free0 (NULL)`). source_uid must
         * be the Identity id — Utils.is_sendable / outbox keys require it. */
        var backend = to_account_backend ();

        var account = new Account () {
            uid = this.id,
            source_uid = this.id,
            display_name = this.display_name,
            email = this.email,
            kind = ak,
            has_mail = this.enabled && this.use_mail,
            has_calendar = this.enabled && can_calendar () && this.use_calendar,
            has_contacts = this.enabled && can_contacts () && this.use_contacts,
            backend_name = backend,
            enabled = this.enabled,
            use_mail = this.enabled && this.use_mail,
            use_calendar = this.enabled && this.use_calendar,
            use_contacts = this.enabled && this.use_contacts,
            can_calendar = can_calendar (),
            can_contacts = can_contacts (),
        };
        if (uses_goa () && this.goa_id != null && this.goa_id.length > 0)
            account.goa_id = this.goa_id;
        return account;
    }
}

public class Mail.IdentityCatalog : Object {
    public const uint FORMAT_VERSION = 1;

    private GenericArray<IdentityAccount> _accounts;

    public GenericArray<IdentityAccount> accounts {
        get { return this._accounts; }
    }

    public IdentityCatalog () {
        this._accounts = new GenericArray<IdentityAccount> ();
    }

    public static string directory () {
        return Path.build_filename (Environment.get_user_data_dir (), "letter", "identity");
    }

    public static string path () {
        return Path.build_filename (directory (), "accounts.json");
    }

    public static IdentityCatalog load () throws Error {
        var catalog = new IdentityCatalog ();
        var file = File.new_for_path (path ());
        if (!file.query_exists ())
            return catalog;

        uint8[] data;
        file.load_contents (null, out data, null);
        var parser = new Json.Parser ();
        parser.load_from_data ((string) data, data.length);
        var root = parser.get_root ();
        if (root == null || root.get_node_type () != Json.NodeType.OBJECT)
            throw new IOError.INVALID_DATA ("Identity catalog is not a JSON object");

        var obj = root.get_object ();
        if (!obj.has_member ("accounts"))
            return catalog;

        foreach (var node in obj.get_array_member ("accounts").get_elements ()) {
            if (node.get_node_type () != Json.NodeType.OBJECT)
                continue;
            var o = node.get_object ();
            var acc = new IdentityAccount () {
                id = o.get_string_member ("id"),
                kind = o.has_member ("kind") ? o.get_string_member ("kind") : "imap",
                auth_method = o.has_member ("auth_method")
                    ? o.get_string_member ("auth_method") : "password",
                display_name = o.get_string_member ("display_name"),
                sender_name = o.has_member ("sender_name")
                    ? o.get_string_member ("sender_name") : null,
                email = o.get_string_member ("email"),
                username = o.has_member ("username")
                    ? o.get_string_member ("username")
                    : o.get_string_member ("email"),
                imap_host = o.get_string_member ("imap_host"),
                imap_port = o.has_member ("imap_port")
                    ? (uint) o.get_int_member ("imap_port") : 993,
                imap_tls = !o.has_member ("imap_tls") || o.get_boolean_member ("imap_tls"),
                smtp_host = o.has_member ("smtp_host") ? o.get_string_member ("smtp_host") : null,
                smtp_port = o.has_member ("smtp_port")
                    ? (uint) o.get_int_member ("smtp_port") : 465,
                smtp_tls = !o.has_member ("smtp_tls") || o.get_boolean_member ("smtp_tls"),
                enabled = !o.has_member ("enabled") || o.get_boolean_member ("enabled"),
                graph_scope_stamp = o.has_member ("graph_scope_stamp")
                    ? o.get_string_member ("graph_scope_stamp") : null,
                goa_id = o.has_member ("goa_id") ? o.get_string_member ("goa_id") : null,
                use_mail = !o.has_member ("use_mail") || o.get_boolean_member ("use_mail"),
                use_calendar = !o.has_member ("use_calendar") || o.get_boolean_member ("use_calendar"),
                use_contacts = !o.has_member ("use_contacts") || o.get_boolean_member ("use_contacts"),
            };
            catalog.accounts.add (acc);
        }
        return catalog;
    }

    public void save () throws Error {
        var dir = File.new_for_path (directory ());
        try {
            dir.make_directory_with_parents ();
        } catch (Error e) {
            if (!(e is IOError.EXISTS))
                throw e;
        }

        var builder = new Json.Builder ();
        builder.begin_object ();
        builder.set_member_name ("version");
        builder.add_int_value (FORMAT_VERSION);
        builder.set_member_name ("accounts");
        builder.begin_array ();
        for (uint i = 0; i < this.accounts.length; i++) {
            var a = this.accounts[i];
            builder.begin_object ();
            builder.set_member_name ("id");
            builder.add_string_value (a.id);
            builder.set_member_name ("kind");
            builder.add_string_value (a.kind);
            builder.set_member_name ("auth_method");
            builder.add_string_value (a.auth_method ?? "password");
            builder.set_member_name ("display_name");
            builder.add_string_value (a.display_name);
            if (a.sender_name != null && a.sender_name.length > 0) {
                builder.set_member_name ("sender_name");
                builder.add_string_value (a.sender_name);
            }
            builder.set_member_name ("email");
            builder.add_string_value (a.email);
            builder.set_member_name ("username");
            builder.add_string_value (a.username);
            builder.set_member_name ("imap_host");
            builder.add_string_value (a.imap_host);
            builder.set_member_name ("imap_port");
            builder.add_int_value (a.imap_port);
            builder.set_member_name ("imap_tls");
            builder.add_boolean_value (a.imap_tls);
            if (a.smtp_host != null) {
                builder.set_member_name ("smtp_host");
                builder.add_string_value (a.smtp_host);
            }
            builder.set_member_name ("smtp_port");
            builder.add_int_value (a.smtp_port);
            builder.set_member_name ("smtp_tls");
            builder.add_boolean_value (a.smtp_tls);
            builder.set_member_name ("enabled");
            builder.add_boolean_value (a.enabled);
            if (a.graph_scope_stamp != null && a.graph_scope_stamp.length > 0) {
                builder.set_member_name ("graph_scope_stamp");
                builder.add_string_value (a.graph_scope_stamp);
            }
            if (a.goa_id != null && a.goa_id.length > 0) {
                builder.set_member_name ("goa_id");
                builder.add_string_value (a.goa_id);
            }
            /* Written only when off: older catalogs mean "everything". */
            if (!a.use_mail) {
                builder.set_member_name ("use_mail");
                builder.add_boolean_value (false);
            }
            if (!a.use_calendar) {
                builder.set_member_name ("use_calendar");
                builder.add_boolean_value (false);
            }
            if (!a.use_contacts) {
                builder.set_member_name ("use_contacts");
                builder.add_boolean_value (false);
            }
            builder.end_object ();
        }
        builder.end_array ();
        builder.end_object ();

        var gen = new Json.Generator ();
        gen.set_root (builder.get_root ());
        gen.pretty = true;
        gen.indent = 2;
        gen.to_file (path ());
    }

    public IdentityAccount add_imap (
        string email,
        string display_name,
        string username,
        string imap_host,
        uint imap_port,
        bool imap_tls,
        string? smtp_host,
        uint smtp_port,
        bool smtp_tls
    ) {
        var acc = new IdentityAccount () {
            id = Uuid.string_random (),
            kind = "imap",
            auth_method = "password",
            email = email,
            display_name = display_name,
            sender_name = display_name,
            username = username,
            imap_host = imap_host,
            imap_port = imap_port,
            imap_tls = imap_tls,
            smtp_host = smtp_host,
            smtp_port = smtp_port,
            smtp_tls = smtp_tls,
            enabled = true,
        };
        this.accounts.add (acc);
        return acc;
    }

    public IdentityAccount add_oauth_google (string email, string display_name) {
        var want = email.down ();
        for (uint i = 0; i < this.accounts.length; i++) {
            var existing = this.accounts[i];
            if ((existing.kind ?? "").down () != "google")
                continue;
            if (existing.email == null || existing.email.down () != want)
                continue;
            existing.auth_method = "oauth2";
            existing.display_name = display_name;
            existing.sender_name = display_name;
            existing.username = email;
            existing.enabled = true;
            return existing;
        }
        string id;
        var reclaimed = take_orphan_id (email);
        if (reclaimed != null) {
            message ("Identity: reclaimed local library for %s", email);
            id = reclaimed;
        } else {
            id = Uuid.string_random ();
        }
        var acc = new IdentityAccount () {
            id = id,
            kind = "google",
            auth_method = "oauth2",
            email = email,
            display_name = display_name,
            sender_name = display_name,
            username = email,
            imap_host = "imap.gmail.com",
            imap_port = 993,
            imap_tls = true,
            smtp_host = "smtp.gmail.com",
            smtp_port = 465,
            smtp_tls = true,
            enabled = true,
        };
        this.accounts.add (acc);
        return acc;
    }

    public bool has_id (string id) {
        for (uint i = 0; i < this.accounts.length; i++) {
            if (this.accounts[i].id == id)
                return true;
        }
        return false;
    }

    public IdentityAccount? find_by_email (string email) {
        var want = email.down ();
        for (uint i = 0; i < this.accounts.length; i++) {
            var a = this.accounts[i];
            if (a.email != null && a.email.down () == want)
                return a;
        }
        return null;
    }

    /**
     * Gmail through GNOME Online Accounts: GOA signs in, Letter's engine
     * syncs. An existing Google row for the address switches over in place.
     */
    public IdentityAccount add_goa_google (string email, string display_name, string goa_id) {
        var existing = find_by_email (email);
        if (existing != null && (existing.kind ?? "").down () == "google") {
            existing.auth_method = "goa";
            existing.goa_id = goa_id;
            existing.username = email;
            existing.enabled = true;
            return existing;
        }
        var acc = add_oauth_google (email, display_name);
        acc.auth_method = "goa";
        acc.goa_id = goa_id;
        return acc;
    }

    /**
     * Microsoft 365 / Outlook.com through GOA: GOA's token runs Letter's
     * Graph engine. A row Letter signed in itself is left as it is.
     */
    public IdentityAccount add_goa_microsoft (string email, string display_name, string goa_id) {
        var existing = find_by_email (email);
        if (existing != null) {
            var k = (existing.kind ?? "").down ();
            if ((k == "microsoft" || k == "ms365") && existing.uses_goa ()) {
                existing.goa_id = goa_id;
                existing.enabled = true;
            }
            return existing;
        }
        var acc = add_oauth_microsoft (email, display_name);
        acc.auth_method = "goa";
        acc.goa_id = goa_id;
        return acc;
    }

    /** IMAP/SMTP of GOA: servers and password stay in GOA. */
    public IdentityAccount add_goa_imap (string email, string display_name, string goa_id,
                                         IdentityGoa.MailSettings settings) {
        var existing = find_by_email (email);
        if (existing != null && !existing.uses_goa ())
            return existing;
        var acc = existing;
        if (acc == null) {
            acc = add_imap (email, display_name, settings.imap_user,
                settings.imap_host, settings.imap_port, !settings.imap_starttls,
                settings.smtp_host, settings.smtp_port, !settings.smtp_starttls);
            var reclaimed = take_orphan_id (email);
            if (reclaimed != null)
                acc.id = reclaimed;
        }
        acc.kind = "imap";
        acc.auth_method = "goa";
        acc.goa_id = goa_id;
        acc.enabled = true;
        return acc;
    }

    /** Gmail with an app password (IMAP LOGIN) — mail only. */
    public IdentityAccount add_gmail_app_password (string email, string display_name) {
        var existing = find_by_email (email);
        IdentityAccount acc;
        if (existing != null && (existing.kind ?? "").down () == "google") {
            acc = existing;
            acc.display_name = display_name;
            acc.sender_name = display_name;
        } else {
            acc = add_oauth_google (email, display_name);
        }
        acc.auth_method = "password";
        acc.goa_id = null;
        acc.username = email;
        acc.enabled = true;
        return acc;
    }

    public IdentityAccount add_oauth_microsoft (string email, string display_name) {
        var id = take_orphan_id (email) ?? Uuid.string_random ();
        var acc = new IdentityAccount () {
            id = id,
            kind = "microsoft",
            auth_method = "oauth2",
            email = email,
            display_name = display_name,
            sender_name = display_name,
            username = email,
            imap_host = "outlook.office365.com",
            imap_port = 993,
            imap_tls = true,
            smtp_host = "smtp.office365.com",
            smtp_port = 587,
            smtp_tls = true,
            enabled = true,
        };
        this.accounts.add (acc);
        return acc;
    }

    /** What the account is used for in Letter (saved at once). */
    public static void set_services (string account_id, bool mail, bool calendar, bool contacts) throws Error {
        var catalog = load ();
        for (uint i = 0; i < catalog.accounts.length; i++) {
            var acc = catalog.accounts[i];
            if (acc.id != account_id)
                continue;
            if (acc.use_mail == mail && acc.use_calendar == calendar && acc.use_contacts == contacts)
                return;
            acc.use_mail = mail;
            acc.use_calendar = calendar;
            acc.use_contacts = contacts;
            catalog.save ();
            return;
        }
    }

    public bool remove_by_id (string id) {
        for (uint i = 0; i < this.accounts.length; i++) {
            if (this.accounts[i].id == id) {
                this.accounts.remove_index (i);
                return true;
            }
        }
        return false;
    }

    /**
     * Remove catalog row + libsecret. Optionally wipe Letter’s on-disk library
     * for this Identity id (IMAP engine bodies, header lists, folder tree).
     * Server mail is never deleted.
     */
    public static void remove_account (string account_id, bool wipe_local_library) throws Error {
        var catalog = load ();
        string? email = null;
        for (uint i = 0; i < catalog.accounts.length; i++) {
            if (catalog.accounts[i].id == account_id) {
                email = catalog.accounts[i].email;
                break;
            }
        }
        if (!catalog.remove_by_id (account_id)) {
            throw new IOError.NOT_FOUND (
                _("No Letter Identity account “%s”.").printf (account_id)
            );
        }
        catalog.save ();

        try {
            IdentitySecrets.clear_password (account_id);
        } catch (Error e) {
            warning ("Clear Identity password: %s", e.message);
        }
        try {
            IdentitySecrets.clear_oauth_tokens (account_id);
        } catch (Error e) {
            warning ("Clear Identity OAuth: %s", e.message);
        }
        try {
            IdentitySecrets.clear_oauth_tokens (IdentityOAuth.graph_secret_id (account_id));
        } catch (Error e) {
            warning ("Clear Identity Graph OAuth: %s", e.message);
        }

        if (wipe_local_library) {
            wipe_local_library_files (account_id);
            clear_orphan_id (account_id);
            if (email != null)
                clear_orphan_email (email);
        } else if (email != null && email.length > 0) {
            /* Keep-cache: remember id so a later Add Account reuses the library. */
            remember_orphan (email, account_id);
        }
    }

    public static string orphans_path () {
        return Path.build_filename (directory (), "orphans.json");
    }

    public static string normalize_account_email (string email) {
        return email.strip ().down ();
    }

    /** Map email → account_id for Remove + keep cache. */
    public static void remember_orphan (string email, string account_id) {
        var key = normalize_account_email (email);
        if (key.length == 0 || account_id.length == 0)
            return;
        try {
            var map = load_orphans ();
            /* Drop any other email pointing at this id. */
            var drop = new GenericArray<string> ();
            map.foreach ((k, v) => {
                if (v == account_id)
                    drop.add (k);
            });
            for (uint i = 0; i < drop.length; i++)
                map.remove (drop[i]);
            map.set (key, account_id);
            save_orphans (map);
        } catch (Error e) {
            warning ("Identity orphan remember: %s", e.message);
        }
    }

    public static void clear_orphan_email (string email) {
        var key = normalize_account_email (email);
        if (key.length == 0)
            return;
        try {
            var map = load_orphans ();
            if (!map.remove (key))
                return;
            save_orphans (map);
        } catch (Error e) {
            warning ("Identity orphan clear email: %s", e.message);
        }
    }

    public static void clear_orphan_id (string account_id) {
        if (account_id.length == 0)
            return;
        try {
            var map = load_orphans ();
            var drop = new GenericArray<string> ();
            map.foreach ((k, v) => {
                if (v == account_id)
                    drop.add (k);
            });
            if (drop.length == 0)
                return;
            for (uint i = 0; i < drop.length; i++)
                map.remove (drop[i]);
            save_orphans (map);
        } catch (Error e) {
            warning ("Identity orphan clear id: %s", e.message);
        }
    }

    /**
     * Peek + remove orphan id for this email (reclaim local library on re-add).
     */
    public static string? take_orphan_id (string email) {
        var key = normalize_account_email (email);
        if (key.length == 0)
            return null;
        try {
            var map = load_orphans ();
            var id = map.get (key);
            if (id == null || id.length == 0)
                return null;
            map.remove (key);
            save_orphans (map);
            return id;
        } catch (Error e) {
            warning ("Identity orphan take: %s", e.message);
            return null;
        }
    }

    private static HashTable<string, string> load_orphans () throws Error {
        var map = new HashTable<string, string> (str_hash, str_equal);
        var file = File.new_for_path (orphans_path ());
        if (!file.query_exists ())
            return map;
        uint8[] data;
        file.load_contents (null, out data, null);
        var parser = new Json.Parser ();
        parser.load_from_data ((string) data, data.length);
        var root = parser.get_root ();
        if (root == null || root.get_node_type () != Json.NodeType.OBJECT)
            return map;
        var obj = root.get_object ();
        foreach (var name in obj.get_members ()) {
            var node = obj.get_member (name);
            if (node != null && node.get_node_type () == Json.NodeType.VALUE) {
                var id = node.get_string ();
                if (id != null && id.length > 0)
                    map.set (name, id);
            }
        }
        return map;
    }

    private static void save_orphans (HashTable<string, string> map) throws Error {
        var dir = File.new_for_path (directory ());
        try {
            dir.make_directory_with_parents ();
        } catch (Error e) {
            if (!(e is IOError.EXISTS))
                throw e;
        }
        var builder = new Json.Builder ();
        builder.begin_object ();
        var keys = new GenericArray<string> ();
        map.foreach ((k, v) => {
            keys.add (k);
        });
        keys.sort_with_data ((a, b) => {
            return strcmp (a, b);
        });
        for (uint i = 0; i < keys.length; i++) {
            builder.set_member_name (keys[i]);
            builder.add_string_value (map.get (keys[i]));
        }
        builder.end_object ();
        var gen = new Json.Generator ();
        gen.set_root (builder.get_root ());
        gen.pretty = true;
        gen.indent = 2;
        gen.to_file (orphans_path ());
    }

    /** Persist graph_scope_stamp on an existing catalog row. */
    public static void set_graph_scope_stamp (string account_id, string stamp) throws Error {
        var catalog = load ();
        for (uint i = 0; i < catalog.accounts.length; i++) {
            if (catalog.accounts[i].id != account_id)
                continue;
            catalog.accounts[i].graph_scope_stamp = stamp;
            catalog.save ();
            return;
        }
        throw new IOError.NOT_FOUND (
            _("No Letter Identity account “%s”.").printf (account_id)
        );
    }

    public static string engine_imap_dir (string account_id) {
        return Path.build_filename (
            Environment.get_user_data_dir (),
            "letter",
            "engine",
            "imap",
            account_id
        );
    }

    public static string engine_graph_dir (string account_id) {
        return Path.build_filename (
            Environment.get_user_data_dir (),
            "letter",
            "engine",
            "graph",
            account_id
        );
    }

    public static uint64 local_library_bytes (string account_id) {
        var headers = Path.build_filename (
            MailCache.header_list_cache_dir (),
            Checksum.compute_for_string (ChecksumType.SHA256, account_id)
        );
        uint64 total = directory_size (engine_imap_dir (account_id))
            + directory_size (engine_graph_dir (account_id))
            + directory_size (headers);
        var tree = MailCache.folder_tree_cache_file (account_id);
        if (FileUtils.test (tree, FileTest.IS_REGULAR)) {
            try {
                total += File.new_for_path (tree).query_info (
                    FileAttribute.STANDARD_SIZE,
                    FileQueryInfoFlags.NONE
                ).get_size ();
            } catch (Error e) {
            }
        }
        return total;
    }

    public static void wipe_local_library_files (string account_id) {
        delete_tree_quiet (engine_imap_dir (account_id));
        delete_tree_quiet (engine_graph_dir (account_id));
        MailCache.delete_header_list_cache (account_id);
        MailCache.delete_folder_tree_cache (account_id);
        /* Prefetch / misc under cache/letter/mail/<id> if present. */
        delete_tree_quiet (Path.build_filename (
            Environment.get_user_cache_dir (), "letter", "mail", account_id
        ));
        delete_tree_quiet (Path.build_filename (
            Environment.get_user_data_dir (), "letter", "mail", account_id
        ));
    }

    private static uint64 directory_size (string path) {
        if (path.length == 0 || !FileUtils.test (path, FileTest.IS_DIR))
            return 0;
        uint64 total = 0;
        try {
            var dir = File.new_for_path (path);
            var enumerator = dir.enumerate_children (
                "standard::name,standard::type,standard::size",
                FileQueryInfoFlags.NOFOLLOW_SYMLINKS
            );
            FileInfo? info = null;
            while ((info = enumerator.next_file ()) != null) {
                if (info.get_file_type () == FileType.DIRECTORY)
                    total += directory_size (Path.build_filename (path, info.get_name ()));
                else
                    total += info.get_size ();
            }
        } catch (Error e) {
        }
        return total;
    }

    private static void delete_tree_quiet (string path) {
        try {
            var file = File.new_for_path (path);
            if (!file.query_exists ())
                return;
            delete_file_recursive (file);
        } catch (Error e) {
            warning ("Identity wipe %s: %s", path, e.message);
        }
    }

    private static void delete_file_recursive (File file) throws Error {
        if (file.query_file_type (FileQueryInfoFlags.NOFOLLOW_SYMLINKS) == FileType.DIRECTORY) {
            var enumerator = file.enumerate_children (
                FileAttribute.STANDARD_NAME,
                FileQueryInfoFlags.NOFOLLOW_SYMLINKS
            );
            FileInfo? info = null;
            while ((info = enumerator.next_file ()) != null)
                delete_file_recursive (enumerator.get_child (info));
        }
        file.delete ();
    }
}
