namespace Mail.Utils {
    public static string app_display_name () {
        if (Config.PROFILE == "development")
            return _("Letter (Development)");
        return _("Letter");
    }

    public class GithubRelease {
        public string version;
        public string html_url;

        public GithubRelease (string version, string html_url) {
            this.version = version;
            this.html_url = html_url;
        }
    }

    public static string normalize_version (string? raw) {
        if (raw == null)
            return "";
        var version = raw.strip ();
        if (version.has_prefix ("v") || version.has_prefix ("V"))
            version = version.substring (1).strip ();
        var cut = version.index_of_char ('~');
        if (cut < 0)
            cut = version.index_of_char ('+');
        if (cut > 0)
            version = version.substring (0, cut);
        return version;
    }

    /* Positive when a is newer than b. Ignores a leading "v" and Debian "~". */
    public static int compare_versions (string a, string b) {
        var left = split_version_parts (normalize_version (a));
        var right = split_version_parts (normalize_version (b));
        uint n = uint.max (left.length, right.length);
        for (uint i = 0; i < n; i++) {
            int ai = i < left.length ? left[i] : 0;
            int bi = i < right.length ? right[i] : 0;
            if (ai != bi)
                return ai - bi;
        }
        return 0;
    }

    private static int[] split_version_parts (string version) {
        var core = version;
        var dash = core.index_of_char ('-');
        if (dash >= 0)
            core = core.substring (0, dash);
        var pieces = core.split (".");
        var parts = new int[pieces.length];
        for (int i = 0; i < pieces.length; i++) {
            var piece = pieces[i];
            if (piece.length == 0) {
                parts[i] = 0;
                continue;
            }
            var digits = new StringBuilder ();
            int index = 0;
            unichar c;
            while (piece.get_next_char (ref index, out c)) {
                if (c.isdigit ())
                    digits.append_unichar (c);
                else
                    break;
            }
            parts[i] = digits.len > 0 ? int.parse (digits.str) : 0;
        }
        return parts;
    }

    public static async GithubRelease fetch_latest_github_release (
        string owner,
        string repo
    ) throws Error {
        var url = "https://api.github.com/repos/%s/%s/releases/latest".printf (owner, repo);
        var message = new Soup.Message ("GET", url);
        message.request_headers.append (
            "Accept",
            "application/vnd.github+json"
        );
        message.request_headers.append (
            "User-Agent",
            "Letter/%s (+https://github.com/stalvatero/letter)".printf (Config.VERSION)
        );
        var session = (Soup.Session) Object.new (
            typeof (Soup.Session),
            "timeout", 20
        );
        var body = yield session.send_and_read_async (message, Priority.DEFAULT, null);
        if (message.status_code != Soup.Status.OK)
            throw new IOError.FAILED ("HTTP %u", message.status_code);

        var parser = new Json.Parser ();
        unowned uint8[] data = body.get_data ();
        parser.load_from_data ((string) data, (ssize_t) data.length);
        var root = parser.get_root ();
        if (root == null || root.get_node_type () != Json.NodeType.OBJECT)
            throw new IOError.INVALID_DATA ("Unexpected GitHub release payload");

        var obj = root.get_object ();
        var tag = obj.get_string_member_with_default ("tag_name", "");
        var html_url = obj.get_string_member_with_default ("html_url", "");
        var version = normalize_version (tag);
        if (version.length == 0 || html_url.length == 0)
            throw new IOError.INVALID_DATA ("GitHub release missing tag or URL");
        return new GithubRelease (version, html_url);
    }

    public static void migrate_legacy_app_dirs () {
        migrate_dir (
            Path.build_filename (Environment.get_user_data_dir (), "gnome-mail"),
            Path.build_filename (Environment.get_user_data_dir (), "letter")
        );
        migrate_dir (
            Path.build_filename (Environment.get_user_cache_dir (), "gnome-mail"),
            Path.build_filename (Environment.get_user_cache_dir (), "letter")
        );
    }

    private static void migrate_dir (string old_path, string new_path) {
        var old_file = File.new_for_path (old_path);
        var new_file = File.new_for_path (new_path);
        if (!old_file.query_exists () || new_file.query_exists ())
            return;
        try {
            old_file.move (new_file, FileCopyFlags.NONE);
            message ("Moved %s → %s", old_path, new_path);
        } catch (Error e) {
            warning ("Could not migrate %s to %s: %s", old_path, new_path, e.message);
        }
    }

    /** High-level sync milestones (default on). */
    public static void sync_log (string text) {
        var stamp = new DateTime.now_local ().format ("%H:%M:%S");
        message ("[letter-sync %s] %s", stamp, text);
    }

    /** Per-folder / Camel / Graph chatter — only with LETTER_SYNC_VERBOSE=1. */
    public static bool sync_log_verbose () {
        var v = Environment.get_variable ("LETTER_SYNC_VERBOSE");
        if (v == null || v.length == 0)
            return false;
        var down = v.down ();
        return down == "1" || down == "true" || down == "yes";
    }

    public static void sync_log_detail (string text) {
        if (!sync_log_verbose ())
            return;
        sync_log (text);
    }

    /* Pin EGL and Vulkan to the GPU that has the connected display. A
     * secondary NVIDIA device stays closed, so WebKit cannot render on it. */
    public static void use_display_gpu () {
        if (Environment.get_variable ("__EGL_VENDOR_LIBRARY_FILENAMES") != null)
            return;

        string vendor;
        string? pci;
        if (!display_gpu (out vendor, out pci))
            return;
        if (vendor.down () == "0x10de")
            return;

        var mesa = first_existing_file ({
            "/usr/lib/x86_64-linux-gnu/GL/glvnd/egl_vendor.d/50_mesa.json",
            "/usr/share/glvnd/egl_vendor.d/50_mesa.json",
            "/usr/lib/x86_64-linux-gnu/GL/default/share/glvnd/egl_vendor.d/50_mesa.json",
        });
        if (mesa == null)
            return;

        Environment.set_variable ("__EGL_VENDOR_LIBRARY_FILENAMES", mesa, true);
        if (pci != null && Environment.get_variable ("DRI_PRIME") == null) {
            var prime = "pci-" + pci.replace (":", "_").replace (".", "_");
            Environment.set_variable ("DRI_PRIME", prime, true);
        }

        string? icd_name = null;
        var v = vendor.down ();
        if (v == "0x8086")
            icd_name = "intel_icd.x86_64.json";
        else if (v == "0x1002")
            icd_name = "radeon_icd.x86_64.json";
        if (icd_name != null
            && Environment.get_variable ("VK_DRIVER_FILES") == null
            && Environment.get_variable ("VK_ICD_FILENAMES") == null) {
            var icd = first_existing_file ({
                "/usr/lib/x86_64-linux-gnu/GL/vulkan/icd.d/" + icd_name,
                "/usr/share/vulkan/icd.d/" + icd_name,
                "/usr/lib/x86_64-linux-gnu/GL/default/lib/vulkan/icd.d/" + icd_name,
            });
            if (icd != null)
                Environment.set_variable ("VK_DRIVER_FILES", icd, true);
        }

        sync_log ("display GPU %s%s; rendering stays on that GPU".printf (
            vendor,
            pci != null ? " " + pci : ""
        ));
    }

    private static bool display_gpu (out string vendor, out string? pci) {
        vendor = "";
        pci = null;
        Dir dir;
        try {
            dir = Dir.open ("/sys/class/drm");
        } catch (Error e) {
            return false;
        }

        string? boot_vendor = null;
        string? boot_pci = null;
        string? any_vendor = null;
        string? any_pci = null;
        unowned string? name = null;
        while ((name = dir.read_name ()) != null) {
            var dash = name.index_of ("-");
            if (dash <= 0)
                continue;
            var status = read_trimmed (Path.build_filename ("/sys/class/drm", name, "status"));
            if (status != "connected")
                continue;
            var card = name.substring (0, dash);
            var card_vendor = read_trimmed (
                Path.build_filename ("/sys/class/drm", card, "device", "vendor")
            );
            if (card_vendor == null || card_vendor.length == 0)
                continue;
            var card_pci = pci_slot_name (card);
            if (any_vendor == null) {
                any_vendor = card_vendor;
                any_pci = card_pci;
            }
            var boot = read_trimmed (
                Path.build_filename ("/sys/class/drm", card, "device", "boot_vga")
            );
            if (boot == "1") {
                boot_vendor = card_vendor;
                boot_pci = card_pci;
            }
        }

        if (boot_vendor != null) {
            vendor = boot_vendor;
            pci = boot_pci;
            return true;
        }
        if (any_vendor != null) {
            vendor = any_vendor;
            pci = any_pci;
            return true;
        }
        return false;
    }

    private static string? pci_slot_name (string card) {
        try {
            string text;
            FileUtils.get_contents (
                Path.build_filename ("/sys/class/drm", card, "device", "uevent"),
                out text
            );
            foreach (var line in text.split ("\n")) {
                if (line.has_prefix ("PCI_SLOT_NAME="))
                    return line.substring ("PCI_SLOT_NAME=".length).strip ();
            }
        } catch (Error e) {
        }
        return null;
    }

    private static string? read_trimmed (string path) {
        try {
            string text;
            FileUtils.get_contents (path, out text);
            return text.strip ();
        } catch (Error e) {
            return null;
        }
    }

    private static string? first_existing_file (string[] paths) {
        foreach (var path in paths) {
            if (FileUtils.test (path, FileTest.IS_REGULAR))
                return path;
        }
        return null;
    }

    public static int64 sync_tick () {
        return get_monotonic_time ();
    }

    public static string sync_ms (int64 start) {
        return "%.0f ms".printf ((get_monotonic_time () - start) / 1000.0);
    }

    public static size_t system_memory_total_bytes () {
        string contents;
        try {
            FileUtils.get_contents ("/proc/meminfo", out contents);
        } catch (Error e) {
            return 8UL * 1024 * 1024 * 1024;
        }
        foreach (var line in contents.split ("\n")) {
            if (!line.has_prefix ("MemTotal:"))
                continue;
            var parts = line.split_set (" \t", 0);
            foreach (var part in parts) {
                if (part.length == 0 || part == "MemTotal:" || part.down () == "kb")
                    continue;
                var kb = uint64.parse (part);
                if (kb > 0)
                    return (size_t) (kb * 1024UL);
            }
        }
        return 8UL * 1024 * 1024 * 1024;
    }

    /* Soft cap for Letter header lists in RAM (~5% of machine RAM).
     * Process RSS is usually higher (Camel bodies, WebKit, GTK). */
    public static size_t message_cache_ceiling_bytes () {
        return system_memory_total_bytes () / 20;
    }

    /* Deep-sync / cache-fill soft RSS ceiling: min(2 GiB, 20% of RAM). */
    public static size_t process_rss_soft_ceiling_bytes () {
        var fifth = system_memory_total_bytes () / 5;
        var two_gib = 2UL * 1024UL * 1024UL * 1024UL;
        return fifth < two_gib ? fifth : two_gib;
    }

    public static size_t process_rss_bytes () {
        string contents;
        try {
            FileUtils.get_contents ("/proc/self/status", out contents);
        } catch (Error e) {
            return 0;
        }
        foreach (var line in contents.split ("\n")) {
            if (!line.has_prefix ("VmRSS:"))
                continue;
            var parts = line.split_set (" \t", 0);
            foreach (var part in parts) {
                if (part.length == 0 || part == "VmRSS:" || part.down () == "kb")
                    continue;
                var kb = uint64.parse (part);
                if (kb > 0)
                    return (size_t) (kb * 1024UL);
            }
        }
        return 0;
    }

    public static bool process_rss_above_soft_ceiling () {
        var rss = process_rss_bytes ();
        if (rss == 0)
            return false;
        return rss > process_rss_soft_ceiling_bytes ();
    }

    public static bool focus_is_text_input (Gtk.Window window) {
        var widget = window.get_focus ();
        while (widget != null) {
            if (widget is Gtk.TextView || widget is Gtk.Text || widget is Gtk.Editable)
                return true;
            widget = widget.get_parent ();
        }
        return false;
    }

    public static bool handle_mail_letter_shortcut (Gtk.Widget widget, uint keyval, Gdk.ModifierType state) {
        var window = widget.get_root () as Gtk.Window;
        if (window != null && focus_is_text_input (window))
            return false;

        var mods = state & Gtk.accelerator_get_default_mod_mask ();
        var key = Gdk.keyval_to_lower (keyval);
        string? action = null;
        if (key == Gdk.Key.a && mods == 0)
            action = "win.archive";
        else if (key == Gdk.Key.r && mods == 0)
            action = "win.reply";
        else if (key == Gdk.Key.r && mods == Gdk.ModifierType.SHIFT_MASK)
            action = "win.reply-all";
        else if (key == Gdk.Key.f && mods == 0)
            action = "win.forward";
        if (action == null)
            return false;

        widget.activate_action (action, null);
        return true;
    }

    public static bool handle_reader_zoom_shortcut (Gtk.Widget widget, uint keyval, Gdk.ModifierType state) {
        var mods = state & Gtk.accelerator_get_default_mod_mask ();
        if ((mods & Gdk.ModifierType.CONTROL_MASK) == 0)
            return false;
        if ((mods & (Gdk.ModifierType.ALT_MASK | Gdk.ModifierType.SUPER_MASK)) != 0)
            return false;

        var key = Gdk.keyval_to_lower (keyval);
        string? action = null;
        if (key == Gdk.Key.plus || key == Gdk.Key.equal || key == Gdk.Key.KP_Add)
            action = "win.zoom-in";
        else if (key == Gdk.Key.minus || key == Gdk.Key.KP_Subtract)
            action = "win.zoom-out";
        else if (key == Gdk.Key.@0 || key == Gdk.Key.KP_0)
            action = "win.zoom-reset";
        if (action == null)
            return false;

        widget.activate_action (action, null);
        return true;
    }

    public static void add_mail_letter_shortcuts (Gtk.Widget widget) {
        var keys = new Gtk.EventControllerKey ();
        keys.set_propagation_phase (Gtk.PropagationPhase.CAPTURE);
        keys.key_pressed.connect ((keyval, keycode, state) => {
            return handle_mail_letter_shortcut (widget, keyval, state)
                || handle_reader_zoom_shortcut (widget, keyval, state);
        });
        widget.add_controller (keys);
    }

    public static void open_online_accounts () {
        open_online_account (null);
    }

    public static void open_online_account (string? account_id) {
        if (open_online_accounts_panel ())
            return;

        /* One host shell picks the app that is really there: starting
         * flatpak-spawn always succeeds, so trying one command after the
         * other from here never reached the fallback. GNOME Settings only
         * runs in a GNOME session; elsewhere the standalone app comes first. */
        var settings = "command -v gnome-control-center >/dev/null 2>&1 && exec gnome-control-center online-accounts $1; ";
        var standalone = "command -v gnome-online-accounts-gtk >/dev/null 2>&1 && exec gnome-online-accounts-gtk; ";
        var script = (is_gnome_session () ? settings + standalone : standalone + settings) + "exit 127";
        string[] argv = {};
        if (running_in_flatpak ()) {
            argv += "flatpak-spawn";
            argv += "--host";
        }
        argv += "sh";
        argv += "-c";
        argv += script;
        argv += "sh";
        argv += account_id ?? "";
        try {
            Pid pid;
            Process.spawn_async (null, argv, null,
                SpawnFlags.SEARCH_PATH | SpawnFlags.DO_NOT_REAP_CHILD, null, out pid);
            ChildWatch.add (pid, (p, status) => {
                if (!Process.if_exited (status) || Process.exit_status (status) != 0)
                    warning ("Online Accounts did not open (wait status %d)", status);
                Process.close_pid (p);
            });
        } catch (Error e) {
            warning ("Could not open Online Accounts: %s", e.message);
        }
    }

    private static bool open_online_accounts_panel () {
        string[] bus_names = { "org.gnome.Settings", "org.gnome.ControlCenter" };
        foreach (unowned string bus_name in bus_names) {
            try {
                var path = "/" + bus_name.replace (".", "/");
                var proxy = new DBusProxy.for_bus_sync (
                    BusType.SESSION,
                    DBusProxyFlags.NONE,
                    null,
                    bus_name,
                    path,
                    "org.gtk.Actions",
                    null
                );
                var empty_av = new VariantBuilder (new VariantType ("av"));
                var panel = new Variant ("(sav)", "online-accounts", empty_av);
                var parameter = new VariantBuilder (new VariantType ("av"));
                parameter.add ("v", panel);
                var platform = new VariantBuilder (new VariantType ("a{sv}"));
                var args = new Variant.tuple ({
                    new Variant.string ("launch-panel"),
                    parameter.end (),
                    platform.end ()
                });
                proxy.call_sync ("Activate", args, DBusCallFlags.NONE, -1, null);
                return true;
            } catch (Error e) {
                debug ("Could not open Online Accounts via %s: %s", bus_name, e.message);
            }
        }
        return false;
    }

    public static void launch_desktop (string desktop_id) {
        var bus_name = desktop_id.has_suffix (".desktop")
            ? desktop_id[0:desktop_id.length - ".desktop".length]
            : desktop_id;
        if (activate_session_application (bus_name))
            return;

        var info = new DesktopAppInfo (desktop_id);
        if (info != null) {
            try {
                info.launch (null, null);
                return;
            } catch (Error e) {
                debug ("Could not launch %s via desktop file: %s", desktop_id, e.message);
            }
        }

        if (running_in_flatpak ()
            && spawn_host_or_local ({ "gtk-launch", desktop_id }))
            return;

        warning ("Desktop file %s is not installed", desktop_id);
    }

    private static bool activate_session_application (string bus_name) {
        try {
            var path = "/" + bus_name.replace (".", "/");
            var proxy = new DBusProxy.for_bus_sync (
                BusType.SESSION,
                DBusProxyFlags.NONE,
                null,
                bus_name,
                path,
                "org.freedesktop.Application",
                null
            );
            var platform = new VariantBuilder (new VariantType ("a{sv}"));
            proxy.call_sync (
                "Activate",
                new Variant.tuple ({ platform.end () }),
                DBusCallFlags.NONE,
                -1,
                null
            );
            return true;
        } catch (Error e) {
            debug ("Could not activate %s: %s", bus_name, e.message);
            return false;
        }
    }

    private static bool spawn_host_or_local (string[] cmd) {
        try {
            Process.spawn_async (null, cmd, null, SpawnFlags.SEARCH_PATH, null, null);
            return true;
        } catch (Error e) {
            debug ("Could not spawn %s: %s", cmd[0], e.message);
        }

        if (!running_in_flatpak ())
            return false;

        try {
            var argv = new GenericArray<string> ();
            argv.add ("flatpak-spawn");
            argv.add ("--host");
            foreach (unowned string part in cmd)
                argv.add (part);
            Process.spawn_async (
                null,
                argv.data,
                null,
                SpawnFlags.SEARCH_PATH,
                null,
                null
            );
            return true;
        } catch (Error e) {
            debug ("Could not spawn host %s: %s", cmd[0], e.message);
            return false;
        }
    }

    /* Attachment and image temp files live in the user cache, not /tmp.
     * In the Flatpak that is ~/.var/app/<id>/cache: the same path on the
     * host, so the Documents portal can export it for Sushi and a host
     * previewer can read it. The sandbox /tmp is private and neither can. */
    private const string TEMP_SUBDIR = "tmp";
    private const int64 TEMP_MAX_AGE_US = 24 * TimeSpan.HOUR;

    public static File temp_root () throws Error {
        var root = File.new_for_path (
            Path.build_filename (Environment.get_user_cache_dir (), "letter", TEMP_SUBDIR)
        );
        try {
            root.make_directory_with_parents ();
        } catch (IOError.EXISTS e) {
        }
        return root;
    }

    /* /tmp emptied itself on reboot; the cache does not. Drop temp dirs older
     * than a day — younger ones may still be open in another app. */
    public static void prune_temp_files () {
        new Thread<void*> ("letter-temp-prune", () => {
            var root = File.new_for_path (
                Path.build_filename (Environment.get_user_cache_dir (), "letter", TEMP_SUBDIR)
            );
            var cutoff = get_real_time () - TEMP_MAX_AGE_US;
            try {
                var children = root.enumerate_children (
                    FileAttribute.STANDARD_NAME + "," + FileAttribute.STANDARD_TYPE + ","
                        + FileAttribute.TIME_MODIFIED,
                    FileQueryInfoFlags.NOFOLLOW_SYMLINKS
                );
                FileInfo? info;
                while ((info = children.next_file ()) != null) {
                    var name = info.get_name ();
                    if (!name.has_prefix ("mail-attach-") && !name.has_prefix ("mail-image-"))
                        continue;
                    var modified = info.get_modification_date_time ();
                    if (modified == null || modified.to_unix () * TimeSpan.SECOND > cutoff)
                        continue;
                    delete_temp_tree (root.get_child (name));
                }
            } catch (Error e) {
                if (!(e is IOError.NOT_FOUND))
                    debug ("temp prune: %s", e.message);
            }
            return null;
        });
    }

    private static void delete_temp_tree (File dir) {
        try {
            var children = dir.enumerate_children (
                FileAttribute.STANDARD_NAME + "," + FileAttribute.STANDARD_TYPE,
                FileQueryInfoFlags.NOFOLLOW_SYMLINKS
            );
            FileInfo? info;
            while ((info = children.next_file ()) != null) {
                var child = dir.get_child (info.get_name ());
                if (info.get_file_type () == FileType.DIRECTORY)
                    delete_temp_tree (child);
                else
                    child.delete ();
            }
            dir.delete ();
        } catch (Error e) {
            debug ("temp prune %s: %s", dir.get_path (), e.message);
        }
    }

    public static File ensure_attachment_file (Attachment attachment) throws Error {
        if (attachment.file != null && attachment.file.query_exists ())
            return attachment.file;
        if (attachment.data == null || attachment.data.get_size () == 0) {
            throw new IOError.NOT_FOUND (
                _("The attachment “%s” is empty.").printf (attachment.filename)
            );
        }

        var dir = temp_root ().get_child (
            "mail-attach-%u".printf (Random.next_int ())
        );
        dir.make_directory ();
        var dest = dir.get_child (attachment.save_filename);
        write_attachment (attachment, dest);
        attachment.file = dest;
        return dest;
    }

    public static File download_folder () {
        var settings = new Settings (Config.APP_ID);
        var saved = settings.get_string ("last-download-folder");
        if (saved.length > 0) {
            var folder = saved.has_prefix ("/")
                ? File.new_for_path (saved)
                : File.new_for_uri (saved);
            if (folder.query_exists ())
                return folder;
        }

        var special = Environment.get_user_special_dir (UserDirectory.DOWNLOAD);
        if (special != null && special.length > 0) {
            var folder = File.new_for_path (special);
            if (folder.query_exists ())
                return folder;
        }

        return File.new_for_path (Environment.get_home_dir ());
    }

    public static void remember_download_folder (File file) {
        var folder = file.query_file_type (FileQueryInfoFlags.NONE, null) == FileType.DIRECTORY
            ? file
            : file.get_parent ();
        if (folder == null)
            return;
        var settings = new Settings (Config.APP_ID);
        settings.set_string ("last-download-folder", folder.get_uri ());
    }

    public static async void save_attachment (Attachment attachment, Gtk.Window? parent) throws Error {
        var dialog = new Gtk.FileDialog () {
            title = _("Save Attachment"),
            initial_name = attachment.save_filename,
            initial_folder = download_folder (),
        };
        var file = yield dialog.save (parent, null);
        write_attachment (attachment, file);
        remember_download_folder (file);
    }

    public static string eml_filename_for (string? subject) {
        var name = (subject ?? "").strip ();
        if (name.length == 0 || name == _("(No subject)"))
            name = _("Message");
        name = name.replace ("/", "-").replace ("\\", "-").replace (":", "-");
        name = name.replace ("\n", " ").replace ("\r", " ").replace ("\t", " ");
        while (name.contains ("  "))
            name = name.replace ("  ", " ");
        name = name.strip ();
        if (name.length > 120)
            name = name.substring (0, 120).strip ();
        if (name.length == 0)
            name = _("Message");
        if (!name.down ().has_suffix (".eml"))
            name += ".eml";
        return name;
    }

    public static async File? prompt_save_eml (Gtk.Window? parent, string? subject) throws Error {
        var dialog = new Gtk.FileDialog () {
            title = _("Save as EML"),
            initial_name = eml_filename_for (subject),
            initial_folder = download_folder (),
        };
        var filters = new ListStore (typeof (Gtk.FileFilter));
        var eml = new Gtk.FileFilter () {
            name = _("Email Message"),
        };
        eml.add_mime_type ("message/rfc822");
        eml.add_mime_type ("application/eml");
        eml.add_pattern ("*.eml");
        filters.append (eml);
        dialog.filters = filters;
        dialog.default_filter = eml;
        var file = yield dialog.save (parent, null);
        if (file == null)
            return null;
        remember_download_folder (file);
        return file;
    }

    public static async void save_attachments (GenericArray<Attachment> attachments, Gtk.Window? parent) throws Error {
        if (attachments.length == 1) {
            yield save_attachment (attachments[0], parent);
            return;
        }

        var dialog = new Gtk.FileDialog () {
            title = _("Save Attachments"),
            accept_label = _("Save"),
            initial_folder = download_folder (),
        };
        var folder = yield dialog.select_folder (parent, null);
        for (uint i = 0; i < attachments.length; i++)
            write_attachment (attachments[i], unique_in_folder (folder, attachments[i].save_filename));
        remember_download_folder (folder);
    }

    public static void write_attachment (Attachment attachment, File dest) throws Error {
        string? etag;
        if (attachment.data != null && attachment.data.get_size () > 0) {
            dest.replace_contents (
                attachment.data.get_data (),
                null,
                false,
                FileCreateFlags.REPLACE_DESTINATION,
                out etag
            );
            return;
        }

        var source = ensure_attachment_file (attachment);
        source.copy (dest, FileCopyFlags.OVERWRITE);
    }

    private static File unique_in_folder (File folder, string filename) {
        var name = Path.get_basename (filename);
        if (name.length == 0)
            name = "attachment";
        var dest = folder.get_child (name);
        if (!dest.query_exists ())
            return dest;

        var stem = name;
        var ext = "";
        var dot = name.last_index_of_char ('.');
        if (dot > 0) {
            stem = name.substring (0, dot);
            ext = name.substring (dot);
        }
        for (int n = 1; n < 10000; n++) {
            dest = folder.get_child ("%s (%d)%s".printf (stem, n, ext));
            if (!dest.query_exists ())
                return dest;
        }
        return folder.get_child ("%s-%u%s".printf (stem, Random.next_int (), ext));
    }

    public static async void open_or_preview_file (File file, Gtk.Window? parent, bool force_open) throws Error {
        if (!force_open && yield preview_with_sushi (file))
            return;

        var launcher = new Gtk.FileLauncher (file);
        yield launcher.launch (parent, null);
    }

    public static async void open_or_preview_image_uri (string uri, Gtk.Window? parent) throws Error {
        var file = yield file_from_image_uri (uri);
        yield open_or_preview_file (file, parent, false);
    }

    public static async void save_image_uri (string uri, Gtk.Window? parent) throws Error {
        var source = yield file_from_image_uri (uri);
        var dialog = new Gtk.FileDialog () {
            title = _("Save Image"),
            initial_name = source.get_basename (),
            initial_folder = download_folder (),
        };
        var filters = new ListStore (typeof (Gtk.FileFilter));
        var images = new Gtk.FileFilter () {
            name = _("Images"),
        };
        images.add_mime_type ("image/*");
        filters.append (images);
        dialog.filters = filters;
        dialog.default_filter = images;
        var file = yield dialog.save (parent, null);
        source.copy (file, FileCopyFlags.OVERWRITE);
        remember_download_folder (file);
    }

    public static async Attachment attachment_from_image_uri (string uri) throws Error {
        var file = yield file_from_image_uri (uri);
        uint8[] contents;
        string etag;
        yield file.load_contents_async (null, out contents, out etag);
        var mime = "image/png";
        var inline_image = InlineImagePages.lookup (uri);
        if (inline_image != null && inline_image.mime_type != null && inline_image.mime_type.length > 0)
            mime = inline_image.mime_type;
        else {
            bool uncertain;
            mime = ContentType.guess (file.get_basename (), contents, out uncertain);
            if (mime == null || mime.length == 0 || mime == "application/octet-stream")
                mime = "image/png";
        }
        return new Attachment () {
            filename = file.get_basename (),
            mime_type = mime,
            data = new Bytes.take (contents),
            file = file,
        };
    }

    public static async File file_from_image_uri (string uri) throws Error {
        if (uri.has_prefix ("data:"))
            return write_data_uri_image (uri);
        if (uri.has_prefix ("letterimg:"))
            return write_inline_image (uri);
        if (uri.has_prefix ("file:")) {
            var file = File.new_for_uri (uri);
            if (!file.query_exists ())
                throw new IOError.NOT_FOUND (_("The image could not be opened."));
            return file;
        }
        if (uri.has_prefix ("http://") || uri.has_prefix ("https://"))
            return yield download_image_uri (uri);
        throw new IOError.NOT_SUPPORTED (_("The image could not be opened."));
    }

    private static File write_inline_image (string uri) throws Error {
        var image = InlineImagePages.lookup (uri);
        if (image == null || image.data == null)
            throw new IOError.NOT_FOUND (_("The image could not be opened."));
        unowned uint8[] raw = image.data.get_data ();
        return write_temp_image (raw, image.mime_type);
    }

    private static File write_data_uri_image (string uri) throws Error {
        var comma = uri.index_of_char (',');
        if (comma < 5)
            throw new IOError.INVALID_DATA (_("The image could not be opened."));

        var meta = uri.substring (5, comma - 5);
        var payload = uri.substring (comma + 1);
        var mime = "image/png";
        var is_base64 = false;
        foreach (var part in meta.split (";")) {
            if (part == "base64")
                is_base64 = true;
            else if (part.contains ("/"))
                mime = part;
        }

        uint8[] bytes;
        if (is_base64)
            bytes = Base64.decode (payload);
        else {
            var decoded = Uri.unescape_string (payload.replace ("+", "%20")) ?? payload;
            bytes = decoded.data;
        }
        if (bytes.length == 0)
            throw new IOError.INVALID_DATA (_("The image could not be opened."));
        return write_temp_image (bytes, mime);
    }

    private static async File download_image_uri (string uri) throws Error {
        var source = File.new_for_uri (uri);
        var name = image_name_from_uri (uri, "image/jpeg");
        var dir = temp_root ().get_child (
            "mail-image-%u".printf (Random.next_int ())
        );
        dir.make_directory ();
        var dest = dir.get_child (name);
        yield source.copy_async (dest, FileCopyFlags.OVERWRITE, Priority.DEFAULT, null, null);
        return dest;
    }

    private static File write_temp_image (uint8[] bytes, string mime) throws Error {
        var dir = temp_root ().get_child (
            "mail-image-%u".printf (Random.next_int ())
        );
        dir.make_directory ();
        var dest = dir.get_child ("image%s".printf (image_extension (mime)));
        string? etag;
        dest.replace_contents (bytes, null, false, FileCreateFlags.REPLACE_DESTINATION, out etag);
        return dest;
    }

    private static string image_extension (string mime) {
        var type = mime.strip ().down ();
        if (type.has_prefix ("image/jpeg") || type.has_prefix ("image/jpg"))
            return ".jpg";
        if (type.has_prefix ("image/png"))
            return ".png";
        if (type.has_prefix ("image/gif"))
            return ".gif";
        if (type.has_prefix ("image/webp"))
            return ".webp";
        if (type.has_prefix ("image/svg"))
            return ".svg";
        if (type.has_prefix ("image/bmp"))
            return ".bmp";
        return ".img";
    }

    private static string image_name_from_uri (string uri, string mime) {
        try {
            var parsed = Uri.parse (uri, UriFlags.ENCODED);
            var path = parsed.get_path ();
            if (path != null && path.length > 1) {
                var base_name = Path.get_basename (path);
                if (base_name.length > 0 && base_name.contains ("."))
                    return base_name;
            }
        } catch (Error e) {
        }
        return "image%s".printf (image_extension (mime));
    }

    /* Flatpak Sushi (common on atomic distros) cannot see Letter’s cache.
     * Export a transient Documents-portal path and grant read to the
     * previewer, then ShowFile that URI. Host Sushi can read it too.
     * If the portal fails, fall back to the original file URI (#45). */
    private const string NAUTILUS_PREVIEWER_APP_ID = "org.gnome.NautilusPreviewer";
    private const uint DOCUMENTS_ADD_REUSE_EXISTING = 1;

    private static async bool preview_with_sushi (File file) {
        var uri = file.get_uri ();
        try {
            var exported = export_for_nautilus_previewer (file);
            if (exported != null)
                uri = exported.get_uri ();
        } catch (Error e) {
            debug ("Documents portal export for preview failed: %s", e.message);
        }

        try {
            var conn = yield Bus.get (BusType.SESSION, null);
            yield conn.call (
                "org.gnome.NautilusPreviewer",
                "/org/gnome/NautilusPreviewer",
                "org.gnome.NautilusPreviewer2",
                "ShowFile",
                new Variant ("(ssbs)", uri, "", false, ""),
                null,
                DBusCallFlags.NONE,
                8000,
                null
            );
            return true;
        } catch (Error e) {
            debug ("Sushi preview is unavailable: %s", e.message);
            return false;
        }
    }

    private static File? export_for_nautilus_previewer (File file) throws Error {
        var path = file.get_path ();
        if (path == null || path.length == 0)
            return null;

        var fd = Posix.open (path, Posix.O_RDONLY | Posix.O_CLOEXEC);
        if (fd < 0)
            throw new IOError.FAILED ("Could not open attachment for document portal");

        try {
            var fd_list = new UnixFDList ();
            var handle = fd_list.append (fd);
            var handles = new VariantBuilder (new VariantType ("ah"));
            handles.add ("h", handle);
            var parameters = new Variant.tuple ({
                handles.end (),
                new Variant.uint32 (DOCUMENTS_ADD_REUSE_EXISTING),
                new Variant.string (NAUTILUS_PREVIEWER_APP_ID),
                new Variant.strv ({ "read" }),
            });

            var conn = Bus.get_sync (BusType.SESSION, null);
            UnixFDList? out_fds;
            var reply = conn.call_with_unix_fd_list_sync (
                "org.freedesktop.portal.Documents",
                "/org/freedesktop/portal/documents",
                "org.freedesktop.portal.Documents",
                "AddFull",
                parameters,
                new VariantType ("(asa{sv})"),
                DBusCallFlags.NONE,
                10000,
                fd_list,
                out out_fds,
                null
            );

            string[] doc_ids = reply.get_child_value (0).dup_strv ();
            if (doc_ids.length == 0 || doc_ids[0] == null || doc_ids[0].length == 0)
                return null;

            var runtime = Environment.get_user_runtime_dir ();
            if (runtime == null || runtime.length == 0)
                runtime = "/run/user/%u".printf ((uint) Posix.getuid ());

            var basename = file.get_basename ();
            if (basename == null || basename.length == 0)
                basename = "attachment";
            return File.new_for_path (
                Path.build_filename (runtime, "doc", doc_ids[0], basename)
            );
        } finally {
            Posix.close (fd);
        }
    }

    public const string NOTIFICATION_SOUND_DEFAULT = "message-new-instant";

    private static GSound.Context? sound_context;

    public static bool notification_sound_is_file (string choice) {
        return choice.has_prefix ("/") || choice.has_prefix ("file:");
    }

    /* Letter's own reminder sound, shipped in the resources: GSound and the
     * desktop need a file, so it is written to the cache once. */
    public const string REMINDER_SOUND = "letter-reminder";

    private static string? bundled_sound (string name) {
        var path = Path.build_filename (Environment.get_user_cache_dir (), "letter", "sounds", name + ".oga");
        if (FileUtils.test (path, FileTest.IS_REGULAR))
            return path;
        try {
            var bytes = resources_lookup_data ("%s/sounds/%s.oga".printf (Config.RESOURCE_PATH, name), ResourceLookupFlags.NONE);
            DirUtils.create_with_parents (Path.get_dirname (path), 0700);
            FileUtils.set_data (path, bytes.get_data ());
            return path;
        } catch (Error e) {
            warning ("Sound “%s”: %s", name, e.message);
            return null;
        }
    }

    public static string? notification_sound_filename (string choice) {
        if (choice.length == 0 || choice == "none")
            return null;
        if (choice == REMINDER_SOUND)
            return bundled_sound (choice);
        if (choice.has_prefix ("/"))
            return FileUtils.test (choice, FileTest.IS_REGULAR) ? choice : null;
        if (choice.has_prefix ("file:")) {
            var file = File.new_for_uri (choice);
            var path = file.get_path ();
            if (path == null || !FileUtils.test (path, FileTest.IS_REGULAR))
                return null;
            return path;
        }
        return find_themed_sound (choice);
    }

    public static void play_notification_sound (string choice) {
        if (choice == "none")
            return;

        var ctx = ensure_sound_context ();
        if (ctx == null)
            return;

        var attrs = new HashTable<string, string> (str_hash, str_equal);
        attrs.set (GSound.Attribute.MEDIA_ROLE, "event");
        attrs.set (GSound.Attribute.EVENT_DESCRIPTION, "New mail");
        var path = notification_sound_filename (choice);
        if (path != null)
            attrs.set (GSound.Attribute.MEDIA_FILENAME, path);
        else
            attrs.set (
                GSound.Attribute.EVENT_ID,
                choice.length > 0 ? choice : NOTIFICATION_SOUND_DEFAULT
            );

        ctx.play_fullv.begin (attrs, null, (obj, res) => {
            try {
                ctx.play_fullv.end (res);
            } catch (Error e) {
                warning ("Could not play notification sound: %s", e.message);
            }
        });
    }

    private static GSound.Context? ensure_sound_context () {
        if (sound_context != null)
            return sound_context;

        try {
            var ctx = new GSound.Context ();
            ctx.open ();
            var attrs = new HashTable<string, string> (str_hash, str_equal);
            attrs.set (GSound.Attribute.APPLICATION_ID, Config.APP_ID);
            attrs.set (GSound.Attribute.APPLICATION_NAME, Utils.app_display_name ());
            ctx.set_attributesv (attrs);
            sound_context = ctx;
        } catch (Error e) {
            warning ("Could not init sound: %s", e.message);
            return null;
        }

        return sound_context;
    }

    private static string? find_themed_sound (string event_id) {
        var names = new GenericArray<string> ();
        names.add (event_id);
        var cursor = event_id;
        int dash;
        while ((dash = cursor.last_index_of_char ('-')) > 0) {
            cursor = cursor.substring (0, dash);
            names.add (cursor);
        }

        var themes = new GenericArray<string> ();
        var source = SettingsSchemaSource.get_default ();
        var schema = source != null ? source.lookup ("org.gnome.desktop.sound", true) : null;
        if (schema != null) {
            var desktop = new Settings ("org.gnome.desktop.sound");
            var theme = desktop.get_string ("theme-name");
            if (theme.length > 0 && theme != "freedesktop")
                themes.add (theme);
        }
        themes.add ("freedesktop");

        var roots = new GenericArray<string> ();
        roots.add (Path.build_filename (Environment.get_user_data_dir (), "sounds"));
        var system = Environment.get_system_data_dirs ();
        for (uint i = 0; i < system.length; i++)
            roots.add (Path.build_filename (system[i], "sounds"));

        string[] profiles = { "stereo", "posix", "" };
        string[] exts = { ".oga", ".ogg", ".wav" };
        for (uint n = 0; n < names.length; n++) {
            for (uint t = 0; t < themes.length; t++) {
                for (uint r = 0; r < roots.length; r++) {
                    for (uint p = 0; p < profiles.length; p++) {
                        for (uint e = 0; e < exts.length; e++) {
                            var path = profiles[p].length > 0
                                ? Path.build_filename (roots[r], themes[t], profiles[p], names[n] + exts[e])
                                : Path.build_filename (roots[r], themes[t], names[n] + exts[e]);
                            if (FileUtils.test (path, FileTest.IS_REGULAR))
                                return path;
                        }
                    }
                }
            }
        }

        return null;
    }

    public static bool running_in_flatpak () {
        var flatpak_id = Environment.get_variable ("FLATPAK_ID");
        return (flatpak_id != null && flatpak_id.length > 0)
            || FileUtils.test ("/.flatpak-info", FileTest.IS_REGULAR);
    }

    public static bool has_microsoft365_calendar_backend () {
        return eds_plugin_present (
            "calendar-backends",
            "libecalbackendmicrosoft365.so"
        );
    }

    public static bool has_microsoft365_mail_backend () {
        return eds_plugin_present (
            "camel-providers",
            "libcamelmicrosoft365.so"
        );
    }

    /* evolution-ews 3.58+ maps Graph flagStatus → Camel user tag "follow-up"
     * (I#314). Ubuntu 3.56 still ships a provider that never sets that tag, so
     * Letter bookmarks stay empty on a fresh host install even when Outlook
     * Flags exist. Flatpak bundles 3.58.3. Probe the camel provider binary for
     * the tag string the fixed update path embeds. */
    public static bool microsoft365_maps_outlook_followup () {
        foreach (unowned string root in eds_library_roots ()) {
            var path = Path.build_filename (
                root,
                "evolution-data-server",
                "camel-providers",
                "libcamelmicrosoft365.so"
            );
            if (!FileUtils.test (path, FileTest.IS_REGULAR))
                continue;
            if (file_contains_ascii (path, "follow-up"))
                return true;
        }
        return false;
    }

    private static bool file_contains_ascii (string path, string needle) {
        if (needle.length == 0)
            return false;
        uint8[] data;
        try {
            FileUtils.get_data (path, out data);
        } catch (Error e) {
            debug ("Could not read %s: %s", path, e.message);
            return false;
        }
        var n = needle.data;
        if (data.length < n.length)
            return false;
        var last = data.length - n.length;
        for (int i = 0; i <= last; i++) {
            bool match = true;
            for (int j = 0; j < n.length; j++) {
                if (data[i + j] != n[j]) {
                    match = false;
                    break;
                }
            }
            if (match)
                return true;
        }
        return false;
    }

    /* Host EDS loads Graph backends when evolution-ews is installed. Inside
     * Flatpak /usr is the runtime, so probe the host via flatpak-spawn. */
    private static bool eds_plugin_present (string kind, string filename) {
        foreach (unowned string root in eds_library_roots ()) {
            var path = Path.build_filename (root, "evolution-data-server", kind, filename);
            if (path_exists_here_or_on_host (path))
                return true;
        }
        return false;
    }

    private static string[] eds_library_roots () {
        return {
            "/app/lib",
            "/usr/lib",
            "/usr/lib64",
            "/usr/lib/x86_64-linux-gnu",
            "/usr/lib/aarch64-linux-gnu",
        };
    }

    private static bool path_exists_here_or_on_host (string path) {
        if (FileUtils.test (path, FileTest.EXISTS))
            return true;
        return running_in_flatpak () && host_path_exists (path);
    }

    private static bool host_path_exists (string path) {
        try {
            string[] argv = { "flatpak-spawn", "--host", "test", "-e", path };
            int status = 1;
            Process.spawn_sync (
                null,
                argv,
                null,
                SpawnFlags.SEARCH_PATH | SpawnFlags.STDOUT_TO_DEV_NULL | SpawnFlags.STDERR_TO_DEV_NULL,
                null,
                null,
                null,
                out status
            );
            return Process.if_exited (status) && Process.exit_status (status) == 0;
        } catch (Error e) {
            debug ("Could not probe host path %s: %s", path, e.message);
            return false;
        }
    }

    public static bool has_sushi_previewer () {
        if (session_bus_name_available ("org.gnome.NautilusPreviewer"))
            return true;
        if (running_in_flatpak ())
            return host_program_installed ("sushi");
        return program_installed ("sushi");
    }

    private static bool host_program_installed (string name) {
        try {
            string[] argv = { "flatpak-spawn", "--host", "sh", "-c", "command -v \"$1\" >/dev/null", "sh", name };
            int status = 1;
            Process.spawn_sync (
                null,
                argv,
                null,
                SpawnFlags.SEARCH_PATH | SpawnFlags.STDOUT_TO_DEV_NULL | SpawnFlags.STDERR_TO_DEV_NULL,
                null,
                null,
                null,
                out status
            );
            return Process.if_exited (status) && Process.exit_status (status) == 0;
        } catch (Error e) {
            debug ("Could not probe host program %s: %s", name, e.message);
            return false;
        }
    }

    public static bool session_bus_name_available (string name) {
        try {
            var conn = Bus.get_sync (BusType.SESSION, null);
            var owned = conn.call_sync (
                "org.freedesktop.DBus",
                "/org/freedesktop/DBus",
                "org.freedesktop.DBus",
                "NameHasOwner",
                new Variant ("(s)", name),
                new VariantType ("(b)"),
                DBusCallFlags.NONE,
                -1,
                null
            );
            bool has_owner = owned.get_child_value (0).get_boolean ();
            if (has_owner)
                return true;

            var listed = conn.call_sync (
                "org.freedesktop.DBus",
                "/org/freedesktop/DBus",
                "org.freedesktop.DBus",
                "ListActivatableNames",
                null,
                new VariantType ("(as)"),
                DBusCallFlags.NONE,
                -1,
                null
            );
            var names = listed.get_child_value (0).get_strv ();
            foreach (unowned string entry in names) {
                if (entry == name)
                    return true;
            }
        } catch (Error e) {
            debug ("Could not query session bus for %s: %s", name, e.message);
        }
        return false;
    }

    public static GenericArray<string> spell_language_codes () {
        var languages = new GenericArray<string> ();
        var seen = new HashTable<string, uint8> (str_hash, str_equal);
        unowned string[] names = Intl.get_language_names ();
        foreach (unowned string name in names)
            add_spell_language (languages, seen, name);
        if (languages.length == 0)
            languages.add ("en_US");
        return languages;
    }

    private static void add_spell_language (
        GenericArray<string> languages,
        HashTable<string, uint8> seen,
        string locale
    ) {
        if (locale.length == 0 || locale == "C" || locale == "POSIX")
            return;

        var cleaned = locale;
        var dot = cleaned.index_of_char ('.');
        if (dot >= 0)
            cleaned = cleaned.substring (0, dot);
        var at = cleaned.index_of_char ('@');
        if (at >= 0)
            cleaned = cleaned.substring (0, at);
        if (cleaned.length == 0)
            return;

        if (!seen.contains (cleaned)) {
            seen.set (cleaned, 1);
            languages.add (cleaned);
        }

        var underscore = cleaned.index_of_char ('_');
        if (underscore <= 0)
            return;
        var lang = cleaned.substring (0, underscore);
        if (seen.contains (lang))
            return;
        seen.set (lang, 1);
        languages.add (lang);
    }

    public static bool hunspell_dictionaries_present () {
        return hunspell_dictionaries_present_for (spell_language_codes ());
    }

    public static bool hunspell_dictionaries_present_for (GenericArray<string> languages) {
        string[] roots = {
            "/usr/share/hunspell",
            "/usr/share/myspell",
            "/usr/share/myspell/dicts"
        };
        for (uint i = 0; i < languages.length; i++) {
            var code = languages[i].replace ("-", "_");
            foreach (unowned string root in roots) {
                var path = Path.build_filename (root, code + ".dic");
                if (FileUtils.test (path, FileTest.IS_REGULAR))
                    return true;
                if (running_in_flatpak () && host_path_exists (path))
                    return true;
            }
        }
        return false;
    }

    public static void learn_enchant_word (string word, string[] languages) {
        var cleaned = word.strip ();
        if (cleaned.length == 0)
            return;

        var dir = Path.build_filename (Environment.get_user_config_dir (), "enchant");
        DirUtils.create_with_parents (dir, 0755);
        var written = new GenericSet<string> (str_hash, str_equal);
        foreach (var lang in languages) {
            var code = lang.replace ("-", "_");
            if (code.length == 0 || written.contains (code))
                continue;
            written.add (code);
            append_enchant_word (Path.build_filename (dir, code + ".dic"), cleaned);
        }
    }

    private static void append_enchant_word (string path, string word) {
        string existing = "";
        try {
            FileUtils.get_contents (path, out existing);
        } catch (Error e) {
            existing = "";
        }
        if (wordlist_contains (existing, word))
            return;

        try {
            var file = File.new_for_path (path);
            var stream = file.append_to (FileCreateFlags.NONE);
            if (existing.length > 0 && !existing.has_suffix ("\n"))
                stream.write ("\n".data);
            stream.write ((word + "\n").data);
            stream.close ();
        } catch (Error e) {
            warning ("Could not update spell dictionary: %s", e.message);
        }
    }

    private static bool wordlist_contains (string existing, string word) {
        if (existing.length == 0)
            return false;
        var padded = "\n" + existing.strip () + "\n";
        return padded.contains ("\n" + word + "\n");
    }

    public static bool program_installed (string name) {
        return Environment.find_program_in_path (name) != null;
    }

    public static bool shared_library_loadable (string name) {
        return Module.open (name, ModuleFlags.LAZY) != null;
    }

    /** True when the current session reports itself as GNOME (or GNOME Classic). */
    public static bool is_gnome_session () {
        string[] keys = {
            "XDG_CURRENT_DESKTOP",
            "XDG_SESSION_DESKTOP",
            "DESKTOP_SESSION",
            "GDMSESSION",
        };
        foreach (unowned string key in keys) {
            var value = Environment.get_variable (key);
            if (value == null || value.length == 0)
                continue;
            var upper = value.up ();
            if (upper.contains ("GNOME"))
                return true;
        }
        return false;
    }

    /**
     * True when the host session can actually provide Online Accounts.
     * Flatpak ships libgoa inside the sandbox — that alone must not count,
     * or KDE / non-GNOME hosts would show a dead GOA toggle.
     */
    public static bool has_gnome_online_accounts () {
        if (session_bus_name_available ("org.gnome.OnlineAccounts"))
            return true;
        var flatpak_id = Environment.get_variable ("FLATPAK_ID");
        if (flatpak_id != null && flatpak_id.length > 0)
            return false;
        return shared_library_loadable ("libgoa-1.0.so.0")
            || shared_library_loadable ("libgoa-1.0.so")
            || FileUtils.test (
                "/usr/share/glib-2.0/schemas/org.gnome.online-accounts.gschema.xml",
                FileTest.EXISTS
            );
    }

    /** Host EDS registry reachable on the session bus (running or activatable).
     *  Unlike has_evolution_data_server(), this is not fooled by the client
     *  libraries bundled in the Flatpak. */
    public static bool has_host_eds_registry () {
        return session_bus_name_available ("org.gnome.evolution.dataserver.Sources5");
    }

    public static bool has_evolution_data_server () {
        return shared_library_loadable ("libedataserver-1.2.so.27")
            || shared_library_loadable ("libedataserver-1.2.so.26")
            || shared_library_loadable ("libedataserver-1.2.so")
            || FileUtils.test ("/usr/lib/evolution-data-server", FileTest.IS_DIR)
            || FileUtils.test ("/usr/lib64/evolution-data-server", FileTest.IS_DIR);
    }

    public static string display_address (string? from) {
        if (from == null || from.length == 0)
            return _("Unknown sender");

        var lt = from.index_of_char ('<');
        if (lt > 0) {
            var name = sanitize_recipient_text (from.substring (0, lt));
            if (name.length > 0)
                return name;
        }

        var cleaned = sanitize_recipient_text (from);
        return cleaned.length > 0 ? cleaned : from.strip ();
    }

    public static string display_address_list (string? raw) {
        if (raw == null || raw.strip ().length == 0)
            return "";

        var recipients = parse_recipient_list (raw);
        if (recipients.length == 0)
            return display_address (raw);

        var builder = new StringBuilder (recipients[0].chip_label);
        for (uint i = 1; i < recipients.length; i++) {
            builder.append (", ");
            builder.append (recipients[i].chip_label);
        }
        return builder.str;
    }

    public static string? email_from_header (string? value) {
        if (value == null || value.length == 0)
            return null;

        var text = value.strip ();
        var lt = text.index_of_char ('<');
        var gt = text.last_index_of_char ('>');
        if (lt >= 0 && gt > lt)
            text = text.substring (lt + 1, gt - lt - 1).strip ();

        if (!text.contains ("@"))
            return null;

        return text.down ();
    }

    public static string format_message_datetime (int64 unix_time) {
        if (unix_time <= 0)
            return "";

        return new DateTime.from_unix_local (unix_time).format ("%d %b %Y · %H:%M");
    }

    public static GenericArray<Recipient> recipients_from_address (Camel.InternetAddress? address) {
        var result = new GenericArray<Recipient> ();
        if (address == null)
            return result;

        for (int i = 0; i < address.length (); i++) {
            string? name;
            string? email;
            if (!address.get (i, out name, out email))
                continue;

            var addr = sanitize_recipient_text (email);
            var display = sanitize_recipient_text (name);
            if (addr.length == 0)
                addr = display;
            if (addr.length == 0 && display.length == 0)
                continue;

            if (addr.has_prefix ("mailto:"))
                addr = addr.substring (7).strip ();
            if (addr.has_prefix ("<") && addr.has_suffix (">") && addr.length > 2)
                addr = addr.substring (1, addr.length - 2).strip ();

            /* Older Letter builds could glue bare emails into the display name
             * before <addr> when quoting commas. Expand those back out.
             * Only recurse when Camel actually splits into multiple addresses —
             * semicolon lists often decode to one entry whose name still looks
             * “merged”, which would recurse forever (Sent header crash). */
            if (looks_like_merged_address_name (display)) {
                var rebuilt = addr.length > 0 && display.down () != addr.down ()
                    ? "%s <%s>".printf (display, addr)
                    : display;
                var parsed = internet_address_from_header_raw (rebuilt);
                if (parsed.length () > 1) {
                    var expanded = recipients_from_address (parsed);
                    for (uint e = 0; e < expanded.length; e++)
                        result.add (expanded[e]);
                    continue;
                }
            }

            result.add (new Recipient () {
                name = display,
                email = addr,
            });
        }

        return result;
    }

    private static bool looks_like_merged_address_name (string display) {
        if (!display.contains ("@"))
            return false;
        return display.contains (",") || display.contains (";");
    }

    /* Vala’s string.replace() builds a GRegex on every call and aborts via
     * assert_not_reached() on RegexError — including invalid UTF-8 in mail
     * previews/headers and awkward MIME cid/data-uri pairs. */
    public static string replace_literal (string text, string old, string replacement) {
        if (old.length == 0 || old == replacement)
            return text;
        int index = text.index_of (old);
        if (index < 0)
            return text;
        /* Pointer slices: substring () measures the string from its start
         * each time, which made big bodies quadratic (seconds per MB). */
        var length = text.length;
        var step = old.length;
        var builder = new StringBuilder.sized (length);
        char* base_ptr = (char*) text;
        int start = 0;
        while (index >= 0) {
            builder.append_len ((string) (base_ptr + start), index - start);
            builder.append (replacement);
            start = index + step;
            index = text.index_of (old, start);
        }
        builder.append_len ((string) (base_ptr + start), length - start);
        return builder.str;
    }

    public static string sanitize_recipient_text (string? raw) {
        if (raw == null || raw.length == 0)
            return "";

        var text = replace_literal (replace_literal (raw, "\\\"", "\""), "\\'", "'");
        text = replace_literal (replace_literal (replace_literal (text, "&quot;", "\""), "&#39;", "'"), "&apos;", "'");
        text = replace_literal (replace_literal (text, "\u200b", ""), "\u00a0", " ");
        text = text.strip ();

        while (text.length > 0) {
            var next = unwrap_matching_quotes (text);
            if (next == text)
                break;
            text = next.strip ();
        }

        while (text.length > 0 && is_wrapping_quote (text.get_char (0))) {
            int next = text.index_of_nth_char (1);
            text = (next < 0 || next >= text.length) ? "" : text.substring (next).strip ();
        }

        while (text.length > 0) {
            int last = text.index_of_nth_char (text.char_count () - 1);
            unichar c = text.get_char (last);
            if (c == '"' || c == '`' || c == 0x201C || c == 0x201D || c == 0x00AB || c == 0x00BB) {
                text = text.substring (0, last).strip ();
                continue;
            }
            break;
        }

        while (text.has_suffix (",") || text.has_suffix (";"))
            text = text.substring (0, text.length - 1).strip ();

        return collapse_spaces (text);
    }

    /* List/snippet length. Hard cap lives here so every caller (Camel summary,
     * disk header cache, MIME body, outbox) stays bounded — see #49. */
    public const int MESSAGE_PREVIEW_MAX_BYTES = 280;
    /* Head kept before regex / collapse when the input is already absurd. */
    public const int MESSAGE_PREVIEW_INPUT_MAX_BYTES = 2048;

    /* Camel (and HTML→text) often put image alt text or filenames in the
     * folder-summary preview: "[image: Google]", "[Firma.png]". Those clutter
     * the message list and are useless when the body is mostly pictures. */
    public static string? sanitize_message_preview (string? raw) {
        if (raw == null || raw.length == 0)
            return null;

        /* Bound before any copy/regex: a corrupt on-disk preview can be
         * hundreds of MiB (invalid UTF-8 amplified by collapse_spaces). */
        string input = raw;
        if (input.length > MESSAGE_PREVIEW_INPUT_MAX_BYTES)
            input = input.substring (0, MESSAGE_PREVIEW_INPUT_MAX_BYTES);

        /* Never use string.replace() here: Camel previews can be invalid UTF-8
         * and Vala’s GRegex-backed replace aborts the process on RegexError. */
        var text = replace_literal (replace_literal (replace_literal (input, "\r\n", "\n"), "\r", "\n"), "\n", " ").strip ();
        try {
            var image_re = new Regex ("\\[\\s*image\\s*:[^\\]]*\\]", RegexCompileFlags.CASELESS);
            text = image_re.replace (text, text.length, 0, "");
            var cid_re = new Regex ("\\[\\s*cid:[^\\]]*\\]", RegexCompileFlags.CASELESS);
            text = cid_re.replace (text, text.length, 0, "");
            var file_re = new Regex (
                "\\[[^\\]]+\\.(?:png|jpe?g|gif|webp|svg|bmp|tiff?|ico)\\s*\\]",
                RegexCompileFlags.CASELESS
            );
            text = file_re.replace (text, text.length, 0, "");
            var angle_re = new Regex (
                "<[^<>]+\\.(?:png|jpe?g|gif|webp|svg|bmp|tiff?|ico)\\s*>",
                RegexCompileFlags.CASELESS
            );
            text = angle_re.replace (text, text.length, 0, "");
        } catch (Error e) {
            /* Invalid UTF-8 or odd brackets: keep the newline-collapsed text. */
        }

        text = collapse_spaces (text).strip ();
        if (text.length == 0)
            return null;
        if (text.length > MESSAGE_PREVIEW_MAX_BYTES)
            text = text.substring (0, MESSAGE_PREVIEW_MAX_BYTES).strip ();
        if (text.length == 0)
            return null;

        /* After stripping images, only a signature separator may remain. */
        if (text.has_prefix ("--")) {
            var after = text.substring (2).strip ();
            if (after.length == 0)
                return null;
            bool looks_like_prose = after.contains (".")
                || after.contains ("!")
                || after.contains ("?")
                || after.contains (":")
                || after.length > 72;
            if (!looks_like_prose)
                return null;
        }

        return text;
    }

    /* True when a list snippet is words, not the symbol soup left by decoding
     * a plain-text sentence as base64. Short sign-offs (“SO”) still pass. */
    public static bool preview_is_human_text (string? raw) {
        if (raw == null)
            return false;
        var text = raw.strip ();
        if (text.length == 0 || !text.validate ())
            return false;

        int n = 0;
        int letters = 0;
        int word = 0;
        int longest_word = 0;
        int seen = 0;
        int i = 0;
        while (i < text.length && seen < 180) {
            unichar c = 0;
            if (!text.get_next_char (ref i, out c))
                break;
            seen++;
            if (c.isspace ()) {
                if (word > longest_word)
                    longest_word = word;
                word = 0;
                continue;
            }
            n++;
            if (c.isalnum ()) {
                letters++;
                word++;
            } else {
                if (word > longest_word)
                    longest_word = word;
                word = 0;
            }
        }
        if (word > longest_word)
            longest_word = word;
        if (n == 0)
            return false;
        if (longest_word >= 4 && letters * 2 >= n)
            return true;
        return n <= 12 && letters >= 2 && letters * 2 >= n;
    }

    private static string unwrap_matching_quotes (string text) {
        if (text.char_count () < 2)
            return text;

        unichar first = text.get_char (0);
        int last = text.index_of_nth_char (text.char_count () - 1);
        unichar end = text.get_char (last);
        if (!is_wrapping_quote (first) || !is_wrapping_quote (end))
            return text;

        int inner = text.index_of_nth_char (1);
        return text.substring (inner, last - inner);
    }

    private static bool is_wrapping_quote (unichar c) {
        return c == '"'
            || c == '\''
            || c == '`'
            || c == 0x2018
            || c == 0x2019
            || c == 0x201C
            || c == 0x201D
            || c == 0x00AB
            || c == 0x00BB;
    }

    private static string collapse_spaces (string text) {
        var builder = new StringBuilder ();
        bool space = false;
        int index = 0;
        unichar c;
        while (text.get_next_char (ref index, out c)) {
            /* Invalid UTF-8 yields (unichar)-1 / -2. append_unichar (-1) writes
             * six invalid bytes (FF BF ×5), which the next sanitize pass then
             * expands ×6 again — that is how header-list previews grew to
             * hundreds of MiB and OOM'd startup (#49). Drop them. */
            if (c == (unichar) (-1) || c == (unichar) (-2) || !c.validate ())
                continue;
            if (c.isspace ()) {
                space = builder.len > 0;
                continue;
            }
            if (space)
                builder.append_c (' ');
            space = false;
            builder.append_unichar (c);
        }

        return builder.str;
    }

    public static string format_internet_address (Camel.InternetAddress? address) {
        if (address == null || address.length () == 0)
            return "";

        return address.format () ?? "";
    }

    public static string? address_email (Camel.InternetAddress? address) {
        if (address == null || address.length () == 0)
            return null;

        string? name;
        string? email;
        if (!address.get (0, out name, out email))
            return null;

        if (email == null || email.strip ().length == 0)
            return null;

        return email.strip ().down ();
    }

    public static void append_search_part (StringBuilder haystack, string? value) {
        if (value == null || value.length == 0)
            return;
        if (haystack.len > 0)
            haystack.append_c (' ');
        haystack.append (value.casefold ());
    }

    public static GenericArray<string> search_tokens (string query) {
        var tokens = new GenericArray<string> ();
        int i = 0;
        unichar c;
        while (i < query.length) {
            var next = i;
            query.get_next_char (ref next, out c);
            if (c.isspace ()) {
                i = next;
                continue;
            }
            if (c == '"') {
                i = next;
                var inner = new StringBuilder ();
                while (i < query.length) {
                    next = i;
                    query.get_next_char (ref next, out c);
                    if (c == '"') {
                        i = next;
                        break;
                    }
                    inner.append_unichar (c);
                    i = next;
                }
                var token = inner.str.strip ();
                if (token.length > 0)
                    tokens.add (token);
                continue;
            }

            var word = new StringBuilder ();
            while (i < query.length) {
                next = i;
                query.get_next_char (ref next, out c);
                if (c.isspace ())
                    break;
                word.append_unichar (c);
                i = next;
            }
            if (word.len > 0)
                tokens.add (word.str);
        }
        return tokens;
    }

    public static Pango.AttrList? search_highlight_attrs (string text, GenericArray<string>? tokens) {
        if (tokens == null || tokens.length == 0 || text.length == 0)
            return null;

        var order = new uint[tokens.length];
        for (uint i = 0; i < tokens.length; i++)
            order[i] = i;
        for (uint i = 1; i < order.length; i++) {
            var item = order[i];
            uint j = i;
            while (j > 0 && tokens[order[j - 1]].length < tokens[item].length) {
                order[j] = order[j - 1];
                j--;
            }
            order[j] = item;
        }

        var occupied = new bool[text.length];
        var attrs = new Pango.AttrList ();
        bool any = false;
        for (uint t = 0; t < order.length; t++) {
            var token = tokens[order[t]];
            if (token.length == 0)
                continue;
            int i = 0;
            while (i < text.length) {
                int end;
                if (!search_token_at (text, i, token, out end)) {
                    unichar c;
                    text.get_next_char (ref i, out c);
                    continue;
                }

                bool overlap = false;
                for (int b = i; b < end; b++) {
                    if (occupied[b]) {
                        overlap = true;
                        break;
                    }
                }
                if (!overlap) {
                    for (int b = i; b < end; b++)
                        occupied[b] = true;
                    var bg = Pango.attr_background_new (0xf5 * 257, 0xc2 * 257, 0x11 * 257);
                    bg.start_index = i;
                    bg.end_index = end;
                    attrs.insert ((owned) bg);
                    var fg = Pango.attr_foreground_new (0x1c * 257, 0x1c * 257, 0x1c * 257);
                    fg.start_index = i;
                    fg.end_index = end;
                    attrs.insert ((owned) fg);
                    any = true;
                }
                i = end;
            }
        }

        return any ? attrs : null;
    }

    private static bool search_token_at (string text, int start, string folded_token, out int end) {
        end = start;
        int ti = 0;
        int i = start;
        unichar c;
        unichar tc;
        if (folded_token.length == 0)
            return false;
        while (ti < folded_token.length) {
            if (i >= text.length)
                return false;
            int next = i;
            int tnext = ti;
            text.get_next_char (ref next, out c);
            folded_token.get_next_char (ref tnext, out tc);
            if (c.tolower () != tc)
                return false;
            i = next;
            ti = tnext;
        }
        end = i;
        return true;
    }

    public static string? normalize_email (string? email) {
        if (email == null)
            return null;

        var needle = email.strip ().down ();
        if (needle.length == 0 || !needle.contains ("@"))
            return null;
        return needle;
    }

    public static bool emails_equal (string? a, string? b) {
        var left = normalize_email (a);
        var right = normalize_email (b);
        return left != null && left == right;
    }

    public static string? email_domain (string? email) {
        var needle = normalize_email (email);
        if (needle == null)
            return null;

        var at = needle.last_index_of_char ('@');
        if (at < 0 || at + 1 >= needle.length)
            return null;
        return needle.substring (at + 1);
    }

    public static bool mailbox_uses_org_trust (Account? account) {
        return account != null
            && (account.kind == AccountKind.MICROSOFT || account.kind == AccountKind.EXCHANGE);
    }

    public static bool is_mailbox_sender (string? email, Account? account, Identity? identity) {
        if (emails_equal (email, account != null ? account.email : null))
            return true;
        if (identity == null)
            return false;
        if (emails_equal (email, identity.address))
            return true;
        if (identity.aliases == null)
            return false;
        foreach (var alias in identity.aliases) {
            if (emails_equal (email, alias))
                return true;
        }
        return false;
    }

    public static bool is_organization_sender (string? email, Account? account, Identity? identity) {
        if (!mailbox_uses_org_trust (account))
            return false;

        var domain = email_domain (email);
        if (domain == null || is_consumer_mail_domain (domain))
            return false;

        if (matches_org_domain (domain, account != null ? account.email : null))
            return true;
        if (identity == null)
            return false;
        if (matches_org_domain (domain, identity.address))
            return true;
        if (identity.aliases == null)
            return false;
        foreach (var alias in identity.aliases) {
            if (matches_org_domain (domain, alias))
                return true;
        }
        return false;
    }

    public static bool remote_content_allowed (
        Settings settings,
        string? email,
        Account? account,
        Identity? identity,
        bool outgoing
    ) {
        if (outgoing || is_mailbox_sender (email, account, identity))
            return true;
        if (is_trusted_sender (settings, email))
            return true;
        return is_organization_sender (email, account, identity);
    }

    private static bool matches_org_domain (string domain, string? mailbox_email) {
        var mine = email_domain (mailbox_email);
        return mine != null && mine == domain && !is_consumer_mail_domain (mine);
    }

    private static bool is_consumer_mail_domain (string domain) {
        switch (domain) {
            case "outlook.com":
            case "hotmail.com":
            case "live.com":
            case "msn.com":
            case "outlook.it":
            case "hotmail.it":
            case "live.it":
                return true;
            default:
                return false;
        }
    }

    public static bool html_has_remote_images (string html) {
        var down = html.down ();
        return down.contains ("src=\"http://")
            || down.contains ("src=\"https://")
            || down.contains ("src='http://")
            || down.contains ("src='https://")
            || down.contains ("src=http://")
            || down.contains ("src=https://")
            || down.contains ("url(http://")
            || down.contains ("url(https://")
            || down.contains ("url(\"http")
            || down.contains ("url('http");
    }

    private const string URL_WITHOUT_QUERY_OR_POLICY_SEPARATORS = "https?://[^\"'\\s>?#;,]+";

    /* Keeps mail HTML off the network unless remote content is allowed.
     * Inline letterimg: images always load. */
    public static string content_policy_meta (bool allow_remote, string[] own_images = {}) {
        var remote = allow_remote ? " *" : "";
        var images = "letterimg: data: blob:" + remote;
        foreach (var image in own_images)
            images += " " + image;
        string[] directives = {
            "default-src 'none'",
            "img-src " + images,
            "style-src 'unsafe-inline'" + remote,
            "font-src data:" + remote,
            "media-src data: blob:" + remote,
            "connect-src data: blob:",
            "form-action 'none'",
            "base-uri 'none'",
        };
        return "<meta http-equiv=\"Content-Security-Policy\" content=\"%s\">".printf (
            string.joinv ("; ", directives)
        );
    }

    /* The quoted message follows the reader's trust rule. The user's own
     * signature images always load. */
    public static string compose_content_policy_meta (
        Settings settings,
        MessageContent? quoted,
        Account? account,
        Identity? identity,
        string own_signatures_html
    ) {
        if (quoted == null || quoted_sender_trusted (settings, quoted, account, identity))
            return content_policy_meta (true);

        return content_policy_meta (false, html_remote_image_sources (own_signatures_html));
    }

    /* Mail may have no <head>. Right after the doctype the policy still lands
     * in the head and the page keeps standards mode. */
    public static string insert_after_doctype (string html, string insert) {
        var doctype_end = 0;
        if (html.chug ().down ().has_prefix ("<!doctype"))
            doctype_end = html.index_of (">") + 1;
        return html.substring (0, doctype_end) + insert + html.substring (doctype_end);
    }

    private static bool quoted_sender_trusted (
        Settings settings,
        MessageContent quoted,
        Account? account,
        Identity? identity
    ) {
        var sender = quoted.from_email ?? email_from_header (quoted.from);
        return remote_content_allowed (settings, sender, account, identity, false);
    }

    public static string[] html_remote_image_sources (string html) {
        string[] sources = {};
        try {
            var img_src = new Regex (
                "<img\\b[^>]*?\\bsrc\\s*=\\s*[\"']?(" + URL_WITHOUT_QUERY_OR_POLICY_SEPARATORS + ")",
                RegexCompileFlags.CASELESS
            );
            MatchInfo match;
            for (img_src.match (html, 0, out match); match.matches (); match.next ())
                sources += match.fetch (1);
        } catch (Error e) {
        }

        return sources;
    }

    public static bool is_trusted_sender (Settings settings, string? email) {
        var needle = normalize_email (email);
        if (needle == null)
            return false;

        var trusted = settings.get_strv ("trusted-senders");
        foreach (var item in trusted) {
            if (normalize_email (item) == needle)
                return true;
        }

        return false;
    }

    public static void trust_sender (Settings settings, string email) {
        var needle = normalize_email (email);
        if (needle == null || is_trusted_sender (settings, needle))
            return;

        string[] next = {};
        foreach (var item in settings.get_strv ("trusted-senders"))
            next += item;
        next += needle;
        settings.set_strv ("trusted-senders", next);
    }

    public static string format_recipient (Recipient recipient) {
        var listed = new GenericArray<Recipient> ();
        listed.add (recipient);
        return format_recipient_list (listed);
    }

    public static string format_mailbox (string? name, string? email) {
        return format_recipient (new Recipient () {
            name = name ?? "",
            email = email ?? "",
        });
    }

    public static void reply_all_addresses (
        MessageContent content,
        string? self_email,
        out string to,
        out string? cc
    ) {
        var skip = new GenericSet<string> (str_hash, str_equal);
        if (self_email != null && self_email.strip ().length > 0)
            skip.add (self_email.strip ().down ());

        var seen = new GenericSet<string> (str_hash, str_equal);
        var to_parts = new GenericArray<string> ();
        add_address_part (to_parts, seen, skip, content.from_email, content.from);
        append_recipient_parts (to_parts, seen, skip, content.to_recipients);

        var cc_parts = new GenericArray<string> ();
        append_recipient_parts (cc_parts, seen, skip, content.cc_recipients);

        to = join_address_parts (to_parts);
        cc = cc_parts.length > 0 ? join_address_parts (cc_parts) : null;
    }

    public static void resend_addresses (
        MessageContent content,
        out string to,
        out string? cc,
        out string? bcc
    ) {
        to = nonempty_recipient_text (content.to_recipients, content.to) ?? "";
        cc = nonempty_recipient_text (content.cc_recipients, content.cc);
        bcc = nonempty_recipient_text (content.bcc_recipients, content.bcc);
    }

    private static string? nonempty_recipient_text (GenericArray<Recipient>? recipients, string? fallback) {
        if (recipients != null && recipients.length > 0) {
            var listed = format_recipient_list (recipients);
            if (listed.strip ().length > 0)
                return listed;
        }
        if (fallback == null)
            return null;
        var stripped = fallback.strip ();
        return stripped.length > 0 ? stripped : null;
    }

    private static void add_address_part (
        GenericArray<string> parts,
        GenericSet<string> seen,
        GenericSet<string> skip,
        string? email_raw,
        string? display
    ) {
        var email = sanitize_recipient_text (email_raw);
        if (email.length == 0)
            email = email_from_header (display) ?? "";
        email = email.strip ().down ();
        if (email.length == 0 || skip.contains (email) || seen.contains (email))
            return;

        seen.add (email);
        var name = display_address (display);
        if (name.length == 0 || name == _("Unknown sender") || name.down () == email)
            parts.add (email);
        else
            parts.add (format_mailbox (name, email));
    }

    private static void append_recipient_parts (
        GenericArray<string> parts,
        GenericSet<string> seen,
        GenericSet<string> skip,
        GenericArray<Recipient>? recipients
    ) {
        if (recipients == null)
            return;

        for (uint i = 0; i < recipients.length; i++) {
            var recipient = recipients[i];
            var normalized = normalize_sendable_recipient (recipient);
            if (normalized == null)
                continue;
            var email = sanitize_recipient_text (normalized.email).down ();
            if (skip.contains (email) || seen.contains (email))
                continue;

            seen.add (email);
            parts.add (format_recipient (normalized));
        }
    }

    private static string join_address_parts (GenericArray<string> parts) {
        if (parts.length == 0)
            return "";

        var builder = new StringBuilder (parts[0]);
        for (uint i = 1; i < parts.length; i++) {
            builder.append (", ");
            builder.append (parts[i]);
        }
        return builder.str;
    }

    public static string quote_attribution (MessageContent content) {
        var header = new StringBuilder ();
        header.append (_("On %s, %s wrote").printf (format_message_datetime (content.date), content.from));
        var to = format_quote_recipients (content.to_recipients, content.to);
        if (to.length > 0) {
            header.append ("\n");
            header.append (_("To:"));
            header.append (" ");
            header.append (to);
        }

        var cc = format_quote_recipients (content.cc_recipients, content.cc);
        if (cc.length > 0) {
            header.append ("\n");
            header.append (_("Cc:"));
            header.append (" ");
            header.append (cc);
        }

        return header.str;
    }

    public static string compose_edit_fragment (MessageContent content) {
        return unwrap_mail_compose (quote_html_fragment (content)).strip ();
    }

    private static string unwrap_mail_compose (string html) {
        try {
            var re = new Regex (
                "^\\s*<div\\b[^>]*\\bclass=\"[^\"]*\\bmail-compose\\b[^\"]*\"[^>]*>([\\s\\S]*)</div>\\s*$",
                RegexCompileFlags.CASELESS
            );
            MatchInfo info;
            if (re.match (html, 0, out info)) {
                var inner = info.fetch (1);
                if (inner != null)
                    return inner;
            }
        } catch (Error e) {
        }

        return html;
    }

    public static string quote_html_fragment (MessageContent content) {
        var html = content.html_for_compose ();
        if (html == null || html.strip ().length == 0) {
            var text = quote_message_body (content);
            return text.length == 0 ? "" : Markup.escape_text (text).replace ("\n", "<br>\n");
        }

        html = extract_html_body (html);
        html = replace_html_regex (html, "<!--\\[if[\\s\\S]*?<!\\[endif\\]-->", "");
        html = replace_html_regex (html, "<!--[\\s\\S]*?-->", "");
        html = replace_html_regex (html, "<(script|style|head|title|meta|link)[\\s\\S]*?</\\1>", "");
        html = replace_html_regex (html, "<(script|style|meta|link)\\b[^>]*/?>", "");
        html = replace_html_regex (html, "<xml[\\s\\S]*?</xml>", "");
        html = replace_html_regex (html, "</?[ovw]:[^>]*>", "");
        html = replace_html_regex (html, "\\[signature_\\d+\\]", "");
        html = strip_auto_image_alts (html);
        return html.strip ();
    }

    public static string quote_attribution_html (MessageContent content) {
        return Markup.escape_text (quote_attribution (content)).replace ("\n", "<br>\n");
    }

    public static string quote_message_body (MessageContent content) {
        string raw = "";
        if (content.html != null && content.html.length > 0)
            raw = html_to_quote_text (content.html);
        if (raw.strip ().length < 8 && content.plain_text != null && content.plain_text.length > 0)
            raw = content.plain_text;
        return clean_quote_text (raw);
    }

    private static string format_quote_recipients (GenericArray<Recipient>? recipients, string? fallback) {
        if (recipients != null && recipients.length > 0) {
            var builder = new StringBuilder (format_recipient (recipients[0]));
            for (uint i = 1; i < recipients.length; i++) {
                builder.append ("; ");
                builder.append (format_recipient (recipients[i]));
            }
            return builder.str;
        }

        return fallback != null ? fallback.strip () : "";
    }

    private static string html_to_quote_text (string html) {
        var text = collapse_data_uris (html);
        text = replace_html_regex (text, "<!--\\[if[\\s\\S]*?<!\\[endif\\]-->", "");
        text = replace_html_regex (text, "<!--[\\s\\S]*?-->", "");
        text = replace_html_regex (text, "<(script|style|head|title)[\\s\\S]*?</\\1>", "");
        text = replace_html_links (text);
        text = replace_html_images (text);
        text = replace_html_regex (text, "<br\\s*/?>", "\n");
        text = replace_html_regex (text, "</(p|div|tr|h[1-6]|li|table|blockquote)>", "\n");
        text = replace_html_regex (text, "<hr\\s*/?>", "\n");
        text = replace_html_regex (text, "<li\\b[^>]*>", "• ");
        text = replace_html_regex (text, "<[^>]+>", "");
        text = decode_html_entities (text);
        return text;
    }

    private static string collapse_data_uris (string html) {
        var builder = new StringBuilder ();
        uint8[] data = html.data;
        int i = 0;
        while (i < data.length) {
            int start = index_of_ascii (data, i, "data:");
            if (start < 0) {
                builder.append (html.substring (i));
                break;
            }

            builder.append (html.substring (i, start - i));
            builder.append ("image.png");
            i = start + 5;
            while (i < data.length) {
                var b = data[i];
                if (b == '"' || b == '\'' || b == '>' || b == ' ' || b == '\t' || b == '\n' || b == '\r')
                    break;
                i++;
            }
        }

        return builder.str;
    }

    private static int index_of_ascii (uint8[] data, int from, string needle) {
        uint8[] find = needle.data;
        if (find.length == 0 || from >= data.length)
            return -1;

        int last = data.length - find.length;
        for (int i = from; i <= last; i++) {
            bool match = true;
            for (int j = 0; j < find.length; j++) {
                if (data[i + j] != find[j]) {
                    match = false;
                    break;
                }
            }
            if (match)
                return i;
        }

        return -1;
    }

    private static string replace_html_links (string html) {
        try {
            var re = new Regex (
                "<a\\b[^>]*href\\s*=\\s*[\"']([^\"']+)[\"'][^>]*>([\\s\\S]*?)</a>",
                RegexCompileFlags.CASELESS
            );
            return re.replace_eval (html, html.length, 0, 0, (match, builder) => {
                var href = decode_href (match.fetch (1) ?? "");
                var inner = strip_tags (match.fetch (2) ?? "").strip ();
                if (inner.length > 0)
                    builder.append (inner);
                else if (href.length > 0)
                    builder.append (href);
                return false;
            });
        } catch (Error e) {
            return html;
        }
    }

    private static string replace_html_images (string html) {
        try {
            var re = new Regex ("<img\\b[^>]*>", RegexCompileFlags.CASELESS);
            return re.replace_eval (html, html.length, 0, 0, (match, builder) => {
                builder.append (" <");
                builder.append (image_placeholder (match.fetch (0) ?? ""));
                builder.append ("> ");
                return false;
            });
        } catch (Error e) {
            return html;
        }
    }

    private static string image_placeholder (string tag) {
        var src = html_attr (tag, "src");
        var name = filename_from_src (src);
        if (name.length > 0)
            return name;
        return "image.png";
    }

    private static string extract_html_body (string html) {
        try {
            var re = new Regex ("<body[^>]*>([\\s\\S]*)</body>", RegexCompileFlags.CASELESS);
            MatchInfo info;
            if (re.match (html, 0, out info)) {
                var body = info.fetch (1);
                if (body != null && body.strip ().length > 0)
                    return body;
            }
        } catch (Error e) {
        }

        return html;
    }

    private static string strip_auto_image_alts (string html) {
        try {
            var re = new Regex ("<img\\b[^>]*>", RegexCompileFlags.CASELESS);
            return re.replace_eval (html, html.length, 0, 0, (match, builder) => {
                var tag = match.fetch (0) ?? "";
                var alt = html_attr (tag, "alt");
                if (is_auto_image_alt (alt)) {
                    try {
                        var alt_re = new Regex ("\\s+alt\\s*=\\s*(\"[^\"]*\"|'[^']*')", RegexCompileFlags.CASELESS);
                        tag = alt_re.replace (tag, tag.length, 0, "");
                    } catch (Error e) {
                    }
                }
                builder.append (tag);
                return false;
            });
        } catch (Error e) {
            return html;
        }
    }

    private static bool is_auto_image_alt (string alt) {
        if (alt.length == 0)
            return false;
        var down = alt.down ();
        return down.contains ("descrizione generata automaticamente")
            || down.contains ("automatically generated description")
            || down.contains ("immagine che contiene")
            || down.contains ("image contains");
    }

    private static string html_attr (string tag, string name) {
        try {
            var re = new Regex (
                "%s\\s*=\\s*[\"']([^\"']*)[\"']".printf (Regex.escape_string (name)),
                RegexCompileFlags.CASELESS
            );
            MatchInfo info;
            if (re.match (tag, 0, out info))
                return info.fetch (1) ?? "";
        } catch (Error e) {
        }

        return "";
    }

    private static string filename_from_src (string? src) {
        if (src == null || src.length == 0)
            return "";

        var value = src.strip ();
        if (value.has_prefix ("cid:")) {
            value = value.substring (4);
            var at = value.index_of_char ('@');
            if (at > 0)
                value = value.substring (0, at);
        }

        var slash = value.last_index_of_char ('/');
        if (slash >= 0 && slash + 1 < value.length)
            value = value.substring (slash + 1);
        var query = value.index_of_char ('?');
        if (query > 0)
            value = value.substring (0, query);

        value = Uri.unescape_string (value) ?? value;
        if (value == "image.png" || value.length == 0)
            return "image.png";
        if (looks_like_filename (value))
            return value;
        return "image.png";
    }

    private static bool looks_like_filename (string value) {
        if (value.contains (" ") || value.length > 80)
            return false;
        var dot = value.last_index_of_char ('.');
        return dot > 0 && dot < value.length - 1;
    }

    private static string decode_href (string href) {
        var value = href.strip ();
        if (value.has_prefix ("mailto:"))
            return Uri.unescape_string (value.substring (7)) ?? value.substring (7);
        if (value.has_prefix ("tel:"))
            return Uri.unescape_string (value.substring (4)) ?? value.substring (4);
        return value;
    }

    private static string replace_html_regex (string text, string pattern, string replacement) {
        try {
            var re = new Regex (pattern, RegexCompileFlags.CASELESS);
            return re.replace (text, text.length, 0, replacement);
        } catch (Error e) {
            return text;
        }
    }

    private static string strip_tags (string text) {
        return replace_html_regex (text, "<[^>]+>", "");
    }

    private static string decode_html_entities (string text) {
        var result = text
            .replace ("&nbsp;", " ")
            .replace ("&amp;", "&")
            .replace ("&lt;", "<")
            .replace ("&gt;", ">")
            .replace ("&quot;", "\"")
            .replace ("&#39;", "'")
            .replace ("&apos;", "'");
        try {
            var re = new Regex ("&#(x?[0-9a-fA-F]+);");
            result = re.replace_eval (result, result.length, 0, 0, (match, builder) => {
                var token = match.fetch (1) ?? "";
                unichar code = 0;
                if (token.has_prefix ("x") || token.has_prefix ("X"))
                    code = (unichar) uint64.parse (token.substring (1), 16);
                else
                    code = (unichar) uint64.parse (token);
                if (code != 0)
                    builder.append_unichar (code);
                return false;
            });
        } catch (Error e) {
        }

        return result;
    }

    private static string clean_quote_text (string? text) {
        if (text == null || text.length == 0)
            return "";

        var normalized = text.replace ("\r\n", "\n").replace ("\r", "\n");
        normalized = replace_html_regex (normalized, "\\[signature_\\d+\\]", "");
        normalized = replace_html_regex (
            normalized,
            "\\[(?:cid:[^\\]]+|Immagine che contiene[^\\]]*|Image contains[^\\]]*|[^\\]]*(?:Descrizione generata automaticamente|Automatically generated description)[^\\]]*)\\]",
            ""
        );
        normalized = replace_angle_hrefs (normalized);

        var builder = new StringBuilder ();
        foreach (var line in normalized.split ("\n")) {
            var stripped = line;
            while (stripped.has_prefix (">")) {
                stripped = stripped.substring (1);
                if (stripped.has_prefix (" "))
                    stripped = stripped.substring (1);
            }
            stripped = stripped.chomp ();
            builder.append (stripped);
            builder.append ("\n");
        }

        return collapse_blank_lines (builder.str).chomp ();
    }

    private static string replace_angle_hrefs (string text) {
        try {
            var re = new Regex ("<(mailto:|tel:|https?:)([^>]+)>", RegexCompileFlags.CASELESS);
            return re.replace_eval (text, text.length, 0, 0, (match, builder) => {
                var scheme = match.fetch (1) ?? "";
                var rest = match.fetch (2) ?? "";
                builder.append (decode_href (scheme + rest));
                return false;
            });
        } catch (Error e) {
            return text;
        }
    }

    private static string collapse_blank_lines (string text) {
        var builder = new StringBuilder ();
        int empty = 0;
        foreach (var line in text.split ("\n")) {
            if (line.strip ().length == 0) {
                empty++;
                if (empty <= 1)
                    builder.append ("\n");
                continue;
            }

            empty = 0;
            builder.append (line);
            builder.append ("\n");
        }

        return builder.str;
    }

    public static GenericArray<Recipient> parse_recipient_list (string? raw) {
        return recipients_from_address (internet_address_from_header (raw));
    }

    public static Camel.InternetAddress internet_address_from_header (string? raw) {
        var address = new Camel.InternetAddress ();
        if (raw != null && raw.strip ().length > 0)
            address.decode (quote_unquoted_angle_names (raw.strip ()));
        return address;
    }

    /* Decode without the comma-name quoting pass — used to expand already
     * mangled display names from older Sent copies. */
    private static Camel.InternetAddress internet_address_from_header_raw (string? raw) {
        var address = new Camel.InternetAddress ();
        if (raw != null && raw.strip ().length > 0)
            address.decode (raw.strip ());
        return address;
    }

    public static string format_recipient_list (GenericArray<Recipient> recipients) {
        var address = new Camel.InternetAddress ();
        for (uint i = 0; i < recipients.length; i++)
            add_recipient_to_address (address, recipients[i]);
        if (address.length () == 0)
            return "";
        return address.encode () ?? "";
    }

    private static void add_recipient_to_address (Camel.InternetAddress address, Recipient recipient) {
        var normalized = normalize_sendable_recipient (recipient);
        if (normalized == null)
            return;
        var email = sanitize_recipient_text (normalized.email);
        var name = sanitize_recipient_text (normalized.name);
        if (name.length == 0 || name.down () == email.down () || name.contains ("@"))
            address.add ("", email);
        else
            address.add (name, email);
    }

    /* Require a real SMTP address — display names alone (common after Reply-All
     * / autocomplete) must never become Camel recipients. Graph then “accepts”
     * the send while nobody is delivered to. */
    public static Recipient? normalize_sendable_recipient (Recipient? recipient) {
        if (recipient == null)
            return null;

        var email = sanitize_recipient_text (recipient.email);
        var name = sanitize_recipient_text (recipient.name);
        if (email.length == 0 && name.contains ("@")) {
            email = name;
            name = "";
        }
        if (email.has_prefix ("mailto:"))
            email = email.substring (7).strip ();
        if (email.has_prefix ("<") && email.has_suffix (">") && email.length > 2)
            email = email.substring (1, email.length - 2).strip ();

        var at = email.index_of_char ('@');
        if (at <= 0 || at >= email.length - 1)
            return null;
        if (email.contains (" ") || !email.substring (at + 1).contains ("."))
            return null;

        return new Recipient () {
            name = name.contains ("@") ? "" : name,
            email = email,
        };
    }

    /* Quote display names that contain commas (Last, First <a@b>) so Camel
     * does not treat the comma as an address separator — but never swallow
     * preceding bare emails into that name. */
    private static string quote_unquoted_angle_names (string raw) {
        if (raw.index_of_char ('<') < 0)
            return raw;

        var result = new StringBuilder ();
        int cursor = 0;
        var first = true;
        while (cursor < raw.length) {
            while (cursor < raw.length) {
                var c = raw[cursor];
                if (c != ' ' && c != '\t' && c != ',' && c != ';')
                    break;
                cursor++;
            }
            if (cursor >= raw.length)
                break;

            var lt = raw.index_of_char ('<', cursor);
            if (lt < 0) {
                var rest = raw.substring (cursor).strip ();
                if (rest.length > 0) {
                    if (!first)
                        result.append (", ");
                    result.append (rest);
                }
                break;
            }

            var gt = raw.index_of_char ('>', lt);
            if (gt < 0) {
                var rest = raw.substring (cursor).strip ();
                if (rest.length > 0) {
                    if (!first)
                        result.append (", ");
                    result.append (rest);
                }
                break;
            }

            var name = raw.substring (cursor, lt - cursor).strip ();
            var angle = raw.substring (lt, gt - lt + 1);
            string display;
            append_leading_mailbox_tokens (result, name, first, out display, out first);

            if (display.length > 0
                && !display.has_prefix ("\"")
                && (display.contains (",") || display.contains (";"))) {
                if (!first)
                    result.append (", ");
                first = false;
                result.append ("\"");
                result.append (display.replace ("\"", "\\\""));
                result.append ("\" ");
                result.append (angle);
            } else if (display.length > 0) {
                if (!first)
                    result.append (", ");
                first = false;
                result.append (display);
                result.append (" ");
                result.append (angle);
            } else {
                if (!first)
                    result.append (", ");
                first = false;
                result.append (angle);
            }
            cursor = gt + 1;
        }
        return result.str;
    }

    /* Peel bare email tokens off the left of text before <addr>. Remaining
     * text is the display name (may still contain commas, e.g. Last, First). */
    private static void append_leading_mailbox_tokens (
        StringBuilder result,
        string name,
        bool first_in,
        out string display,
        out bool first_out
    ) {
        display = name;
        first_out = first_in;
        if (name.length == 0 || (!name.contains (",") && !name.contains (";")))
            return;

        var tokens = new GenericArray<string> ();
        split_address_list_tokens (name, tokens);
        if (tokens.length <= 1)
            return;

        uint keep_from = 0;
        while (keep_from < tokens.length) {
            if (!token_looks_like_email (tokens[keep_from]))
                break;
            keep_from++;
        }

        /* If we peeled nothing, the commas belong to the display name. */
        if (keep_from == 0)
            return;

        /* If every token looked like email, they are all bare addresses and
         * display stays empty (angle addr stands alone). */
        for (uint i = 0; i < keep_from; i++) {
            if (!first_out)
                result.append (", ");
            first_out = false;
            result.append (tokens[i]);
        }

        if (keep_from >= tokens.length) {
            display = "";
            return;
        }

        var builder = new StringBuilder ();
        for (uint i = keep_from; i < tokens.length; i++) {
            if (builder.len > 0)
                builder.append (", ");
            builder.append (tokens[i]);
        }
        display = builder.str;
    }

    private static void split_address_list_tokens (string raw, GenericArray<string> tokens) {
        var current = new StringBuilder ();
        var in_quotes = false;
        int i = 0;
        unichar ch;
        while (raw.get_next_char (ref i, out ch)) {
            if (ch == '"') {
                in_quotes = !in_quotes;
                current.append_unichar (ch);
                continue;
            }
            if (!in_quotes && (ch == ',' || ch == ';')) {
                var token = current.str.strip ();
                if (token.length > 0)
                    tokens.add (token);
                current = new StringBuilder ();
                continue;
            }
            current.append_unichar (ch);
        }
        var last = current.str.strip ();
        if (last.length > 0)
            tokens.add (last);
    }

    private static bool token_looks_like_email (string token) {
        var text = token.strip ();
        if (text.has_prefix ("mailto:"))
            text = text.substring (7).strip ();
        if (text.has_prefix ("<") && text.has_suffix (">") && text.length > 2)
            text = text.substring (1, text.length - 2).strip ();
        var at = text.index_of_char ('@');
        if (at <= 0 || at >= text.length - 1)
            return false;
        if (text.contains (" ") || text.contains ("\t"))
            return false;
        return text.substring (at + 1).contains (".");
    }

    public static string reply_subject (string subject) {
        var core = Conversation.display_subject (subject);
        if (core == _("(No subject)"))
            return "Re:";
        return "Re: %s".printf (core);
    }

    public static string forward_subject (string subject) {
        var core = Conversation.display_subject (subject);
        if (core == _("(No subject)"))
            return "Fwd:";
        return "Fwd: %s".printf (core);
    }

    public static uint sendable_account_count (AccountStore store) {
        uint count = 0;
        for (uint i = 0; i < store.items.get_n_items (); i++) {
            var account = (Account) store.items.get_item (i);
            if (is_sendable (account))
                count++;
        }
        return count;
    }

    public static Gtk.Image account_brand_image (Account account, int pixel_size = 32) {
        Gtk.Image image;
        if (account.provider_icon != null && account.provider_icon.length > 0) {
            try {
                image = new Gtk.Image.from_gicon (Icon.new_for_string (account.provider_icon));
            } catch (Error e) {
                image = new Gtk.Image.from_icon_name (resolve_account_icon_name (account));
            }
        } else {
            image = new Gtk.Image.from_icon_name (resolve_account_icon_name (account));
        }
        image.pixel_size = pixel_size;
        return image;
    }

    private const string LETTER_APP_ICON_RESOURCE = "/io/github/stalvatero/Letter/icons/app.svg";

    private static Settings? app_settings;
    /* Snapshotted after the welcome tour (or immediately when the tour is
     * skipped) so Preferences can write chrome-icons without mixing themes
     * until the user restarts. */
    private static bool chrome_icons_frozen;
    private static bool chrome_icons_iconoven;

    /** Wire once from Application so chrome-icons is readable without new Settings each call. */
    public static void bind_app_settings (Settings settings) {
        app_settings = settings;
    }

    /** Whether chrome icon choice is locked for this process. */
    public static bool chrome_icons_are_frozen () {
        return chrome_icons_frozen;
    }

    /**
     * Lock IconOven vs Adwaita from the current setting (or non-GNOME → IconOven).
     * Call after the welcome tour finishes, or before the main window when
     * the tour is not needed.
     */
    public static void freeze_chrome_icons () {
        if (chrome_icons_frozen)
            return;
        chrome_icons_iconoven = !is_gnome_session ()
            || (app_settings != null
                && app_settings.get_string ("chrome-icons") == "iconoven");
        chrome_icons_frozen = true;
    }

    /**
     * True when Letter’s IconOven chrome should be used.
     * Non-GNOME sessions always use IconOven; on GNOME the Preferences
     * “UI icons” setting applies (default Adwaita). After freeze, the value
     * is snapshotted — a mid-session Preferences change needs a restart.
     */
    public static bool letter_chrome_enabled () {
        if (chrome_icons_frozen)
            return chrome_icons_iconoven;
        if (!is_gnome_session ())
            return true;
        if (app_settings == null)
            return false;
        return app_settings.get_string ("chrome-icons") == "iconoven";
    }

    /**
     * Compose “New” on the suggested-action button. Symbolic, so the
     * accent button’s foreground recolors the stroke (white on the blue pill).
     */
    public static string icon_compose_new_on_accent () {
        return icon ("mail-message-new-symbolic");
    }

    /**
     * Compose “Send” on the suggested-action button. Symbolic, so the
     * accent button’s foreground recolors the stroke.
     */
    public static string icon_compose_send_on_accent () {
        return icon ("mail-send-symbolic");
    }

    /**
     * Chrome icon for UI. IconOven strokes are real GTK symbolic icons
     * (`letter-<base>-symbolic`, paint url(#gpa:foreground)): the theme
     * foreground recolors them, including white-on-dark. A non-symbolic
     * name leaves currentColor black; -symbolic without that paint fills
     * the outline into a square.
     */
    public static string icon (string name) {
        if (name == null || name.length == 0)
            return name ?? "";
        string stock = name;
        if (stock.has_prefix ("letter-"))
            stock = stock.substring (7);
        /* letter-mail-unread-symbolic ← mail-unread-symbolic */
        string base_name = stock;
        if (base_name.has_suffix ("-symbolic"))
            base_name = base_name.substring (0, base_name.length - 9);
        if (base_name.has_suffix ("-on-accent"))
            base_name = base_name.substring (0, base_name.length - 10);
        if (!letter_chrome_enabled ())
            return base_name + "-symbolic";
        var letter_name = "letter-" + base_name + "-symbolic";
        var display = Gdk.Display.get_default ();
        if (display != null) {
            var theme = Gtk.IconTheme.get_for_display (display);
            if (theme.has_icon (letter_name))
                return letter_name;
        }
        return base_name + "-symbolic";
    }

    /** Small Letter app icon (from GResource) or GNOME foot (sidebar + Preferences). */
    public static Gtk.Image account_provenance_image (Account account, int pixel_size = 16) {
        Gtk.Image image;
        if (account.is_letter_identity) {
            /* Always the real app artwork — do not fall back to theme names
             * (missing hicolor → second envelope / network glyph). */
            try {
                var file = File.new_for_uri ("resource://" + LETTER_APP_ICON_RESOURCE);
                var paintable = new Gtk.IconPaintable.for_file (file, pixel_size, 1);
                image = new Gtk.Image.from_paintable (paintable);
            } catch (Error e) {
                warning ("Letter app icon resource: %s", e.message);
                image = new Gtk.Image.from_icon_name (Config.APP_ID);
            }
            image.add_css_class ("account-provenance-letter");
        } else {
            var name = Utils.icon ("start-here-symbolic");
            var display = Gdk.Display.get_default ();
            if (display != null) {
                var theme = Gtk.IconTheme.get_for_display (display);
                if (!theme.has_icon (name))
                    name = Utils.icon ("network-workgroup-symbolic");
            }
            image = new Gtk.Image.from_icon_name (name);
            image.add_css_class ("account-provenance-goa");
        }
        image.pixel_size = pixel_size;
        image.tooltip_text = account.provenance_tooltip;
        image.valign = Gtk.Align.CENTER;
        return image;
    }

    /** Prefer provider brand icons when the theme has them; else a mail glyph. */
    public static string resolve_account_icon_name (Account account) {
        var name = account.kind.icon_name ();
        var display = Gdk.Display.get_default ();
        if (display != null) {
            var theme = Gtk.IconTheme.get_for_display (display);
            if (theme.has_icon (name))
                return name;
            if (account.kind == AccountKind.GOOGLE && theme.has_icon ("goa-account-google"))
                return "goa-account-google";
            if ((account.kind == AccountKind.MICROSOFT || account.kind == AccountKind.EXCHANGE)
                && theme.has_icon ("goa-account-ms365"))
                return "goa-account-ms365";
        }
        return Utils.icon ("mail-unread-symbolic");
    }

    public static bool is_sendable (Account account) {
        if (account.kind == AccountKind.LOCAL || !account.has_mail)
            return false;
        /* GOA/EDS rows use source_uid; Letter Identity may only have uid. */
        if (account.source_uid != null && account.source_uid.length > 0)
            return true;
        return Account.is_letter_engine_backend (account.backend_name)
            && account.uid != null
            && account.uid.length > 0;
    }

    public static bool is_cancelled_error (Error error) {
        if (error is IOError.CANCELLED)
            return true;
        var down = (error.message ?? "").down ();
        return down.contains ("cancel")
            || down.contains ("annullat")
            || down.contains ("abgebrochen");
    }

    public static string friendly_send_error (Error error) {
        if (error is IOError)
            return error.message;

        var raw = error.message ?? "";
        var down = raw.down ();
        var recipient = extract_quoted_recipient (raw);

        if (down.contains ("errorinvalidrecipients")
            || down.contains ("not resolved")
            || (down.contains ("recipient") && (down.contains ("not valid") || down.contains ("invalid")))) {
            if (recipient != null)
                return _("“%s” is not a valid email address.").printf (recipient);
            return _("Check the recipients. At least one address is not valid.");
        }

        if (down.contains ("erroraccessdenied") || down.contains ("access denied") || down.contains ("forbidden"))
            return _("You do not have permission to send this message.");

        if (down.contains ("quota") || down.contains ("mailboxfull") || down.contains ("mailbox full"))
            return _("The mailbox is full. The message could not be sent.");

        if (down.contains ("timeout") || down.contains ("timed out"))
            return _("The server took too long to respond. Try again.");

        if (down.contains ("not connected") || down.contains ("offline") || down.contains ("network unreachable"))
            return _("Could not reach the mail server. Check your connection.");

        if (down.contains ("cancelled") || down.contains ("canceled"))
            return _("The message was not sent.");

        if (raw.length > 0 && raw.length < 240)
            return raw;
        return _("The message could not be sent.");
    }

    private static string? extract_quoted_recipient (string raw) {
        var start = raw.index_of ("Recipient '");
        if (start < 0)
            start = raw.index_of ("recipient '");
        if (start < 0)
            return null;

        start = raw.index_of_char ('\'', start);
        if (start < 0)
            return null;

        var end = raw.index_of_char ('\'', start + 1);
        if (end <= start + 1)
            return null;

        return raw.substring (start + 1, end - start - 1);
    }

    public static string format_message_date (int64 unix_time) {
        if (unix_time <= 0)
            return "";

        var dt = new DateTime.from_unix_local (unix_time);
        var now = new DateTime.now_local ();
        if (dt.get_year () == now.get_year () && dt.get_day_of_year () == now.get_day_of_year ())
            return dt.format ("%H:%M");
        if (dt.get_year () == now.get_year ())
            return dt.format ("%d %b");
        return dt.format ("%d %b %Y");
    }
}
