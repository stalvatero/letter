/* Reading what Letter 1.x left in Camel's caches (layout of EDS 3.58). */

string scratch () {
    try {
        return DirUtils.make_tmp ("letter-camel-XXXXXX");
    } catch (FileError e) {
        error (e.message);
    }
}

void wipe (string root) {
    try {
        Process.spawn_sync (null, { "rm", "-rf", root }, null, SpawnFlags.SEARCH_PATH, null);
    } catch (SpawnError e) {
    }
}

void touch (string path) {
    DirUtils.create_with_parents (Path.get_dirname (path), 0700);
    try {
        FileUtils.set_contents (path, "x");
    } catch (FileError e) {
        error (e.message);
    }
}

void test_imap_paths () {
    assert (Mail.CamelMigration.imap_folder_path ("INBOX.Lavoro.2024", ".") == "INBOX/Lavoro/2024");
    assert (Mail.CamelMigration.imap_folder_path ("a/b.c", ".") == "a.b/c");
    assert (Mail.CamelMigration.imap_folder_path ("[Gmail]/Posta inviata", "/") == "[Gmail]/Posta inviata");
    assert (Mail.CamelMigration.imap_folder_path ("INBOX", null) == "INBOX");

    var root = scratch ();
    touch (Path.build_filename (root, "folders", "INBOX", "cur", "1f", "42"));
    touch (Path.build_filename (root, "folders", "[Gmail]", "subfolders", "Bozze", "cur", "00", "7"));
    var paths = new GenericArray<string> ();
    Mail.CamelMigration.imap_folder_paths (Path.build_filename (root, "folders"), null, paths);
    var seen = new HashTable<string, uint8> (str_hash, str_equal);
    for (uint i = 0; i < paths.length; i++)
        seen.set (paths[i], 1);
    assert (seen.contains ("INBOX") && seen.contains ("[Gmail]") && seen.contains ("[Gmail]/Bozze"));
    assert (Mail.CamelMigration.imap_folder_dir (root, "[Gmail]/Bozze")
        == Path.build_filename (root, "folders", "[Gmail]", "subfolders", "Bozze"));

    var files = new GenericArray<string> ();
    Mail.CamelMigration.each_cached (Mail.CamelMigration.imap_folder_dir (root, "INBOX"), (f) => files.add (f));
    assert (files.length == 1 && Path.get_basename (files[0]) == "42");
    wipe (root);
}

void test_delimiter () {
    assert (LetterImap.Client.extract_list_delimiter ("* LIST (\\HasNoChildren) \"/\" \"INBOX\"") == "/");
    assert (LetterImap.Client.extract_list_delimiter ("* LIST (\\HasChildren) \".\" INBOX") == ".");
    assert (LetterImap.Client.extract_list_delimiter ("* LIST () NIL INBOX") == null);
}

void test_m365 () {
    assert (Mail.CamelMigration.m365_encode ("A/B 50% ?") == "A%2fB 50%25 %3f");
    var root = scratch ();
    try {
        FileUtils.set_contents (Path.build_filename (root, "folder-tree"),
            "[##storepriv##]\nDeltaLink=x\n\n[AAMk-inbox]\nDisplayName=Posta in arrivo\n\n"
            + "[AAMk-child]\nDisplayName=Clienti/Nord\nParentId=AAMk-inbox\n\n"
            + "[AAMk-orphan]\nDisplayName=Archivio\nParentId=AAMk-root\n");
    } catch (FileError e) {
        error (e.message);
    }
    var folders = Mail.CamelMigration.m365_folders (root);
    assert (folders.get ("Posta in arrivo") == "AAMk-inbox");
    assert (folders.get ("Posta in arrivo/Clienti%2fNord") == "AAMk-child");
    assert (folders.get ("Archivio") == "AAMk-orphan");
    assert (folders.size () == 3);

    var key = Mail.CamelMigration.m365_cache_key ("AAMkAD-message");
    assert (key.length == 32);
    var file = Mail.CamelMigration.cached_file ("/c/f", key);
    var bucket = Path.get_basename (Path.get_dirname (file));
    assert (bucket == "%02x".printf ((str_hash (key) >> 5) & 0x3f));
    assert (file.has_prefix ("/c/f/cur/"));
    wipe (root);
}

void test_has_cache () {
    assert (!Mail.CamelMigration.has_cache (""));
    assert (!Mail.CamelMigration.has_cache ("../x"));
    assert (!Mail.CamelMigration.has_cache ("no-such-account-example"));
}

void test_store_db () {
    var root = scratch ();
    try {
        var db = Mail.CamelMigration.open_db (root, null);
        var folder = Camel.StoreDBFolderRecord () {
            folder_name = "INBOX",
            version = 1,
            bdata = "4 1700000123 42 0",
        };
        db.write_folder ("INBOX", folder);
        string[] uids = { "7", "8", "9" };
        uint32[] flags = {
            Mail.CamelMigration.FLAG_SEEN,
            Mail.CamelMigration.FLAG_DELETED,
            Mail.CamelMigration.FLAG_FLAGGED | Mail.CamelMigration.FLAG_FOLDER_FLAGGED,
        };
        for (int i = 0; i < uids.length; i++) {
            var record = Camel.StoreDBMessageRecord () {
                folder_id = db.get_folder_id ("INBOX"),
                uid = uids[i],
                flags = flags[i],
                subject = "", from = "a@example.com", to = "b@example.com", cc = "",
                mlist = "", part = "", labels = "", usertags = "", cinfo = "",
                bdata = "", userheaders = "", preview = "",
            };
            db.write_message ("INBOX", record);
        }
        db = null;
        db = Mail.CamelMigration.open_db (root, null);
        assert (Mail.CamelMigration.imap_validity (db, "INBOX") == 1700000123);
        assert (Mail.CamelMigration.imap_validity (db, "Missing") == 0);
        var read = Mail.CamelMigration.uids_with_flags (db, "INBOX");
        assert (read.size () == 3);
        assert ((read.get ("8") & Mail.CamelMigration.FLAG_DELETED) != 0);
        assert ((read.get ("9") & Mail.CamelMigration.FLAG_FOLDER_FLAGGED) != 0);
    } catch (Error e) {
        error (e.message);
    }
    wipe (root);
}

void test_pending_transfers () {
    var key = new KeyFile ();
    key.set_integer ("meta", "version", 1);
    key.set_integer ("meta", "transfers", 3);
    key.set_string ("transfer-0", "account", "acc-a");
    key.set_string ("transfer-0", "from", "INBOX");
    key.set_string ("transfer-0", "destination", "Archive/2026");
    key.set_boolean ("transfer-0", "delete_original", true);
    key.set_string_list ("transfer-0", "uids", { "11", "12" });
    key.set_string ("transfer-1", "account", "acc-b");
    key.set_string ("transfer-1", "from", "INBOX");
    key.set_string ("transfer-1", "destination", "Trash");
    key.set_boolean ("transfer-1", "delete_original", true);
    key.set_string_list ("transfer-1", "uids", { "5" });
    key.set_string ("transfer-2", "account", "acc-a");
    key.set_string ("transfer-2", "from", "Work");
    key.set_string ("transfer-2", "destination", "INBOX");
    key.set_boolean ("transfer-2", "delete_original", false);
    key.set_string_list ("transfer-2", "uids", { "" });
    var path = Path.build_filename (Environment.get_tmp_dir (), "letter-test-pending-%s".printf (Uuid.string_random ()));
    try {
        key.save_to_file (path);
    } catch (Error e) {
        assert_not_reached ();
    }
    var jobs = Mail.CamelMigration.pending_transfers ("acc-a", path);
    FileUtils.remove (path);
    assert (jobs.length == 1); /* the empty one is dropped */
    assert (jobs[0].from == "INBOX" && jobs[0].destination == "Archive/2026");
    assert (jobs[0].delete_original && jobs[0].uids.length == 2 && jobs[0].uids[1] == "12");
    assert (Mail.CamelMigration.pending_transfers ("acc-c", path).length == 0);
}

int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/camel/imap-paths", test_imap_paths);
    Test.add_func ("/camel/delimiter", test_delimiter);
    Test.add_func ("/camel/m365", test_m365);
    Test.add_func ("/camel/has-cache", test_has_cache);
    Test.add_func ("/camel/store-db", test_store_db);
    Test.add_func ("/camel/pending-transfers", test_pending_transfers);
    return Test.run ();
}
