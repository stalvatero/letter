/* Pending calendar/contact changes: folding, ordering, ids, disk. */

Json.Object fields (string title) {
    var o = new Json.Object ();
    o.set_string_member ("title", title);
    return o;
}

void test_fold_updates () {
    var j = new Mail.PimJournal (null);
    j.enqueue_upsert ("calendar", "a", "cal", "e1", fields ("One"));
    var more = fields ("Two");
    more.set_string_member ("kind", "call");
    j.enqueue_upsert ("calendar", "a", "cal", "e1", more);
    assert (j.length == 1);
    var op = j.get_op (0);
    assert (op.fields.get_string_member ("title") == "Two");
    assert (op.fields.get_string_member ("kind") == "call");
    assert (!op.is_create);
}

void test_delete_unsent_create () {
    var j = new Mail.PimJournal (null);
    var id = Mail.PimJournal.new_pending_id ();
    j.enqueue_upsert ("calendar", "a", "cal", id, fields ("New"));
    assert (j.get_op (0).is_create);
    j.enqueue_delete ("calendar", "a", "cal", id);
    assert (j.length == 0);
}

void test_delete_replaces_update () {
    var j = new Mail.PimJournal (null);
    j.enqueue_upsert ("calendar", "a", "cal", "e1", fields ("One"));
    j.enqueue_delete ("calendar", "a", "cal", "e1");
    assert (j.length == 1);
    assert (j.get_op (0).action == "delete");
}

void test_in_flight_create () {
    var j = new Mail.PimJournal (null);
    var id = Mail.PimJournal.new_pending_id ();
    j.enqueue_upsert ("calendar", "a", "cal", id, fields ("New"));
    var create = j.next_due (0);
    j.begin (create);
    /* Edit while the create is on the wire: queued behind, not merged. */
    j.enqueue_upsert ("calendar", "a", "cal", id, fields ("Renamed"));
    assert (j.length == 2);
    assert (create.fields.get_string_member ("title") == "New");
    /* The update waits for the create. */
    assert (j.next_due (0) == null);
    j.rekey ("calendar", "a", id, "server-1");
    j.done (create);
    var update = j.next_due (0);
    assert (update != null && update.item_id == "server-1" && !update.is_create);
    assert (update.fields.get_string_member ("title") == "Renamed");
}

void test_delete_during_create () {
    var j = new Mail.PimJournal (null);
    var id = Mail.PimJournal.new_pending_id ();
    j.enqueue_upsert ("calendar", "a", "cal", id, fields ("New"));
    var create = j.next_due (0);
    j.begin (create);
    j.enqueue_delete ("calendar", "a", "cal", id);
    assert (j.length == 2);
    j.rekey ("calendar", "a", id, "server-2");
    j.done (create);
    var del = j.next_due (0);
    assert (del.action == "delete" && del.item_id == "server-2");
}

void test_defer_and_order () {
    var j = new Mail.PimJournal (null);
    j.enqueue_upsert ("calendar", "a", "cal", "e1", fields ("One"));
    j.enqueue_upsert ("calendar", "a", "cal", "e2", fields ("Two"));
    var first = j.next_due (0);
    assert (first.item_id == "e1");
    j.begin (first);
    j.defer (first, "offline", 0);
    assert (first.next_attempt_us == (int64) 30 * 1000000);
    /* e1 waits; e2 is independent and goes. */
    assert (j.next_due (0).item_id == "e2");
    j.defer (first, "offline", 0);
    assert (first.next_attempt_us == (int64) 60 * 1000000);
    j.wake ();
    assert (j.next_due (0).item_id == "e1");
}

/* An account's calendars or contacts turned off in Letter. */
void test_drop_account () {
    var j = new Mail.PimJournal (null);
    j.enqueue_upsert ("calendar", "a", "cal", "e1", fields ("One"));
    j.enqueue_upsert ("calendar", "b", "cal", "e2", fields ("Two"));
    j.enqueue_delete ("calendar", "a", "cal", "e3");
    j.drop_account ("a");
    assert (j.length == 1);
    assert (j.get_op (0).account_id == "b");
    j.drop_account ("missing");
    assert (j.length == 1);
}

void test_disk () {
    var dir = DirUtils.make_tmp ("letter-journal-XXXXXX");
    var path = Path.build_filename (dir, "pending.json");
    var j = new Mail.PimJournal (path);
    j.enqueue_upsert ("calendar", "a", "cal", "e1", fields ("Saved"));
    j.enqueue_delete ("calendar", "a", "cal", "e9");
    var k = new Mail.PimJournal (path);
    k.load ();
    assert (k.length == 2);
    assert (k.get_op (0).fields.get_string_member ("title") == "Saved");
    assert (k.get_op (1).action == "delete");
    FileUtils.remove (path);
    DirUtils.remove (dir);
}

int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/pim-journal/fold-updates", test_fold_updates);
    Test.add_func ("/pim-journal/delete-unsent-create", test_delete_unsent_create);
    Test.add_func ("/pim-journal/delete-replaces-update", test_delete_replaces_update);
    Test.add_func ("/pim-journal/in-flight-create", test_in_flight_create);
    Test.add_func ("/pim-journal/delete-during-create", test_delete_during_create);
    Test.add_func ("/pim-journal/defer-and-order", test_defer_and_order);
    Test.add_func ("/pim-journal/drop-account", test_drop_account);
    Test.add_func ("/pim-journal/disk", test_disk);
    return Test.run ();
}
