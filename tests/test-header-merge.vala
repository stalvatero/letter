/* Header-list merges in the Letter engines. These decide what the user sees
 * after a tip / delta round, so a mistake here hides or duplicates mail. */

using Mail;

Message msg (string uid, int64 date, string subject = "s") {
    return new Message () {
        uid = uid,
        date = date,
        subject = subject,
        from = "Mario",
        to = "Anna",
    };
}

int index_of_uid (GenericArray<Message> list, string uid) {
    for (uint i = 0; i < list.length; i++) {
        if (list[i].uid == uid)
            return (int) i;
    }
    return -1;
}

/* ---- IMAP ---- */

void test_imap_tip_keeps_older () {
    var previous = new GenericArray<Message> ();
    previous.add (msg ("10", 1000));
    previous.add (msg ("9", 900));
    previous.add (msg ("8", 800));
    var tip = new GenericArray<Message> ();
    tip.add (msg ("11", 1100));
    tip.add (msg ("10", 1000));

    var merged = ImapMailBackend.merge_tip_into_previous (previous, tip);
    assert (merged.length == 4);
    assert (merged[0].uid == "11");
    assert (index_of_uid (merged, "8") >= 0);
    assert (index_of_uid (merged, "9") >= 0);
}

void test_imap_tip_keeps_paperclip_and_preview () {
    var old = msg ("10", 1000);
    old.has_attachment = true;
    old.preview = "Anteprima";
    var previous = new GenericArray<Message> ();
    previous.add (old);

    var fresh = msg ("10", 1000);
    fresh.seen = true;
    var tip = new GenericArray<Message> ();
    tip.add (fresh);

    var merged = ImapMailBackend.merge_tip_into_previous (previous, tip);
    assert (merged.length == 1);
    assert (merged[0].seen);
    assert (merged[0].has_attachment);
    assert (merged[0].preview == "Anteprima");
}

void test_imap_placeholder_survives_until_server_copy () {
    var sent = msg ("local-sent-1765271437000000", 2000, "Offerta");
    sent.outgoing = true;
    var previous = new GenericArray<Message> ();
    previous.add (sent);

    /* Server Sent list has not caught up yet. */
    var live = new GenericArray<Message> ();
    live.add (msg ("50", 1500, "Altro"));
    var kept = ImapMailBackend.retain_local_placeholders (live, previous);
    assert (kept.length == 2);
    assert (kept[0].uid == sent.uid);

    /* Server copy arrives (same Message-ID) — the placeholder retires. */
    sent.msgid_hash = 42;
    var server = msg ("51", 2003, "Offerta");
    server.outgoing = true;
    server.msgid_hash = 42;
    var live2 = new GenericArray<Message> ();
    live2.add (server);
    live2.add (msg ("50", 1500, "Altro"));
    var after = ImapMailBackend.retain_local_placeholders (live2, previous);
    assert (after.length == 2);
    assert (index_of_uid (after, sent.uid) < 0);
}

/* ---- Graph ---- */

void test_graph_delta_removes_only_listed () {
    var base_list = new GenericArray<Message> ();
    base_list.add (msg ("A", 300));
    base_list.add (msg ("B", 200));
    base_list.add (msg ("C", 100));
    var removed = new GenericArray<string> ();
    removed.add ("B");
    removed.add ("not-here");

    var merged = GraphMailBackend.apply_delta_merge (base_list, new GenericArray<Message> (), removed);
    assert (merged.length == 2);
    assert (index_of_uid (merged, "A") >= 0);
    assert (index_of_uid (merged, "C") >= 0);
}

void test_graph_delta_partial_update_keeps_fields () {
    var prior = msg ("A", 300, "Fattura dicembre");
    prior.from = "Ufficio";
    prior.preview = "In allegato";
    var base_list = new GenericArray<Message> ();
    base_list.add (prior);

    /* A later delta page carries only isRead. */
    var change = new Message () { uid = "A", seen = true };
    change.graph_fields = LetterGraph.HeaderField.PARSED | LetterGraph.HeaderField.SEEN;
    var upserts = new GenericArray<Message> ();
    upserts.add (change);

    var merged = GraphMailBackend.apply_delta_merge (base_list, upserts, new GenericArray<string> ());
    assert (merged.length == 1);
    assert (merged[0].seen);
    assert (merged[0].subject == "Fattura dicembre");
    assert (merged[0].from == "Ufficio");
    assert (merged[0].preview == "In allegato");
    assert (merged[0].date == 300);
}

void test_graph_delta_adds_new () {
    var base_list = new GenericArray<Message> ();
    base_list.add (msg ("A", 300));
    var upserts = new GenericArray<Message> ();
    upserts.add (msg ("N", 400));
    var merged = GraphMailBackend.apply_delta_merge (base_list, upserts, new GenericArray<string> ());
    assert (merged.length == 2);
    assert (index_of_uid (merged, "N") >= 0);
}

void test_graph_delta_null_base () {
    var upserts = new GenericArray<Message> ();
    upserts.add (msg ("N", 400));
    var merged = GraphMailBackend.apply_delta_merge (null, upserts, new GenericArray<string> ());
    assert (merged.length == 1);
}

void test_graph_tip_keeps_older_and_attachment () {
    var old = msg ("A", 300);
    old.has_attachment = true;
    var previous = new GenericArray<Message> ();
    previous.add (old);
    previous.add (msg ("B", 200));

    var incoming = new GenericArray<Message> ();
    var fresh = msg ("A", 300);
    fresh.seen = true;
    incoming.add (fresh);
    incoming.add (msg ("Z", 500));

    var merged = GraphMailBackend.merge_tip_into_previous (previous, incoming);
    assert (merged.length == 3);
    assert (index_of_uid (merged, "B") >= 0);
    var a = merged[index_of_uid (merged, "A")];
    assert (a.seen);
    assert (a.has_attachment);
}

int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/merge/imap/tip-keeps-older", test_imap_tip_keeps_older);
    Test.add_func ("/merge/imap/tip-keeps-paperclip-preview", test_imap_tip_keeps_paperclip_and_preview);
    Test.add_func ("/merge/imap/placeholder-until-server-copy", test_imap_placeholder_survives_until_server_copy);
    Test.add_func ("/merge/graph/delta-removes-only-listed", test_graph_delta_removes_only_listed);
    Test.add_func ("/merge/graph/delta-partial-keeps-fields", test_graph_delta_partial_update_keeps_fields);
    Test.add_func ("/merge/graph/delta-adds-new", test_graph_delta_adds_new);
    Test.add_func ("/merge/graph/delta-null-base", test_graph_delta_null_base);
    Test.add_func ("/merge/graph/tip-keeps-older-attachment", test_graph_tip_keeps_older_and_attachment);
    return Test.run ();
}
