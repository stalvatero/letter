/**
 * Letter Identity accounts that borrow their sign-in from GNOME Online
 * Accounts (auth_method "goa").
 *
 * GOA owns the Google OAuth client, the consent and the refresh token; Letter
 * only asks the host daemon for a fresh access token over its public D-Bus
 * API (OAuth2Based.GetAccessToken) and runs mail through its own engine.
 * Plain GDBus calls, no Goa.Client: the IMAP/SMTP engine asks from worker
 * threads.
 */
public class Mail.IdentityGoa : Object {
    public const string BUS_NAME = "org.gnome.OnlineAccounts";
    private const string ACCOUNTS_PATH = "/org/gnome/OnlineAccounts/Accounts/";
    private const string ACCOUNT_IFACE = "org.gnome.OnlineAccounts.Account";
    private const string OAUTH2_IFACE = "org.gnome.OnlineAccounts.OAuth2Based";

    /** One Google account GOA offers with mail turned on. */
    public class GoogleAccount : Object {
        public string goa_id { get; set; }
        public string email { get; set; }
        public string display_name { get; set; }
        /* GOA provider type: "google", "ms_graph" (Microsoft 365) or "imap_smtp". */
        public string provider_type { get; set; default = "google"; }
    }

    /** The host GOA daemon is running or can be started. */
    public static bool available () {
        return Utils.session_bus_name_available (BUS_NAME);
    }

    /* Online Accounts entries removed from Letter by the user: not linked
     * again at the next launch. Adding one back in Letter clears the mark. */
    private static Settings? app_settings () {
        var source = SettingsSchemaSource.get_default ();
        if (source == null || source.lookup (Config.APP_ID, true) == null)
            return null;
        return new Settings (Config.APP_ID);
    }

    public static bool removed_from_letter (string goa_id) {
        var settings = app_settings ();
        return settings != null && goa_id in settings.get_strv ("goa-removed-from-letter");
    }

    public static void set_removed_from_letter (string goa_id, bool removed) {
        var settings = app_settings ();
        if (settings == null)
            return;
        string[] kept = {};
        foreach (var id in settings.get_strv ("goa-removed-from-letter")) {
            if (id != goa_id)
                kept += id;
        }
        if (removed)
            kept += goa_id;
        settings.set_strv ("goa-removed-from-letter", kept);
    }

    /**
     * Ask the session bus to rescan its service files, so a daemon installed
     * a moment ago becomes activatable without logging out. Best effort.
     */
    public static void reload_bus_services () {
        try {
            var conn = Bus.get_sync (BusType.SESSION, null);
            conn.call_sync (
                "org.freedesktop.DBus",
                "/org/freedesktop/DBus",
                "org.freedesktop.DBus",
                "ReloadConfig",
                null,
                null,
                DBusCallFlags.NONE,
                5000,
                null
            );
        } catch (Error e) {
            debug ("D-Bus ReloadConfig: %s", e.message);
        }
    }

    /**
     * Mail accounts in GOA (mail turned on) that Letter's engine can run:
     * Google and Microsoft 365 by token, IMAP/SMTP by password. Exchange
     * (EWS) is listed apart: Letter's engine has no EWS.
     */
    public static async GenericArray<GoogleAccount> list_mail_accounts (Cancellable? cancellable = null,
                                                                       string[]? only = null) {
        string[] providers = only ?? new string[] { "google", "ms_graph", "imap_smtp" };
        var found = new GenericArray<GoogleAccount> ();
        if (!available ())
            return found;
        try {
            var client = yield new Goa.Client (cancellable);
            foreach (var object in client.get_accounts ()) {
                var account = object.get_account ();
                if (account == null || account.mail_disabled)
                    continue;
                var type = account.provider_type ?? "";
                if (!(type in providers))
                    continue;
                var mail = object.get_mail ();
                /* Microsoft 365 may publish no Mail interface: the account
                 * identity is the address. */
                if (mail == null && type != "ms_graph")
                    continue;
                var email = mail != null && mail.email_address != null ? mail.email_address : account.identity;
                if (email == null || email.index_of_char ('@') <= 0)
                    email = account.presentation_identity;
                if (email == null || email.index_of_char ('@') <= 0)
                    continue;
                var name = mail != null ? mail.name : null;
                if (name == null || name.strip ().length == 0)
                    name = account.presentation_identity ?? email;
                found.add (new GoogleAccount () {
                    goa_id = account.id,
                    email = email,
                    display_name = name,
                    provider_type = type,
                });
            }
        } catch (Error e) {
            debug ("GOA mail accounts: %s", e.message);
        }
        return found;
    }

    /**
     * Put a GOA account in Letter's catalog: GOA keeps the sign-in, Letter's
     * engine runs mail (and calendar and contacts where it can). Worker
     * thread or main loop; reads GOA over D-Bus.
     */
    public static IdentityAccount link_account (GoogleAccount found, string? keep_id = null) throws Error {
        set_removed_from_letter (found.goa_id, false);
        var catalog = IdentityCatalog.load ();
        var existed = catalog.find_by_email (found.email) != null;
        IdentityAccount acc;
        switch (found.provider_type) {
        case "ms_graph":
            acc = catalog.add_goa_microsoft (found.email, found.display_name, found.goa_id);
            break;
        case "imap_smtp":
            var probe = new IdentityAccount () {
                id = "", email = found.email, auth_method = "goa", kind = "imap", goa_id = found.goa_id,
            };
            var settings = mail_settings_sync (probe);
            if (settings.imap_plain || settings.smtp_plain)
                throw new IOError.NOT_SUPPORTED (
                    _("“%s” uses an unencrypted connection, which Letter does not support.").printf (found.email));
            acc = catalog.add_goa_imap (found.email, found.display_name, found.goa_id, settings);
            break;
        default:
            acc = catalog.add_goa_google (found.email, found.display_name, found.goa_id);
            break;
        }
        /* Keep the id Letter 1.x used (the EDS mail source): per-account
         * settings, the outbox and the search index stay attached. */
        if (!existed && keep_id != null && keep_id.length > 0 && !catalog.has_id (keep_id))
            acc.id = keep_id;
        catalog.save ();
        return acc;
    }

    /** Google accounts in GOA whose mail is enabled. */
    public static async GenericArray<GoogleAccount> list_google (Cancellable? cancellable = null) {
        return yield list_mail_accounts (cancellable, { "google" });
    }

    /** Where an IMAP/SMTP account of GOA lives (read live: the user may
     * change it in Online Accounts). */
    public class MailSettings : Object {
        public string imap_host = "";
        public uint16 imap_port = 993;
        public string imap_user = "";
        public bool imap_starttls;
        public bool imap_plain;
        public bool imap_accept_invalid;
        public string smtp_host = "";
        public uint16 smtp_port = 465;
        public string smtp_user = "";
        public bool smtp_auth = true;
        public bool smtp_starttls;
        public bool smtp_plain;
        public bool smtp_accept_invalid;
    }

    private const string MAIL_IFACE = "org.gnome.OnlineAccounts.Mail";
    private const string PASSWORD_IFACE = "org.gnome.OnlineAccounts.PasswordBased";

    public static MailSettings mail_settings_sync (IdentityAccount account) throws Error {
        var path = account_path (account);
        check_account_sync (account, path);
        Variant props;
        try {
            props = Bus.get_sync (BusType.SESSION, null).call_sync (
                BUS_NAME, path, "org.freedesktop.DBus.Properties", "GetAll",
                new Variant ("(s)", MAIL_IFACE), new VariantType ("(a{sv})"),
                DBusCallFlags.NONE, 10000, null
            );
        } catch (Error e) {
            throw explain (account, e);
        }
        var dict = new VariantDict (props.get_child_value (0));
        var settings = new MailSettings ();
        var imap_ssl = flag (dict, "ImapUseSsl");
        settings.imap_starttls = !imap_ssl && flag (dict, "ImapUseTls");
        settings.imap_plain = !imap_ssl && !settings.imap_starttls;
        settings.imap_accept_invalid = flag (dict, "ImapAcceptSslErrors");
        split_host (text (dict, "ImapHost"), imap_ssl ? 993 : 143,
                    out settings.imap_host, out settings.imap_port);
        settings.imap_user = text (dict, "ImapUserName");
        var smtp_ssl = flag (dict, "SmtpUseSsl");
        settings.smtp_starttls = !smtp_ssl && flag (dict, "SmtpUseTls");
        settings.smtp_plain = !smtp_ssl && !settings.smtp_starttls;
        settings.smtp_accept_invalid = flag (dict, "SmtpAcceptSslErrors");
        settings.smtp_auth = !dict.contains ("SmtpUseAuth") || flag (dict, "SmtpUseAuth");
        split_host (text (dict, "SmtpHost"), smtp_ssl ? 465 : 587,
                    out settings.smtp_host, out settings.smtp_port);
        settings.smtp_user = text (dict, "SmtpUserName");
        if (settings.smtp_user.length == 0)
            settings.smtp_user = settings.imap_user;
        if (settings.imap_host.length == 0)
            throw new IdentityOAuthError.CONFIG (
                _("Online Accounts has no mail server for “%s”.").printf (account.email));
        return settings;
    }

    /** A password GOA keeps ("imap-password", "smtp-password"). */
    public static string password_sync (IdentityAccount account, string id) throws Error {
        var path = account_path (account);
        try {
            var reply = Bus.get_sync (BusType.SESSION, null).call_sync (
                BUS_NAME, path, PASSWORD_IFACE, "GetPassword",
                new Variant ("(s)", id), new VariantType ("(s)"), DBusCallFlags.NONE, 30000, null
            );
            string password;
            reply.get ("(s)", out password);
            return password;
        } catch (Error e) {
            throw explain (account, e);
        }
    }

    private static bool flag (VariantDict dict, string key) {
        var v = dict.lookup_value (key, VariantType.BOOLEAN);
        return v != null && v.get_boolean ();
    }

    private static string text (VariantDict dict, string key) {
        var v = dict.lookup_value (key, VariantType.STRING);
        return v != null ? v.get_string ().strip () : "";
    }

    /* "host" or "host:port" ([v6]:port too). */
    internal static void split_host (string raw, uint16 fallback, out string host, out uint16 port) {
        host = raw;
        port = fallback;
        var colon = raw.last_index_of_char (':');
        if (colon <= 0 || raw.index_of_char (']') > colon)
            return;
        var tail = raw.substring (colon + 1);
        uint64 n;
        if (!uint64.try_parse (tail, out n) || n == 0 || n > 65535)
            return;
        host = raw.substring (0, colon).replace ("[", "").replace ("]", "");
        port = (uint16) n;
    }

    /** Fresh access token for an Identity row with auth_method "goa". */
    public static string access_token_sync (IdentityAccount account) throws Error {
        var path = account_path (account);
        check_account_sync (account, path);
        try {
            var reply = Bus.get_sync (BusType.SESSION, null).call_sync (
                BUS_NAME, path, OAUTH2_IFACE, "GetAccessToken",
                null, new VariantType ("(si)"), DBusCallFlags.NONE, 30000, null
            );
            string token;
            int expires_in;
            reply.get ("(si)", out token, out expires_in);
            if (token == null || token.length == 0)
                throw new IdentityOAuthError.TOKEN (needs_sign_in (account));
            return token;
        } catch (Error e) {
            throw explain (account, e);
        }
    }

    /**
     * The server refused a token GOA still thinks is valid: have GOA check
     * the credentials again (it refreshes or flags the account).
     */
    public static void ensure_credentials_sync (IdentityAccount account) throws Error {
        var path = account_path (account);
        try {
            Bus.get_sync (BusType.SESSION, null).call_sync (
                BUS_NAME, path, ACCOUNT_IFACE, "EnsureCredentials",
                null, new VariantType ("(i)"), DBusCallFlags.NONE, 30000, null
            );
        } catch (Error e) {
            throw explain (account, e);
        }
    }

    private static string account_path (IdentityAccount account) throws Error {
        var id = account.goa_id;
        if (id == null || id.length == 0 || !Variant.is_object_path (ACCOUNTS_PATH + id)) {
            throw new IdentityOAuthError.CONFIG (
                _("“%s” is not linked to an Online Accounts account.").printf (account.email)
            );
        }
        return ACCOUNTS_PATH + id;
    }

    /* Mail switched off or sign-in expired in GOA: say so before the token. */
    private static void check_account_sync (IdentityAccount account, string path) throws Error {
        Variant props;
        try {
            props = Bus.get_sync (BusType.SESSION, null).call_sync (
                BUS_NAME, path, "org.freedesktop.DBus.Properties", "GetAll",
                new Variant ("(s)", ACCOUNT_IFACE), new VariantType ("(a{sv})"),
                DBusCallFlags.NONE, 10000, null
            );
        } catch (Error e) {
            throw explain (account, e);
        }
        var dict = new VariantDict (props.get_child_value (0));
        bool mail_disabled = false;
        bool attention = false;
        dict.lookup ("MailDisabled", "b", out mail_disabled);
        dict.lookup ("AttentionNeeded", "b", out attention);
        if (mail_disabled) {
            throw new IdentityOAuthError.TOKEN (
                _("Mail is turned off for “%s” in Online Accounts. Turn it back on there to keep receiving mail in Letter.")
                    .printf (account.email)
            );
        }
        if (attention)
            throw new IdentityOAuthError.TOKEN (needs_sign_in (account));
    }

    private static string needs_sign_in (IdentityAccount account) {
        return _("Online Accounts needs you to sign in to “%s” again. Open Online Accounts and sign in; Letter picks it up by itself.")
            .printf (account.email);
    }

    private static Error explain (IdentityAccount account, Error e) {
        if (e is IdentityOAuthError)
            return e;
        var remote = DBusError.get_remote_error (e) ?? "";
        if (remote == "org.freedesktop.DBus.Error.ServiceUnknown"
            || remote == "org.freedesktop.DBus.Error.NameHasNoOwner") {
            return new IdentityOAuthError.TOKEN (
                _("Online Accounts is not running on this system, so Letter cannot sign in to “%s”.")
                    .printf (account.email)
            );
        }
        if (remote == "org.freedesktop.DBus.Error.UnknownObject"
            || remote == "org.freedesktop.DBus.Error.UnknownMethod"
            || remote == "org.freedesktop.DBus.Error.UnknownInterface") {
            return new IdentityOAuthError.TOKEN (
                _("“%s” is no longer in Online Accounts. Add it there again, or remove it from Letter.")
                    .printf (account.email)
            );
        }
        if (remote == "org.gnome.OnlineAccounts.Error.NotAuthorized")
            return new IdentityOAuthError.TOKEN (needs_sign_in (account));
        DBusError.strip_remote_error (e);
        return new IdentityOAuthError.TOKEN (
            _("Online Accounts could not sign in to “%s”: %s").printf (account.email, e.message)
        );
    }

    /** The Online Accounts window (GNOME Settings or the standalone app). */
    public static void open_add_account () {
        Utils.open_online_accounts ();
    }

    public enum AddResult {
        ADDED,
        DISMISSED,
        EXISTS,
        FAILED,
        /* This host cannot open the provider directly: use the window. */
        UNAVAILABLE,
    }

    /**
     * Sign in to one provider ("google") straight away: GOA's own sign-in
     * dialog, without the list of providers. A small script on the host
     * (resource goa-add-account.py) calls the host's GOA backend, so the
     * account, its tokens and its keyring entry are GOA's as usual.
     */
    private static bool adding;

    public static async AddResult add_provider_account (string provider, out string message) {
        message = "";
        if (Environment.get_variable ("LETTER_GOA_WINDOW") == "1")
            return AddResult.UNAVAILABLE;
        /* One sign-in dialog at a time. */
        if (adding)
            return AddResult.DISMISSED;
        adding = true;
        var result = yield run_add_script (provider, out message);
        adding = false;
        return result;
    }

    private static async AddResult run_add_script (string provider, out string message) {
        message = "";
        string script;
        try {
            var bytes = resources_lookup_data ("/io/github/stalvatero/Letter/goa-add-account.py",
                                               ResourceLookupFlags.NONE);
            script = (string) bytes.get_data ();
        } catch (Error e) {
            return AddResult.UNAVAILABLE;
        }
        string[] argv = {};
        if (Utils.running_in_flatpak ()) {
            argv += "flatpak-spawn";
            argv += "--host";
        }
        argv += "python3";
        argv += "-I";
        argv += "-c";
        argv += script;
        argv += provider;
        try {
            var process = new Subprocess.newv (argv, SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_PIPE);
            string? out_text, err_text;
            yield process.communicate_utf8_async (null, null, out out_text, out err_text);
            if (!process.get_if_exited ())
                return AddResult.UNAVAILABLE;
            switch (process.get_exit_status ()) {
            case 0:
                /* The new account's D-Bus path. */
                message = (out_text ?? "").strip ();
                return AddResult.ADDED;
            case 3:
                return AddResult.DISMISSED;
            case 5:
                return AddResult.EXISTS;
            case 6:
                message = (err_text ?? "").strip ();
                return AddResult.FAILED;
            default:
                /* 4, or python3 missing (127): the window still works. */
                debug ("GOA direct add unavailable: %s", (err_text ?? "").strip ());
                return AddResult.UNAVAILABLE;
            }
        } catch (Error e) {
            debug ("GOA direct add: %s", e.message);
            return AddResult.UNAVAILABLE;
        }
    }

    /**
     * Shell command that installs Online Accounts on this distribution, or
     * null when Letter does not know the package manager.
     */
    public static string? install_command () {
        var ids = os_release_ids ();
        foreach (unowned string id in ids) {
            switch (id) {
            case "fedora":
                return "sudo dnf install gnome-online-accounts gnome-online-accounts-gtk";
            case "arch":
                return "sudo pacman -S gnome-online-accounts gnome-online-accounts-gtk";
            case "debian":
            case "ubuntu":
                return "sudo apt install gnome-online-accounts gnome-online-accounts-gtk";
            case "opensuse":
            case "suse":
                return "sudo zypper install gnome-online-accounts";
            default:
                break;
            }
        }
        return null;
    }

    /* ID first, then ID_LIKE entries (Mint → ubuntu, Manjaro → arch …).
     * Inside Flatpak the host file is mounted at /run/host/os-release. */
    private static string[] os_release_ids () {
        string[] ids = {};
        string[] paths = { "/run/host/os-release", "/etc/os-release", "/usr/lib/os-release" };
        foreach (unowned string path in paths) {
            string text;
            try {
                if (!FileUtils.get_contents (path, out text))
                    continue;
            } catch (Error e) {
                continue;
            }
            string? like = null;
            foreach (unowned string line in text.split ("\n")) {
                if (line.has_prefix ("ID="))
                    ids += unquote (line.substring (3));
                else if (line.has_prefix ("ID_LIKE="))
                    like = unquote (line.substring (8));
            }
            if (like != null) {
                foreach (unowned string part in like.split (" ")) {
                    if (part.length > 0)
                        ids += part;
                }
            }
            break;
        }
        return ids;
    }

    private static string unquote (string value) {
        var v = value.strip ();
        if (v.length >= 2 && (v[0] == '"' || v[0] == '\''))
            v = v.substring (1, v.length - 2);
        return v.down ();
    }
}
