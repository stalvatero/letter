/* Letter 1.x ran Online Accounts mail through Camel (Evolution Data Server).
 * Letter 2 runs it on its own engine; these helpers read what Camel left on
 * disk so the switch does not download the mailbox again.
 *
 * Camel's layout, per account (service uid = the EDS mail source uid):
 *   <cache>/letter/mail/<uid>/folders.db       summaries (CamelStoreDB)
 *   IMAP:  folders/<a>/subfolders/<b>/cur/<hh>/<imap uid>   raw message
 *   M365:  folder-tree (key file: group = Graph folder id, DisplayName, ParentId)
 *          folders/<full name>/cur/<hh>/<md5 of Graph message id>   MIME
 * <hh> is (g_str_hash (key) >> 5) & 63 in hex (CamelDataCache).
 */
namespace Mail.CamelMigration {
    /* CamelMessageFlags */
    public const uint32 FLAG_DELETED = 1 << 1;
    public const uint32 FLAG_FLAGGED = 1 << 3;
    public const uint32 FLAG_SEEN = 1 << 4;
    /* Changed locally, not yet written to the server. */
    public const uint32 FLAG_FOLDER_FLAGGED = 1 << 16;

    /* Progress of the running import, read by the UI (worker writes). */
    public int progress_done = 0;
    public int progress_total = 0;

    public void progress_reset () {
        AtomicInt.set (ref progress_done, 0);
        AtomicInt.set (ref progress_total, 0);
    }

    public void progress_add_total (int n) {
        AtomicInt.add (ref progress_total, n);
    }

    public void progress_step (string folder) {
        var n = AtomicInt.add (ref progress_done, 1) + 1;
        if (n % 2000 == 0)
            message ("Camel import: %d / %d messages (%s)", n, AtomicInt.get (ref progress_total), folder);
    }

    public string cache_dir (string source_uid) {
        return Path.build_filename (Environment.get_user_cache_dir (), "letter", "mail", source_uid);
    }

    public string data_dir (string source_uid) {
        return Path.build_filename (Environment.get_user_data_dir (), "letter", "mail", source_uid);
    }

    /** Camel left mail for this account (a summary database). */
    public bool has_cache (string source_uid) {
        if (source_uid.length == 0 || "/" in source_uid || source_uid.has_prefix ("."))
            return false;
        return FileUtils.test (Path.build_filename (cache_dir (source_uid), "folders.db"), FileTest.IS_REGULAR);
    }

    /** Any account left by Letter 1.x in Camel: the sign of an upgrade. */
    public bool any_cache () {
        var root = Path.build_filename (Environment.get_user_cache_dir (), "letter", "mail");
        try {
            var listing = Dir.open (root, 0);
            string? name;
            while ((name = listing.read_name ()) != null) {
                if (has_cache (name))
                    return true;
            }
        } catch (FileError e) {
        }
        return false;
    }

    /** Every EDS source uid Letter 1.x left a Camel cache for. */
    public GenericArray<string> cached_sources () {
        var result = new GenericArray<string> ();
        var root = Path.build_filename (Environment.get_user_cache_dir (), "letter", "mail");
        try {
            var listing = Dir.open (root, 0);
            string? name;
            while ((name = listing.read_name ()) != null) {
                if (has_cache (name))
                    result.add (name);
            }
        } catch (FileError e) {
        }
        return result;
    }

    /** Letter 1.x mail no account will reuse: Exchange, or accounts gone. */
    public GenericArray<string> leftover_sources (AccountStore store) {
        var reused = new GenericSet<string> (str_hash, str_equal);
        for (uint i = 0; i < store.items.get_n_items (); i++) {
            var account = store.items.get_item (i) as Account;
            /* Switched, or about to be: its mail is reused. Exchange never is. */
            if (account == null || account.goa_id == null || account.kind == AccountKind.EXCHANGE)
                continue;
            var uid = store.camel_mail_source (account.goa_id);
            if (uid != null)
                reused.add (uid);
        }
        var result = new GenericArray<string> ();
        var all = cached_sources ();
        for (uint i = 0; i < all.length; i++) {
            if (!reused.contains (all[i]))
                result.add (all[i]);
        }
        return result;
    }

    public uint64 leftover_bytes (GenericArray<string> sources) {
        uint64 total = 0;
        for (uint i = 0; i < sources.length; i++)
            total += MailCache.directory_size (cache_dir (sources[i])) + MailCache.directory_size (data_dir (sources[i]));
        return total;
    }

    public void delete_leftovers (GenericArray<string> sources) {
        for (uint i = 0; i < sources.length; i++) {
            delete_tree (cache_dir (sources[i]));
            delete_tree (data_dir (sources[i]));
        }
        if (!any_cache ())
            drop_pending_registry ();
    }

    /**
     * Camel's summary database (folders.db), read with SQLite itself: the
     * host's libcamel may predate the 3.58 layout Letter 1.x wrote.
     * 3.58+: folders(folder_name, bdata, folder_id) and messages_<folder_id>;
     * older: one message table per folder, named after it.
     */
    public class SummaryDb {
        internal Sqlite.Database db;
        internal bool has_folder_ids;

        internal string? message_table (string folder_name, out string? bdata) {
            bdata = null;
            Sqlite.Statement stmt;
            var sql = this.has_folder_ids
                ? "SELECT bdata, folder_id FROM folders WHERE folder_name = ?1 COLLATE NOCASE"
                : "SELECT bdata FROM folders WHERE folder_name = ?1 COLLATE NOCASE";
            if (this.db.prepare_v2 (sql, -1, out stmt) != Sqlite.OK)
                return null;
            stmt.bind_text (1, folder_name);
            if (stmt.step () != Sqlite.ROW)
                return null;
            bdata = stmt.column_text (0);
            if (!this.has_folder_ids)
                return folder_name;
            var id = stmt.column_int64 (1);
            return id > 0 ? "messages_%lld".printf (id) : null;
        }
    }

    public SummaryDb open_db (string camel_dir, Cancellable? cancellable) throws Error {
        var path = Path.build_filename (camel_dir, "folders.db");
        var result = new SummaryDb ();
        if (Sqlite.Database.open_v2 (path, out result.db, Sqlite.OPEN_READONLY) != Sqlite.OK)
            throw new IOError.FAILED ("Camel summary %s: %s", path, result.db != null ? result.db.errmsg () : "");
        Sqlite.Statement stmt;
        result.has_folder_ids = result.db.prepare_v2 ("SELECT folder_id FROM folders LIMIT 1", -1, out stmt) == Sqlite.OK;
        return result;
    }

    /** Camel's folder path for a decoded IMAP mailbox: the delimiter becomes "/". */
    public string imap_folder_path (string decoded, string? delimiter) {
        if (delimiter == null || delimiter.length != 1 || delimiter == "/")
            return decoded;
        var sep = delimiter[0];
        var result = new StringBuilder ();
        for (int i = 0; i < decoded.length; i++) {
            var c = decoded[i];
            if (c == '/')
                result.append_c (sep);
            else if (c == sep)
                result.append_c ('/');
            else
                result.append_c (c);
        }
        return result.str;
    }

    /** IMAP folder paths of a Camel cache: folders/<a>/subfolders/<b> → "a/b". */
    public void imap_folder_paths (string dir, string? prefix, GenericArray<string> into) {
        try {
            var listing = Dir.open (dir, 0);
            string? name;
            while ((name = listing.read_name ()) != null) {
                var child = Path.build_filename (dir, name);
                if (!FileUtils.test (child, FileTest.IS_DIR))
                    continue;
                var path = prefix == null ? name : "%s/%s".printf (prefix, name);
                into.add (path);
                var sub = Path.build_filename (child, "subfolders");
                if (FileUtils.test (sub, FileTest.IS_DIR))
                    imap_folder_paths (sub, path, into);
            }
        } catch (FileError e) {
            debug ("Camel folders %s: %s", dir, e.message);
        }
    }

    public string imap_folder_dir (string camel_dir, string path) {
        var parts = path.split ("/");
        var result = Path.build_filename (camel_dir, "folders");
        for (int i = 0; i < parts.length; i++) {
            if (parts[i].length == 0)
                continue;
            result = i == 0 ? Path.build_filename (result, parts[i])
                         : Path.build_filename (result, "subfolders", parts[i]);
        }
        return result;
    }

    /** UIDVALIDITY Camel saw: second number of the IMAPX summary bdata. */
    public uint64 imap_validity (SummaryDb db, string folder_name) {
        string? bdata;
        db.message_table (folder_name, out bdata);
        var parts = (bdata ?? "").strip ().split (" ");
        uint64 value = 0;
        if (parts.length >= 2)
            uint64.try_parse (parts[1], out value);
        return value;
    }

    public HashTable<string, uint32> uids_with_flags (SummaryDb db, string folder_name) {
        var result = new HashTable<string, uint32> (str_hash, str_equal);
        string? bdata;
        var table = db.message_table (folder_name, out bdata);
        if (table == null)
            return result;
        Sqlite.Statement stmt;
        var sql = "SELECT uid, flags FROM \"%s\"".printf (table.replace ("\"", "\"\""));
        if (db.db.prepare_v2 (sql, -1, out stmt) != Sqlite.OK) {
            debug ("Camel uids %s: %s", folder_name, db.db.errmsg ());
            return result;
        }
        while (stmt.step () == Sqlite.ROW) {
            var uid = stmt.column_text (0);
            if (uid != null)
                result.set (uid, (uint32) stmt.column_int64 (1));
        }
        return result;
    }

    /** Files of a CamelDataCache "cur" bucket set: name → path. */
    public void each_cached (string folder_dir, Func<string> visit) {
        var cur = Path.build_filename (folder_dir, "cur");
        try {
            var buckets = Dir.open (cur, 0);
            string? bucket;
            while ((bucket = buckets.read_name ()) != null) {
                var bucket_dir = Path.build_filename (cur, bucket);
                if (!FileUtils.test (bucket_dir, FileTest.IS_DIR))
                    continue;
                var files = Dir.open (bucket_dir, 0);
                string? name;
                while ((name = files.read_name ()) != null)
                    visit (Path.build_filename (bucket_dir, name));
            }
        } catch (FileError e) {
        }
    }

    /** Where CamelDataCache keeps @key under @folder_dir/cur. */
    public string cached_file (string folder_dir, string key) {
        var bucket = "%02x".printf ((str_hash (key) >> 5) & 0x3f);
        return Path.build_filename (folder_dir, "cur", bucket, key);
    }

    /** Microsoft 365: Camel folder full name → Graph folder id. */
    public HashTable<string, string> m365_folders (string camel_dir) {
        var result = new HashTable<string, string> (str_hash, str_equal);
        var key = new KeyFile ();
        try {
            key.load_from_file (Path.build_filename (camel_dir, "folder-tree"), KeyFileFlags.NONE);
        } catch (Error e) {
            return result;
        }
        var names = new HashTable<string, string> (str_hash, str_equal);
        var parents = new HashTable<string, string> (str_hash, str_equal);
        foreach (var group in key.get_groups ()) {
            if (group == "##storepriv##" || !key.has_key (group, "DisplayName"))
                continue;
            try {
                var name = m365_encode (key.get_string (group, "DisplayName"));
                if (name.length == 0)
                    continue;
                names.set (group, name);
                if (key.has_key (group, "ParentId"))
                    parents.set (group, key.get_string (group, "ParentId"));
            } catch (KeyFileError e) {
            }
        }
        names.foreach ((id, name) => {
            var full = name;
            var seen = new HashTable<string, uint8> (str_hash, str_equal);
            seen.set (id, 1);
            var parent = parents.get (id);
            while (parent != null && names.contains (parent) && !seen.contains (parent)) {
                seen.set (parent, 1);
                full = "%s/%s".printf (names.get (parent), full);
                parent = parents.get (parent);
            }
            result.set (full, id);
        });
        return result;
    }

    /* camel-m365-store-summary.c: '%', '?' and '/' become %xx. */
    public string m365_encode (string display_name) {
        var result = new StringBuilder ();
        for (int i = 0; i < display_name.length; i++) {
            var c = display_name[i];
            if (c == '%' || c == '?' || c == '/')
                result.append ("%%%02x".printf ((uint8) c));
            else
                result.append_c (c);
        }
        return result.str;
    }

    /**
     * The message without the bytes of its attachments and inline images:
     * the engine fetches those on demand, and parsing them is what makes a
     * big message slow. Camel's parser is linear in the size.
     */
    public string slim_mime (uint8[] raw) throws Error {
        var message = new Camel.MimeMessage ();
        message.construct_from_stream_sync (new Camel.StreamMem.with_buffer (raw), null);
        strip_parts (message.get_content ());
        var out_stream = new Camel.StreamMem ();
        message.write_to_stream_sync (out_stream, null);
        unowned ByteArray bytes = out_stream.get_byte_array ();
        bytes.append ({ 0 });
        return (string) bytes.data;
    }

    private void strip_parts (Camel.DataWrapper? wrapper) {
        var multipart = wrapper as Camel.Multipart;
        if (multipart == null)
            return;
        for (uint i = 0; i < multipart.get_number (); i++) {
            unowned Camel.MimePart? part = multipart.get_part (i);
            if (part == null)
                continue;
            var content = part.get_content ();
            if (content is Camel.Multipart) {
                strip_parts (content);
                continue;
            }
            unowned Camel.ContentType? type = part.get_content_type ();
            var text = type != null && type.@is ("text", "*");
            if (text && part.get_disposition () != "attachment")
                continue;
            /* An empty array is NULL in C: Camel would drop the part. */
            part.set_content ({ (uint8) '\n' }, type != null ? type.simple () : "application/octet-stream");
        }
    }

    public string m365_folder_dir (string camel_dir, string full_name) {
        return Path.build_filename (camel_dir, "folders", full_name);
    }

    public string m365_cache_key (string graph_id) {
        return Checksum.compute_for_string (ChecksumType.MD5, graph_id);
    }

    /** The plain-text search index follows the folder to its new name. */
    public void move_body_index (string from_account, string to_account, string from_name, string to_name) {
        if (from_account == to_account && from_name == to_name)
            return;
        var from = BodyTextIndex.index_file (from_account, from_name);
        var to = BodyTextIndex.index_file (to_account, to_name);
        if (!FileUtils.test (from, FileTest.IS_REGULAR) || FileUtils.test (to, FileTest.EXISTS))
            return;
        FileUtils.rename (from, to);
    }

    public bool move_file (string from, File to) {
        try {
            var parent = to.get_parent ();
            if (parent != null && !parent.query_exists (null))
                parent.make_directory_with_parents (null);
            File.new_for_path (from).move (to, FileCopyFlags.NONE, null, null);
            return true;
        } catch (Error e) {
            if (!(e is IOError.EXISTS))
                debug ("Camel move %s: %s", from, e.message);
            return false;
        }
    }

    public void delete_tree (string path) {
        var root = Path.build_filename (Environment.get_user_cache_dir (), "letter", "mail");
        var data_root = Path.build_filename (Environment.get_user_data_dir (), "letter", "mail");
        if (!path.has_prefix (root + "/") && !path.has_prefix (data_root + "/"))
            return;
        delete_children (path);
        FileUtils.remove (path);
    }

    private void delete_children (string dir) {
        try {
            var listing = Dir.open (dir, 0);
            string? name;
            while ((name = listing.read_name ()) != null) {
                var child = Path.build_filename (dir, name);
                if (FileUtils.test (child, FileTest.IS_DIR) && !FileUtils.test (child, FileTest.IS_SYMLINK)) {
                    delete_children (child);
                    DirUtils.remove (child);
                } else {
                    FileUtils.remove (child);
                }
            }
        } catch (FileError e) {
        }
    }

    /* Moves and copies Letter 1.x queued while offline, not yet on the server. */
    public class PendingTransfer {
        public string from;
        public string destination;
        public GenericArray<string> uids = new GenericArray<string> ();
        public bool delete_original;
    }

    public string pending_registry_file () {
        return Path.build_filename (Environment.get_user_data_dir (), "letter", "mutation-registry", "pending");
    }

    /** Letter 1.x's queued moves and copies for one account (Camel folder names, Camel uids). */
    public GenericArray<PendingTransfer> pending_transfers (string account_uid, string? path = null) {
        var result = new GenericArray<PendingTransfer> ();
        var key = new KeyFile ();
        try {
            key.load_from_file (path ?? pending_registry_file (), KeyFileFlags.NONE);
            var n = key.has_key ("meta", "transfers") ? key.get_integer ("meta", "transfers") : 0;
            for (int i = 0; i < n; i++) {
                var group = "transfer-%d".printf (i);
                if (!key.has_group (group) || key.get_string (group, "account") != account_uid)
                    continue;
                var job = new PendingTransfer () {
                    from = key.get_string (group, "from"),
                    destination = key.get_string (group, "destination"),
                    delete_original = key.get_boolean (group, "delete_original"),
                };
                foreach (var uid in key.get_string_list (group, "uids")) {
                    if (uid.length > 0)
                        job.uids.add (uid);
                }
                if (job.uids.length > 0)
                    result.add (job);
            }
        } catch (Error e) {
        }
        return result;
    }

    /** Letter 1.x's registry once no Camel account is left: its queue now lives in the engines. */
    public void drop_pending_registry () {
        FileUtils.remove (pending_registry_file ());
    }
}
