/* Sync coordination pieces that do not need a server: the header lane
 * (priorities, preemption, shutdown on account switch), the classification
 * of refused mutations, and the local crash copy of a message being written.
 * A mistake in the lane parks new mail behind a long walk; in the
 * classification, drops a move made offline or retries a refused one forever;
 * in the crash copy, loses a message. */

using Mail;

Folder folder (string full_name) {
    return new Folder () {
        full_name = full_name,
        name = full_name,
    };
}

void spin_until (ref bool done) {
    var start = get_monotonic_time ();
    while (!done && get_monotonic_time () - start < 5 * TimeSpan.SECOND) {
        if (!MainContext.default ().iteration (false))
            Thread.usleep (1000);
    }
    assert (done);
}

/* Async completions are delivered from the main loop. */
void settle () {
    for (int i = 0; i < 50; i++)
        MainContext.default ().iteration (false);
}

async void take (HeaderLane lane, int priority, string name, GenericArray<string> order) {
    if (yield lane.acquire (priority))
        order.add (name);
    else
        order.add ("refused-" + name);
}

void test_lane_priority () {
    var lane = new HeaderLane ();
    var order = new GenericArray<string> ();
    var done = false;
    take.begin (lane, SyncMode.STARTUP.priority (), "walk", order);
    assert (lane.busy);
    settle ();
    assert (order.length == 1 && order[0] == "walk");
    /* While the walk holds the lane: a walk slice, the timer and a click queue. */
    take.begin (lane, SyncMode.STARTUP.priority (), "walk-2", order);
    take.begin (lane, SyncMode.TIMER.priority (), "timer", order);
    take.begin (lane, SyncMode.FOLDER.priority (), "click", order);
    settle ();
    assert (lane.waiting == 3);
    Idle.add (() => {
        lane.release ();
        Idle.add (() => {
            lane.release ();
            Idle.add (() => {
                lane.release ();
                Idle.add (() => {
                    done = true;
                    return Source.REMOVE;
                });
                return Source.REMOVE;
            });
            return Source.REMOVE;
        });
        return Source.REMOVE;
    });
    spin_until (ref done);
    /* The click first, then the timer, then the walk's next slice. */
    assert (order.length == 4);
    assert (order[1] == "click");
    assert (order[2] == "timer");
    assert (order[3] == "walk-2");
    assert (lane.busy);
    lane.release ();
    assert (!lane.busy);
}

void test_lane_preempt () {
    var lane = new HeaderLane ();
    var order = new GenericArray<string> ();
    take.begin (lane, 0, "walk", order);
    /* A tip is never cut. */
    lane.begin_slice (folder ("Archive"), SyncMode.STARTUP, false, false);
    assert (!lane.preempt ("send"));
    assert (!lane.slice_cancellable.is_cancelled ());
    /* Update Folder is never cut. */
    lane.begin_slice (folder ("Archive"), SyncMode.UPDATE, true, true);
    assert (!lane.preempt ("send"));
    /* An until-done slice of a walk is cut, and says why. */
    lane.begin_slice (folder ("Archive"), SyncMode.STARTUP, true, false);
    assert (lane.preempt ("send"));
    assert (lane.slice_cancellable.is_cancelled ());
    assert (lane.yielded_for == "send");
    lane.release ();
    assert (lane.yielded_for == null);
    assert (!lane.busy);
}

void test_lane_shut () {
    var lane = new HeaderLane ();
    var order = new GenericArray<string> ();
    var done = false;
    take.begin (lane, 0, "old-walk", order);
    settle ();
    lane.begin_slice (folder ("Archive"), SyncMode.STARTUP, true, false);
    var slice = lane.slice_cancellable;
    take.begin (lane, SyncMode.TIMER.priority (), "old-timer", order);
    settle ();
    /* Account switch: the slice is cut as a cancel (not a yield) and the
     * waiter is refused, so the old account's flows stop. */
    lane.shut ();
    assert (slice.is_cancelled ());
    assert (lane.yielded_for == null);
    Idle.add (() => {
        done = true;
        return Source.REMOVE;
    });
    spin_until (ref done);
    assert (order.length == 2);
    assert (order[1] == "refused-old-timer");
}

void test_session_bodies () {
    var session = new SyncSession (new Account ());
    session.queue_bodies (folder ("Inbox"), false);
    session.queue_bodies (folder ("Sent"), false);
    session.queue_bodies (folder ("Inbox"), false);
    assert (session.body_queue.length == 2);
    /* The folder on screen jumps ahead. */
    session.queue_bodies (folder ("Sent"), true);
    assert (session.body_queue[0].full_name == "Sent");
    assert (session.body_queue.length == 2);
    session.retire ();
    assert (!session.alive);
    assert (session.cancellable.is_cancelled ());
    assert (session.body_queue.length == 0);
}

void test_mutation_errors () {
    var refused = new IOError.FAILED ("Graph POST HTTP 403: ErrorAccessDenied");
    assert (MutationErrors.is_permanent (refused));
    assert (MutationErrors.server_answered (refused));
    var bad = new IOError.FAILED ("Graph POST HTTP 400: ErrorInvalidIdMalformed");
    assert (MutationErrors.is_permanent (bad));
    var busy = new IOError.FAILED ("Graph POST HTTP 503: Service Unavailable");
    assert (!MutationErrors.is_permanent (busy));
    assert (MutationErrors.server_answered (busy));
    var throttled = new IOError.FAILED ("Graph PATCH HTTP 429: Too Many Requests");
    assert (!MutationErrors.is_permanent (throttled));
    assert (MutationErrors.server_answered (throttled));
    var token = new IOError.FAILED ("Graph POST HTTP 401: InvalidAuthenticationToken");
    assert (!MutationErrors.is_permanent (token));
    assert (!MutationErrors.server_answered (token));
    /* Offline must never use up the tries: a move made on a plane waits. */
    var offline = new IOError.FAILED ("Error resolving “graph.microsoft.com”: Name or service not known");
    assert (!MutationErrors.is_permanent (offline));
    assert (!MutationErrors.server_answered (offline));
    var imap_no = new LetterImap.Error.PROTOCOL ("UID COPY failed: NO [TRYCREATE] Mailbox doesn't exist");
    assert (MutationErrors.is_permanent (imap_no));
    var imap_io = new LetterImap.Error.IO ("Connection closed");
    assert (!MutationErrors.is_permanent (imap_io));
    assert (!MutationErrors.server_answered (imap_io));
    assert (!MutationErrors.is_permanent (new IOError.CANCELLED ("Cancelled")));
}

void test_compose_recovery () {
    var copy = new ComposeRecovery () {
        id = "compose-test-1",
        account_uid = "acct-1",
        to = "Ada <ada@example.com>",
        cc = "",
        bcc = "",
        subject = "Quarterly notes",
        plain = "First line\nSecond line",
        html = "<p>First line</p><p>Second line</p>",
        high_priority = true,
        is_forward = false,
        reply_message_id = "<parent@example.com>",
    };
    copy.attachments.add (new Attachment () {
        filename = "notes.txt",
        mime_type = "text/plain",
        data = new Bytes ("hello".data),
    });
    try {
        copy.save (true);
        /* A text-only rewrite keeps the attachment written before. */
        copy.plain = "First line\nSecond line\nThird line";
        copy.save (false);
    } catch (Error e) {
        error ("save: %s", e.message);
    }
    var left = ComposeRecovery.leftovers ();
    assert (left.length == 1);
    var back = left[0];
    assert (back.id == "compose-test-1");
    assert (back.account_uid == "acct-1");
    assert (back.to == "Ada <ada@example.com>");
    assert (back.subject == "Quarterly notes");
    assert (back.plain.has_suffix ("Third line"));
    assert (back.high_priority);
    assert (back.reply_message_id == "<parent@example.com>");
    assert (back.reply_uid == null);
    assert (back.thread_parent () != null);
    assert (back.attachments.length == 1);
    assert (back.attachments[0].filename == "notes.txt");
    assert ((string) back.attachments[0].data.get_data () == "hello");
    var content = back.content ();
    assert (content.html == copy.html);
    ComposeRecovery.remove ("compose-test-1");
    assert (ComposeRecovery.leftovers ().length == 0);
    assert (!FileUtils.test (Path.build_filename (ComposeRecovery.dir (), "compose-test-1"), FileTest.EXISTS));
}

int main (string[] args) {
    try {
        var home = DirUtils.make_tmp ("letter-sync-lane-XXXXXX");
        Environment.set_variable ("XDG_DATA_HOME", home, true);
    } catch (Error e) {
        error ("tmp: %s", e.message);
    }
    Test.init (ref args);
    Test.add_func ("/sync/lane-priority", test_lane_priority);
    Test.add_func ("/sync/lane-preempt", test_lane_preempt);
    Test.add_func ("/sync/lane-shut", test_lane_shut);
    Test.add_func ("/sync/session-bodies", test_session_bodies);
    Test.add_func ("/sync/mutation-errors", test_mutation_errors);
    Test.add_func ("/sync/compose-recovery", test_compose_recovery);
    return Test.run ();
}
