/* Soft-mutation registry of the Letter engines (pending-imap / pending-graph).
 * Moves and flag changes are applied to the cache first and queued for the
 * server; the queue survives a quit or crash in a keyfile. A mistake here
 * resurrects moved mail, hides mail that was only copied, or drops a change
 * the user already sees on screen. */

using Mail;

string account_id;
Account account;

Folder folder (string full_name, string name) {
    return new Folder () {
        full_name = full_name,
        name = name,
    };
}

Folder inbox () {
    return folder ("INBOX", "Inbox");
}

Folder archive () {
    return folder ("Archive", "Archive");
}

Folder work () {
    return folder ("Work", "Work");
}

GenericArray<string> uids (string csv) {
    var out = new GenericArray<string> ();
    foreach (var part in csv.split (","))
        out.add (part);
    return out;
}

GenericArray<Message> messages (string csv) {
    var out = new GenericArray<Message> ();
    foreach (var part in csv.split (","))
        out.add (new Message () { uid = part });
    return out;
}

string visible (GenericArray<Message> list) {
    var parts = new string[list.length];
    for (uint i = 0; i < list.length; i++)
        parts[i] = list[i].uid;
    return string.joinv (",", parts);
}

string registry_path (string name) {
    return Path.build_filename (
        Environment.get_user_data_dir (),
        "letter",
        "mutation-registry",
        name
    );
}

void reset_registry () {
    FileUtils.remove (registry_path ("pending-imap"));
    FileUtils.remove (registry_path ("pending-graph"));
}

KeyFile read_registry (string name) {
    var key = new KeyFile ();
    try {
        key.load_from_file (registry_path (name), KeyFileFlags.NONE);
    } catch (Error e) {
        error ("registry %s: %s", name, e.message);
    }
    return key;
}

string hidden_moves (MailBackend backend) {
    var parts = new GenericArray<string> ();
    backend.foreach_queued_move_hide ((acc, from, uid) => {
        parts.add ("%s:%s".printf (from.full_name, uid));
    });
    var arr = new string[parts.length];
    for (uint i = 0; i < parts.length; i++)
        arr[i] = parts[i];
    return string.joinv (",", arr);
}

/* ---- shared scenarios, run against both engines ---- */

delegate MailBackend BackendFactory ();

void queue_mixed (MailBackend backend) {
    backend.set_uids_seen.begin (account, inbox (), uids ("1,2"), true);
    backend.set_uids_flagged.begin (account, inbox (), uids ("3"), true);
    backend.enqueue_move_messages (account, inbox (), archive (), uids ("10,11"), null);
    backend.enqueue_copy_messages (account, inbox (), work (), uids ("20"), null);
}

void check_roundtrip (BackendFactory make, string file) {
    reset_registry ();
    var before = make ();
    queue_mixed (before);
    before.persist_mutation_registry_now ();
    assert (FileUtils.test (registry_path (file), FileTest.IS_REGULAR));

    var after = make ();
    assert (after.load_mutation_registry () == 4);
    assert (after.has_pending_local_flushes ());
    assert (after.folder_has_pending_flags (account, inbox ()));
    assert (!after.folder_has_pending_flags (account, archive ()));
    /* Only the move hides its source rows. */
    assert (hidden_moves (after) == "INBOX:10,INBOX:11");
}

/* A queued copy must leave the original in place, before and after restart. */
void check_copy_keeps_source (BackendFactory make) {
    reset_registry ();
    var before = make ();
    queue_mixed (before);
    assert (visible (before.without_retired_moves (account, inbox (), messages ("1,10,11,20"))) == "1,20");
    before.persist_mutation_registry_now ();

    var after = make ();
    after.load_mutation_registry ();
    assert (visible (after.without_retired_moves (account, inbox (), messages ("1,10,11,20"))) == "1,20");
}

void check_merge (BackendFactory make, string file) {
    reset_registry ();
    var backend = make ();
    backend.set_uids_seen.begin (account, inbox (), uids ("1,2"), true);
    backend.set_uids_seen.begin (account, inbox (), uids ("2,3"), true);
    backend.enqueue_move_messages (account, inbox (), archive (), uids ("10"), null);
    backend.enqueue_move_messages (account, inbox (), archive (), uids ("10,11"), null);
    /* Opposite direction is a different job, not a merge. */
    backend.set_uids_seen.begin (account, inbox (), uids ("4"), false);
    backend.persist_mutation_registry_now ();

    var key = read_registry (file);
    try {
        assert (key.get_integer ("meta", "flags") == 2);
        assert (key.get_integer ("meta", "transfers") == 1);
        assert (string.joinv (",", key.get_string_list ("flag-0", "uids")) == "1,2,3");
        assert (string.joinv (",", key.get_string_list ("flag-1", "uids")) == "4");
        assert (string.joinv (",", key.get_string_list ("transfer-0", "uids")) == "10,11");
    } catch (Error e) {
        error ("%s", e.message);
    }
}

void check_cancel_restores (BackendFactory make, string file) {
    reset_registry ();
    var backend = make ();
    backend.enqueue_move_messages (account, inbox (), archive (), uids ("10,11"), null);
    backend.persist_mutation_registry_now ();
    assert (FileUtils.test (registry_path (file), FileTest.IS_REGULAR));

    backend.cancel_queued_moves (account, inbox (), archive (), uids ("10"));
    assert (visible (backend.without_retired_moves (account, inbox (), messages ("10,11"))) == "10");
    backend.cancel_queued_moves (account, inbox (), archive (), uids ("11"));
    assert (visible (backend.without_retired_moves (account, inbox (), messages ("10,11"))) == "10,11");
    assert (!backend.has_pending_local_flushes ());

    /* An empty queue removes the file instead of writing an empty one. */
    backend.persist_mutation_registry_now ();
    assert (!FileUtils.test (registry_path (file), FileTest.EXISTS));
}

void check_unknown_account (BackendFactory make, string file) {
    reset_registry ();
    var key = new KeyFile ();
    key.set_integer ("meta", "version", 1);
    key.set_integer ("meta", "flags", 0);
    key.set_integer ("meta", "transfers", 1);
    key.set_string ("transfer-0", "account", "removed-account");
    key.set_string ("transfer-0", "from", "INBOX");
    key.set_string ("transfer-0", "from_name", "Inbox");
    key.set_string ("transfer-0", "destination", "Archive");
    key.set_string ("transfer-0", "destination_name", "Archive");
    key.set_boolean ("transfer-0", "delete_original", true);
    key.set_string_list ("transfer-0", "uids", { "10" });
    try {
        DirUtils.create_with_parents (Path.get_dirname (registry_path (file)), 0700);
        key.save_to_file (registry_path (file));
    } catch (Error e) {
        error ("%s", e.message);
    }

    var backend = make ();
    assert (backend.load_mutation_registry () == 0);
    assert (!backend.has_pending_local_flushes ());
}

void check_corrupt_file (BackendFactory make, string file, string warning_glob) {
    reset_registry ();
    DirUtils.create_with_parents (Path.get_dirname (registry_path (file)), 0700);
    try {
        FileUtils.set_contents (registry_path (file), "[[[ not a key file\n\0garbage");
    } catch (Error e) {
        error ("%s", e.message);
    }
    var backend = make ();
    Test.expect_message (null, LogLevelFlags.LEVEL_WARNING, warning_glob);
    assert (backend.load_mutation_registry () == 0);
    Test.assert_expected_messages ();
    assert (!backend.has_pending_local_flushes ());
}

void check_load_once (BackendFactory make) {
    reset_registry ();
    var before = make ();
    before.enqueue_move_messages (account, inbox (), archive (), uids ("10"), null);
    before.persist_mutation_registry_now ();

    /* A second load must not queue the same jobs twice. */
    var after = make ();
    assert (after.load_mutation_registry () == 1);
    assert (after.load_mutation_registry () == 0);
    assert (hidden_moves (after) == "INBOX:10");
}

void delete_tree (File dir) {
    try {
        var children = dir.enumerate_children (FileAttribute.STANDARD_NAME + "," + FileAttribute.STANDARD_TYPE, FileQueryInfoFlags.NOFOLLOW_SYMLINKS);
        FileInfo? info;
        while ((info = children.next_file ()) != null) {
            var child = dir.get_child (info.get_name ());
            if (info.get_file_type () == FileType.DIRECTORY)
                delete_tree (child);
            else
                child.delete ();
        }
    } catch (Error e) {
    }
    try {
        dir.delete ();
    } catch (Error e) {
    }
}

MailBackend make_imap () {
    return new ImapMailBackend ();
}

MailBackend make_graph () {
    return new GraphMailBackend ();
}

int main (string[] args) {
    /* Registry and identity catalog live under XDG dirs: point them at a
     * throwaway tree before GLib caches the real ones. */
    string tmp;
    try {
        tmp = DirUtils.make_tmp ("letter-registry-XXXXXX");
    } catch (FileError e) {
        error ("%s", e.message);
    }
    Environment.set_variable ("XDG_DATA_HOME", Path.build_filename (tmp, "data"), true);
    Environment.set_variable ("XDG_CONFIG_HOME", Path.build_filename (tmp, "config"), true);
    Environment.set_variable ("XDG_CACHE_HOME", Path.build_filename (tmp, "cache"), true);

    Test.init (ref args);

    var catalog = new IdentityCatalog ();
    var acc = catalog.add_imap (
        "anna@example.com", "Anna", "anna@example.com",
        "imap.example.com", 993, true, "smtp.example.com", 465, true
    );
    try {
        catalog.save ();
    } catch (Error e) {
        error ("catalog: %s", e.message);
    }
    account_id = acc.id;
    account = acc.to_account ();

    Test.add_func ("/registry/imap/roundtrip", () => check_roundtrip (make_imap, "pending-imap"));
    Test.add_func ("/registry/imap/copy-keeps-source", () => check_copy_keeps_source (make_imap));
    Test.add_func ("/registry/imap/merge", () => check_merge (make_imap, "pending-imap"));
    Test.add_func ("/registry/imap/cancel-restores", () => check_cancel_restores (make_imap, "pending-imap"));
    Test.add_func ("/registry/imap/unknown-account", () => check_unknown_account (make_imap, "pending-imap"));
    Test.add_func ("/registry/imap/corrupt-file", () => check_corrupt_file (make_imap, "pending-imap", "*registry read*"));
    Test.add_func ("/registry/imap/load-once", () => check_load_once (make_imap));

    Test.add_func ("/registry/graph/roundtrip", () => check_roundtrip (make_graph, "pending-graph"));
    Test.add_func ("/registry/graph/copy-keeps-source", () => check_copy_keeps_source (make_graph));
    Test.add_func ("/registry/graph/merge", () => check_merge (make_graph, "pending-graph"));
    Test.add_func ("/registry/graph/cancel-restores", () => check_cancel_restores (make_graph, "pending-graph"));
    Test.add_func ("/registry/graph/unknown-account", () => check_unknown_account (make_graph, "pending-graph"));
    Test.add_func ("/registry/graph/corrupt-file", () => check_corrupt_file (make_graph, "pending-graph", "*registry read*"));
    Test.add_func ("/registry/graph/load-once", () => check_load_once (make_graph));

    var status = Test.run ();
    delete_tree (File.new_for_path (tmp));
    return status;
}
