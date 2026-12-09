/* Mail.MailSession — mailbox folder create/rename/delete, on-disk storage, retired moves. */

public partial class Mail.MailSession {
    public async void create_mailbox_folder (Account account, Folder parent, string name) throws Error {
        var cleaned = name.strip ();
        if (cleaned.length == 0)
            throw new IOError.INVALID_ARGUMENT (_("Enter a folder name."));
        if (cleaned.contains ("/") || cleaned.contains ("\\")) {
            throw new IOError.INVALID_ARGUMENT (
                _("Folder names cannot contain slashes.")
            );
        }

        var store = yield open_store (account, null);
        yield enter_camel (true);
        try {
            yield store.create_folder (parent.full_name, cleaned, Priority.DEFAULT, null);
        } finally {
            leave_camel (true);
        }
    }

    public async void rename_mailbox_folder (Account account, Folder folder, string new_full_name) throws Error {
        if (folder.full_name == new_full_name)
            return;

        var store = yield open_store (account, null);
        yield enter_camel (true);
        try {
            yield store.rename_folder (folder.full_name, new_full_name, Priority.DEFAULT, null);
        } finally {
            leave_camel (true);
        }
    }

    public async void delete_mailbox_folder (Account account, Folder folder) throws Error {
        var store = yield open_store (account, null);
        yield enter_camel (true);
        try {
            yield store.delete_folder (folder.full_name, Priority.DEFAULT, null);
        } finally {
            leave_camel (true);
        }
    }

    public static string unique_child_path (string? parent_full, string leaf, GenericArray<Folder> folders) {
        var dest = parent_full != null && parent_full.length > 0
            ? "%s/%s".printf (parent_full, leaf)
            : leaf;
        if (!contains_full_name (folders, dest))
            return dest;

        for (int n = 2; n < 100; n++) {
            var candidate = parent_full != null && parent_full.length > 0
                ? "%s/%s-%d".printf (parent_full, leaf, n)
                : "%s-%d".printf (leaf, n);
            if (!contains_full_name (folders, candidate))
                return candidate;
        }
        return dest;
    }

    private static bool contains_full_name (GenericArray<Folder> folders, string full_name) {
        for (uint i = 0; i < folders.length; i++) {
            if (folders[i].full_name == full_name)
                return true;
        }
        return false;
    }

    private static Camel.MimeMessage? message_from_local_cache (Camel.Folder camel_folder, string uid) {
        return camel_folder.get_message_cached (uid, null);
    }

    private async void capture_local_body (Account account, Folder folder, string uid, Camel.Folder camel_folder) {
        var key = body_key (account, folder, uid);
        if (this.body_cache.contains (key)) {
            touch_body_cache_key (key);
            return;
        }

        var mime = message_from_local_cache (camel_folder, uid);
        if (mime != null && !MessageContent.mime_body_incomplete (mime)
            && !MessageContent.mime_unready_shell (mime)) {
            var content = MessageContent.from_mime (uid, mime);
            remember_body_cache (key, content);
            index_cached_body (account, folder, uid, content.plain_text);
        }
    }

    /* Extract folded text once; do not pin the MIME in Letter RAM. */
    private void index_disk_body_if_needed (
        Account account,
        Folder folder,
        Camel.Folder camel_folder,
        string uid
    ) {
        var account_uid = account.source_uid ?? account.uid;
        if (this.body_text_index.has (account_uid, folder.full_name, uid))
            return;
        var mime = message_from_local_cache (camel_folder, uid);
        if (mime == null)
            return;
        var content = MessageContent.from_mime (uid, mime);
        this.body_text_index.add (account_uid, folder.full_name, uid, content.plain_text);
    }

    private static bool is_missing_on_server (Error error) {
        return error is IOError.NOT_FOUND
            || error_text_means_missing (error.message);
    }

    public static bool error_text_means_missing (string? text) {
        if (text == null || text.length == 0)
            return false;
        var down = text.down ();
        return down.contains ("erroritemnotfound")
            || down.contains ("not found in the store")
            || down.contains ("specified object was not found")
            || down.contains ("failed to get the correct properties");
    }

    private async Camel.Folder open_camel_folder (Account account, Folder folder, Cancellable? cancellable) throws Error {
        if (folder.is_virtual_view) {
            throw new IOError.NOT_SUPPORTED (
                _("“%s” is a local view, not a mail folder.").printf (folder.name)
            );
        }

        var store = yield open_store (account, cancellable);
        var camel_folder = yield store.get_folder (
            folder.full_name,
            Camel.StoreGetFolderFlags.NONE,
            Priority.DEFAULT,
            cancellable
        );
        if (camel_folder == null) {
            throw new IOError.NOT_FOUND (
                _("Folder “%s” was not found.").printf (folder.name)
            );
        }

        return camel_folder;
    }

    private static string body_key (Account account, Folder folder, string uid) {
        return "%s\n%s\n%s".printf (account.source_uid ?? account.uid, folder.full_name, uid);
    }

    private void drop_body (Account account, Folder folder, string uid) {
        forget_body_cache_key (body_key (account, folder, uid));
    }

    public static string mail_data_root () {
        return Path.build_filename (Environment.get_user_data_dir (), "letter", "mail");
    }

    public static string mail_cache_root () {
        return Path.build_filename (Environment.get_user_cache_dir (), "letter", "mail");
    }

    public static uint64 account_storage_bytes (Account account) {
        var uid = account.source_uid;
        if (uid == null || uid.length == 0)
            return 0;

        if (Account.is_letter_engine_backend (account.backend_name))
            return IdentityCatalog.local_library_bytes (uid);

        return directory_size (Path.build_filename (mail_cache_root (), uid))
            + directory_size (Path.build_filename (mail_data_root (), uid));
    }

    public static uint64 total_storage_bytes (AccountStore store) {
        uint64 total = 0;
        for (uint i = 0; i < store.items.get_n_items (); i++) {
            var account = store.items.get_item (i) as Account;
            if (account == null || account.kind == AccountKind.LOCAL)
                continue;
            total += account_storage_bytes (account);
        }
        return total;
    }

    public async void reset_account_storage (Account account) throws Error {
        var uid = account.source_uid;
        if (uid == null || uid.length == 0) {
            throw new IOError.NOT_SUPPORTED (
                _("This account has no local mail library.")
            );
        }

        unwatch_account_folders (uid);

        var service = ref_service (uid);
        if (service != null) {
            try {
                var offline = service as Camel.OfflineStore;
                if (offline != null && offline.get_online ())
                    yield offline.set_online (false, Priority.DEFAULT, null);
                else if (service.get_connection_status () == Camel.ServiceConnectionStatus.CONNECTED)
                    yield service.disconnect (true, Priority.DEFAULT, null);
            } catch (Error e) {
                debug ("Could not disconnect %s before reset: %s", uid, e.message);
            }
            remove_service (service);
        }

        drop_account_bodies (account);
        reset_prefetch_progress (account);
        delete_folder_tree_cache (uid);
        delete_header_list_cache (uid);
        delete_account_tree (Path.build_filename (mail_cache_root (), uid));
        delete_account_tree (Path.build_filename (mail_data_root (), uid));
    }

    public static string folder_tree_cache_dir () {
        return Path.build_filename (Environment.get_user_cache_dir (), "letter", "folder-trees");
    }

    public static string folder_tree_cache_file (string account_uid) {
        var safe = Checksum.compute_for_string (ChecksumType.SHA256, account_uid);
        return Path.build_filename (folder_tree_cache_dir (), safe);
    }

    public static void delete_folder_tree_cache (string account_uid) {
        try {
            File.new_for_path (folder_tree_cache_file (account_uid)).delete ();
        } catch (Error e) {
            if (!(e is IOError.NOT_FOUND))
                debug ("Could not delete folder tree cache: %s", e.message);
        }
    }

    /* Persisted Letter header lists so Archive/Sent reopen without walking
     * Camel's full UID set (collect_messages) on every cold start. */
    public static string header_list_cache_dir () {
        return Path.build_filename (Environment.get_user_cache_dir (), "letter", "header-lists");
    }

    private HashTable<string, uint8>? retired_moved_uids;

    private bool retired_moved_loaded;

    private static string retired_moved_file () {
        return Path.build_filename (header_list_cache_dir (), "retired-moved");
    }

    private static string retired_moved_key (Account account, Folder folder, string uid) {
        return "%s\n%s\n%s".printf (account.source_uid ?? account.uid, folder.full_name, uid);
    }

    private void load_retired_moves () {
        if (this.retired_moved_loaded)
            return;
        this.retired_moved_loaded = true;
        this.retired_moved_uids = new HashTable<string, uint8> (str_hash, str_equal);
        var path = retired_moved_file ();
        if (!FileUtils.test (path, FileTest.IS_REGULAR))
            return;
        string contents;
        try {
            FileUtils.get_contents (path, out contents);
        } catch (Error e) {
            return;
        }
        var lines = contents.split ("\n");
        for (uint i = 0; i < lines.length; i++) {
            if (lines[i].length > 0)
                this.retired_moved_uids.set (lines[i], 1);
        }
    }

    private void store_retired_moves () {
        if (this.retired_moved_uids == null)
            return;
        var path = retired_moved_file ();
        var dir = Path.get_dirname (path);
        try {
            File.new_for_path (dir).make_directory_with_parents ();
        } catch (Error e) {
            if (!(e is IOError.EXISTS))
                return;
        }
        var builder = new StringBuilder ();
        this.retired_moved_uids.foreach ((key, value) => {
            builder.append (key);
            builder.append_c ('\n');
        });
        try {
            FileUtils.set_contents (path, builder.str);
        } catch (Error e) {
            debug ("Could not write retired move ids: %s", e.message);
        }
    }

    /* The source Graph id dies when the move is confirmed and the server
     * assigns a new one. The destination list must not keep the old id. */
    public void retire_moved_uid (Account account, Folder folder, string uid) {
        if (uid.length == 0)
            return;
        load_retired_moves ();
        var key = retired_moved_key (account, folder, uid);
        if (this.retired_moved_uids.contains (key))
            return;
        this.retired_moved_uids.set (key, 1);
        store_retired_moves ();
        Utils.sync_log ("retire moved id “%s”".printf (folder.name));
    }

    public void unretire_moved_uid (Account account, Folder folder, string uid) {
        if (uid.length == 0)
            return;
        load_retired_moves ();
        var key = retired_moved_key (account, folder, uid);
        if (!this.retired_moved_uids.contains (key))
            return;
        this.retired_moved_uids.remove (key);
        store_retired_moves ();
    }

    public GenericArray<Message> without_retired_moves (
        Account account,
        Folder folder,
        GenericArray<Message> messages
    ) {
        load_retired_moves ();
        var prefix = "%s\n%s\n".printf (account.source_uid ?? account.uid, folder.full_name);
        var drop = new HashTable<string, uint8> (str_hash, str_equal);
        this.retired_moved_uids.foreach ((key, value) => {
            if (key.has_prefix (prefix))
                drop.set (key.substring (prefix.length), 1);
        });
        var kept = HeaderListPolicy.without_retired (messages, drop);
        if (kept != messages) {
            Utils.sync_log_detail ("headers “%s” drop %u moved-away ids".printf (
                folder.name,
                messages.length - kept.length
            ));
        }
        return kept;
    }

    private void note_transferred_uid (
        TransferFlushJob job,
        string uid,
        string new_uid,
        Message? message
    ) {
        if (new_uid.length > 0 && new_uid != uid)
            retire_moved_uid (job.account, job.destination, uid);
        rekey_body (job.account, job.from, uid, job.destination, new_uid);
        if (message != null && new_uid != message.uid)
            message.uid = new_uid;
    }

    public static string header_list_cache_file (string account_uid, string folder_full_name) {
        var account_safe = Checksum.compute_for_string (ChecksumType.SHA256, account_uid);
        var folder_safe = Checksum.compute_for_string (ChecksumType.SHA256, folder_full_name);
        return Path.build_filename (header_list_cache_dir (), account_safe, folder_safe);
    }

    public static void delete_header_list_cache (string account_uid) {
        var account_safe = Checksum.compute_for_string (ChecksumType.SHA256, account_uid);
        var root = header_list_cache_dir ();
        var dir_path = Path.build_filename (root, account_safe);
        if (!dir_path.has_prefix (root + Path.DIR_SEPARATOR_S) && dir_path != root)
            return;
        try {
            var file = File.new_for_path (dir_path);
            if (file.query_exists ())
                delete_file_recursive (file);
        } catch (Error e) {
            debug ("Could not delete header list cache: %s", e.message);
        }
    }

    private void drop_account_bodies (Account account) {
        var prefix = "%s\n".printf (account.source_uid ?? account.uid);
        var keys = new GenericArray<string> ();
        this.body_cache.foreach ((key, content) => {
            if (key.has_prefix (prefix))
                keys.add (key);
        });
        for (uint i = 0; i < keys.length; i++)
            forget_body_cache_key (keys[i]);
    }

    private static uint64 directory_size (string path) {
        var file = File.new_for_path (path);
        if (!file.query_exists ())
            return 0;
        return directory_size_file (file);
    }

    private static uint64 directory_size_file (File dir) {
        uint64 total = 0;
        try {
            var enumerator = dir.enumerate_children (
                FileAttribute.STANDARD_NAME + "," + FileAttribute.STANDARD_TYPE + "," + FileAttribute.STANDARD_SIZE,
                FileQueryInfoFlags.NOFOLLOW_SYMLINKS
            );
            FileInfo? info = null;
            while ((info = enumerator.next_file ()) != null) {
                if (info.get_file_type () == FileType.DIRECTORY)
                    total += directory_size_file (enumerator.get_child (info));
                else
                    total += info.get_size ();
            }
        } catch (Error e) {
            debug ("Could not measure %s: %s", dir.get_path (), e.message);
        }
        return total;
    }

    private void delete_account_tree (string path) throws Error {
        var cache_root = mail_cache_root ();
        var data_root = mail_data_root ();
        if (path != cache_root && path != data_root
            && !path.has_prefix (cache_root + Path.DIR_SEPARATOR_S)
            && !path.has_prefix (data_root + Path.DIR_SEPARATOR_S)) {
            throw new IOError.NOT_SUPPORTED (
                _("Refusing to delete files outside Letter’s library.")
            );
        }

        var file = File.new_for_path (path);
        if (!file.query_exists ())
            return;
        delete_file_recursive (file);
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
