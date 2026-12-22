/* Mail sync coordination for the account on screen.
 *
 * One SyncSession lives while an account is selected. Switching account
 * retires it: every flow started for the old account sees `alive == false`
 * at its next check and stops, and nothing it does afterwards can touch the
 * new account's state (the old flags live on the old object).
 *
 * Header work for the account goes through one HeaderLane: one header slice
 * at a time (a tip, or one until-done chunk). Waiters are served by
 * priority, so a folder click or the timer gets in between two slices of a
 * long first walk instead of waiting for the whole walk.
 *
 * See the sync schema document for the full flow (I1–I5, priorities).
 */

namespace Mail {
    /* Which flow asked for a header align. Decides tip versus until-done;
     * never read a log label for that. */
    public enum SyncMode {
        STARTUP, /* I1 — app start / first selection: full cascade */
        TIMER,   /* I3 — sync timer and F5: Inbox tree tip */
        FOLDER,  /* I4 — folder click */
        UPDATE;  /* Update Folder — until-done, not preempted */

        public string label () {
            switch (this) {
                case STARTUP:
                    return "startup sync";
                case TIMER:
                    return "scheduled sync";
                case FOLDER:
                    return "folder sync";
                default:
                    return "update folder";
            }
        }

        /* Lane priority: higher goes first. Send and an opened message sit
         * above all of these (they preempt or hold the lane, see Window). */
        public int priority () {
            switch (this) {
                case UPDATE:
                    return 3;
                case FOLDER:
                    return 2;
                case TIMER:
                    return 1;
                default:
                    return 0;
            }
        }
    }

    public enum AlignResult {
        DONE,       /* headers match the server (tip or finished walk) */
        FAILED,     /* the server or network refused; error shown if useful */
        CANCELLED,  /* account switched, window closing: stop quietly */
        PENDING,    /* queued moves/flags still wait for this folder: skipped */
        OPEN;       /* a delta is still open; try again on the next pass */
    }
}

public class Mail.HeaderLane : Object {
    private class Waiter {
        public int priority;
        public uint64 seq;
        public bool granted;
        public SourceFunc callback;
    }

    private GenericArray<Waiter> waiters = new GenericArray<Waiter> ();
    private uint64 next_seq;

    public bool busy { get; private set; }
    /* The slice holding the lane — for logs, preemption and the reader. */
    public string? folder_name;
    public string? folder_full_name;
    public Cancellable? slice_cancellable;
    public bool until_done;
    public bool user_force;
    public SyncMode mode;
    /* Set when send or an opened message cut an until-done slice: the
     * slice's owner resumes from the saved page, it is not a failure. */
    public string? yielded_for;

    public uint waiting {
        get { return this.waiters.length; }
    }

    /* Wait for the lane. False when the lane was shut (session retired). */
    public async bool acquire (int priority) {
        if (!this.busy && this.waiters.length == 0) {
            this.busy = true;
            return true;
        }
        var waiter = new Waiter () {
            priority = priority,
            seq = this.next_seq++,
            granted = false,
        };
        waiter.callback = acquire.callback;
        this.waiters.add (waiter);
        yield;
        return waiter.granted;
    }

    public void begin_slice (Folder folder, SyncMode mode, bool until_done, bool user_force) {
        this.folder_name = folder.name;
        this.folder_full_name = folder.full_name;
        this.mode = mode;
        this.until_done = until_done;
        this.user_force = user_force;
        this.yielded_for = null;
        this.slice_cancellable = new Cancellable ();
    }

    /* Hand the lane to the highest-priority waiter (oldest first). */
    public void release () {
        this.folder_name = null;
        this.folder_full_name = null;
        this.slice_cancellable = null;
        this.until_done = false;
        this.user_force = false;
        this.yielded_for = null;
        this.busy = false;
        if (this.waiters.length == 0)
            return;
        uint best = 0;
        for (uint i = 1; i < this.waiters.length; i++) {
            var w = this.waiters[i];
            var b = this.waiters[best];
            if (w.priority > b.priority || (w.priority == b.priority && w.seq < b.seq))
                best = i;
        }
        var next = this.waiters[best];
        this.waiters.remove_index (best);
        next.granted = true;
        this.busy = true;
        Idle.add (() => {
            next.callback ();
            return Source.REMOVE;
        });
    }

    /* Cut an until-done slice so send or an opened message goes first. The
     * owner keeps every page already saved and continues afterwards. A tip
     * or a manual Update Folder is left alone. */
    public bool preempt (string why) {
        if (!this.busy || !this.until_done || this.user_force)
            return false;
        if (this.slice_cancellable == null || this.slice_cancellable.is_cancelled ())
            return false;
        this.yielded_for = why;
        this.slice_cancellable.cancel ();
        return true;
    }

    /* Session retired: cut the slice and wake every waiter with a refusal. */
    public void shut () {
        this.yielded_for = null;
        this.slice_cancellable?.cancel ();
        var pending = this.waiters;
        this.waiters = new GenericArray<Waiter> ();
        for (uint i = 0; i < pending.length; i++) {
            var w = pending[i];
            w.granted = false;
            Idle.add (() => {
                w.callback ();
                return Source.REMOVE;
            });
        }
    }
}

public class Mail.SyncSession : Object {
    public Account account;
    public bool alive = true;
    public Cancellable cancellable = new Cancellable ();
    public HeaderLane lane = new HeaderLane ();

    /* I1 is the full cascade; it also resumes an interrupted one. */
    public bool walk_running;
    /* I3: a request during a pass runs one more pass right after. */
    public bool timer_running;
    public bool timer_again;
    public bool timer_again_force;
    public bool update_running;
    /* I4: the newest click wins; older clicks give up while waiting. */
    public uint folder_serial;
    public int folder_syncs;
    /* Folders that failed during this session: a folder the server keeps
     * refusing must not hold the walk forever. */
    public HashTable<string, uint> folder_failures = new HashTable<string, uint> (str_hash, str_equal);

    /* Body lane: folders whose recent bodies to download, front first. */
    public GenericArray<Folder> body_queue = new GenericArray<Folder> ();
    public bool bodies_running;
    public Cancellable bodies_cancellable = new Cancellable ();

    public SyncSession (Account account) {
        this.account = account;
    }

    public void retire () {
        if (!this.alive)
            return;
        this.alive = false;
        this.cancellable.cancel ();
        this.bodies_cancellable.cancel ();
        this.lane.shut ();
        this.body_queue = new GenericArray<Folder> ();
    }

    /* Any header flow running or queued for this account. */
    public bool header_work () {
        return this.lane.busy || this.lane.waiting > 0 || this.walk_running
            || this.timer_running || this.folder_syncs > 0 || this.update_running;
    }

    /* Queue a folder's bodies. front: the folder on screen goes first. */
    public void queue_bodies (Folder folder, bool front) {
        for (uint i = 0; i < this.body_queue.length; i++) {
            if (this.body_queue[i].full_name != folder.full_name)
                continue;
            if (!front || i == 0)
                return;
            this.body_queue.remove_index (i);
            break;
        }
        if (front)
            this.body_queue.insert (0, folder);
        else
            this.body_queue.add (folder);
    }
}
