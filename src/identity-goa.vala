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
    }

    /** The host GOA daemon is running or can be started. */
    public static bool available () {
        if (Environment.get_variable ("LETTER_SKIP_GOA") == "1")
            return false;
        return Utils.session_bus_name_available (BUS_NAME);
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

    /** Google accounts in GOA whose mail is enabled. */
    public static async GenericArray<GoogleAccount> list_google (Cancellable? cancellable = null) {
        var found = new GenericArray<GoogleAccount> ();
        if (!available ())
            return found;
        try {
            var client = yield new Goa.Client (cancellable);
            foreach (var object in client.get_accounts ()) {
                var account = object.get_account ();
                var mail = object.get_mail ();
                if (account == null || mail == null)
                    continue;
                if ((account.provider_type ?? "") != "google" || account.mail_disabled)
                    continue;
                var email = mail.email_address ?? account.identity;
                if (email == null || email.index_of_char ('@') <= 0)
                    continue;
                var name = mail.name;
                if (name == null || name.strip ().length == 0)
                    name = account.presentation_identity ?? email;
                found.add (new GoogleAccount () {
                    goa_id = account.id,
                    email = email,
                    display_name = name,
                });
            }
        } catch (Error e) {
            debug ("GOA Google accounts: %s", e.message);
        }
        return found;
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

    /* One host shell picks the app, so nothing depends on a separate
     * “is it installed?” probe from inside the sandbox. */
    private const string ADD_ACCOUNT_SCRIPT =
        "if command -v gnome-online-accounts-gtk >/dev/null 2>&1; then exec gnome-online-accounts-gtk; "
        + "elif command -v gnome-control-center >/dev/null 2>&1; then exec gnome-control-center online-accounts; "
        + "else exit 127; fi";

    /**
     * Open the place where the user adds a Google account: GNOME Settings on
     * GNOME, the standalone Online Accounts app elsewhere (Cinnamon, KDE …).
     */
    public static void open_add_account () {
        if (Utils.is_gnome_session ()) {
            Utils.open_online_accounts ();
            return;
        }
        string[] argv;
        if (Utils.running_in_flatpak ())
            argv = { "flatpak-spawn", "--host", "sh", "-c", ADD_ACCOUNT_SCRIPT };
        else
            argv = { "sh", "-c", ADD_ACCOUNT_SCRIPT };
        try {
            Pid pid;
            Process.spawn_async (null, argv, null,
                SpawnFlags.SEARCH_PATH | SpawnFlags.DO_NOT_REAP_CHILD, null, out pid);
            ChildWatch.add (pid, (p, status) => {
                if (!Process.if_exited (status) || Process.exit_status (status) != 0)
                    warning ("Online Accounts app did not start (wait status %d)", status);
                Process.close_pid (p);
            });
        } catch (Error e) {
            warning ("Could not open Online Accounts: %s", e.message);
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
