/* Mail.PimJournal — calendar (and later contact) changes waiting for the
 * server. Letter applies every change to its own copy at once; the journal
 * keeps what still has to reach Microsoft, on disk, so work goes on offline
 * and survives a restart. Changes to one item are folded together, so a
 * burst of edits costs one request. */

public class Mail.PimOp : Object {
    public string id = "";
    /* "calendar" today; contacts will share the journal. */
    public string domain = "";
    /* "upsert" or "delete". */
    public string action = "";
    public string account_id = "";
    /* Calendar (or contact folder) id on the server. */
    public string container_id = "";
    /* Server id, or a PENDING_PREFIX id for an item not created yet. */
    public string item_id = "";
    /* Fields to send. Members present are sent; absent ones are left alone
     * on the server (create sends whatever is there). */
    public Json.Object fields = new Json.Object ();
    public uint attempts;
    public int64 next_attempt_us;
    public string last_error = "";
    /* Being sent right now: later edits queue behind it, not into it. */
    public bool in_flight;

    public bool is_create {
        get { return this.action == "upsert" && PimJournal.is_pending_id (this.item_id); }
    }
}

public class Mail.PimJournal : Object {
    public const string PENDING_PREFIX = "pending:";

    public signal void changed ();

    private GenericArray<PimOp> ops = new GenericArray<PimOp> ();
    private string? path;

    /* path null: memory only (tests). */
    public PimJournal (string? path) {
        this.path = path;
    }

    public static bool is_pending_id (string id) {
        return id.has_prefix (PENDING_PREFIX);
    }

    public static string new_pending_id () {
        return PENDING_PREFIX + Uuid.string_random ();
    }

    public uint length {
        get { return this.ops.length; }
    }

    public PimOp get_op (uint index) {
        return this.ops[index];
    }

    /* Waiting changes for one item, oldest first. */
    public bool has_item (string domain, string account_id, string item_id) {
        return find_any (domain, account_id, item_id) != null;
    }

    /* Queue a create or update. Fields replace earlier queued values for the
     * same item; the container follows the latest call. */
    public void enqueue_upsert (string domain, string account_id, string container_id, string item_id, Json.Object fields) {
        var open = find_open (domain, account_id, item_id);
        if (open != null && open.action == "upsert") {
            foreach (var member in fields.get_members ())
                open.fields.set_member (member, fields.get_member (member).copy ());
            open.container_id = container_id;
            open.attempts = 0;
            open.next_attempt_us = 0;
            persist ();
            return;
        }
        var op = new PimOp () {
            id = Uuid.string_random (),
            domain = domain,
            action = "upsert",
            account_id = account_id,
            container_id = container_id,
            item_id = item_id,
        };
        foreach (var member in fields.get_members ())
            op.fields.set_member (member, fields.get_member (member).copy ());
        this.ops.add (op);
        persist ();
    }

    /* Queue a delete. An item never created on the server just disappears
     * from the journal; queued updates to it are dropped. */
    public void enqueue_delete (string domain, string account_id, string container_id, string item_id) {
        var open = find_open (domain, account_id, item_id);
        if (open != null) {
            this.ops.remove (open);
            if (is_pending_id (item_id) && find_any (domain, account_id, item_id) == null) {
                persist ();
                return;
            }
        } else if (is_pending_id (item_id) && find_any (domain, account_id, item_id) == null) {
            return;
        }
        this.ops.add (new PimOp () {
            id = Uuid.string_random (),
            domain = domain,
            action = "delete",
            account_id = account_id,
            container_id = container_id,
            item_id = item_id,
        });
        persist ();
    }

    /* The server gave a created item its real id: later changes follow it. */
    public void rekey (string domain, string account_id, string old_id, string new_id) {
        for (uint i = 0; i < this.ops.length; i++) {
            var op = this.ops[i];
            if (op.domain == domain && op.account_id == account_id && op.item_id == old_id)
                op.item_id = new_id;
        }
        persist ();
    }

    /* The account no longer syncs this domain in Letter: what still
     * waited for its server is dropped with Letter's copy. */
    public void drop_account (string account_id) {
        var kept = new GenericArray<PimOp> ();
        for (uint i = 0; i < this.ops.length; i++) {
            if (this.ops[i].account_id != account_id)
                kept.add (this.ops[i]);
        }
        if (kept.length == this.ops.length)
            return;
        this.ops = kept;
        persist ();
    }

    /* Oldest change that may be tried now, or null. Items keep their order:
     * a later change to an item never overtakes an earlier one. */
    public PimOp? next_due (int64 now_us) {
        var blocked = new HashTable<string, bool> (str_hash, str_equal);
        for (uint i = 0; i < this.ops.length; i++) {
            var op = this.ops[i];
            var key = op.domain + "|" + op.account_id + "|" + op.item_id;
            if (blocked.contains (key))
                continue;
            if (!op.in_flight && op.next_attempt_us <= now_us)
                return op;
            blocked.set (key, true);
        }
        return null;
    }

    public void begin (PimOp op) {
        op.in_flight = true;
    }

    public void done (PimOp op) {
        op.in_flight = false;
        this.ops.remove (op);
        persist ();
    }

    /* Try again later: 30 s, doubling up to 15 minutes. */
    public void defer (PimOp op, string error, int64 now_us) {
        op.in_flight = false;
        op.attempts++;
        op.last_error = error;
        var delay = (int64) 30 * 1000000;
        for (uint i = 1; i < op.attempts && delay < (int64) 900 * 1000000; i++)
            delay *= 2;
        op.next_attempt_us = now_us + int64.min (delay, (int64) 900 * 1000000);
        persist ();
    }

    /* Make everything due now (a manual sync, the network came back). */
    public void wake () {
        for (uint i = 0; i < this.ops.length; i++)
            this.ops[i].next_attempt_us = 0;
    }

    private PimOp? find_open (string domain, string account_id, string item_id) {
        for (int i = (int) this.ops.length - 1; i >= 0; i--) {
            var op = this.ops[i];
            if (op.domain == domain && op.account_id == account_id && op.item_id == item_id)
                return op.in_flight ? null : op;
        }
        return null;
    }

    private PimOp? find_any (string domain, string account_id, string item_id) {
        for (uint i = 0; i < this.ops.length; i++) {
            var op = this.ops[i];
            if (op.domain == domain && op.account_id == account_id && op.item_id == item_id)
                return op;
        }
        return null;
    }

    /* ---------- disk ---------- */

    public void load () {
        this.ops = new GenericArray<PimOp> ();
        if (this.path == null || !FileUtils.test (this.path, FileTest.EXISTS))
            return;
        try {
            var parser = new Json.Parser ();
            parser.load_from_file (this.path);
            var root = parser.get_root ();
            if (root == null || root.get_node_type () != Json.NodeType.OBJECT)
                return;
            var obj = root.get_object ();
            if (!obj.has_member ("ops"))
                return;
            foreach (var node in obj.get_array_member ("ops").get_elements ()) {
                if (node.get_node_type () != Json.NodeType.OBJECT)
                    continue;
                var o = node.get_object ();
                var op = new PimOp () {
                    id = text (o, "id"),
                    domain = text (o, "domain"),
                    action = text (o, "action"),
                    account_id = text (o, "account_id"),
                    container_id = text (o, "container_id"),
                    item_id = text (o, "item_id"),
                    last_error = text (o, "last_error"),
                };
                if (o.has_member ("attempts"))
                    op.attempts = (uint) o.get_int_member ("attempts");
                if (o.has_member ("fields") && o.get_member ("fields").get_node_type () == Json.NodeType.OBJECT)
                    op.fields = o.get_object_member ("fields");
                if (op.action != "upsert" && op.action != "delete")
                    continue;
                if (op.domain.length == 0 || op.account_id.length == 0 || op.item_id.length == 0)
                    continue;
                this.ops.add (op);
            }
        } catch (Error e) {
            warning ("Pending changes: %s", e.message);
        }
    }

    private void persist () {
        changed ();
        if (this.path == null)
            return;
        var list = new Json.Array ();
        for (uint i = 0; i < this.ops.length; i++) {
            var op = this.ops[i];
            var o = new Json.Object ();
            o.set_string_member ("id", op.id);
            o.set_string_member ("domain", op.domain);
            o.set_string_member ("action", op.action);
            o.set_string_member ("account_id", op.account_id);
            o.set_string_member ("container_id", op.container_id);
            o.set_string_member ("item_id", op.item_id);
            o.set_int_member ("attempts", op.attempts);
            o.set_string_member ("last_error", op.last_error);
            o.set_object_member ("fields", op.fields);
            list.add_object_element (o);
        }
        var root = new Json.Object ();
        root.set_int_member ("version", 1);
        root.set_array_member ("ops", list);
        var node = new Json.Node (Json.NodeType.OBJECT);
        node.set_object (root);
        var generator = new Json.Generator () { pretty = true };
        generator.set_root (node);
        try {
            DirUtils.create_with_parents (Path.get_dirname (this.path), 0700);
            FileUtils.set_contents (this.path, generator.to_data (null));
        } catch (Error e) {
            warning ("Pending changes: %s", e.message);
        }
    }

    private static string text (Json.Object o, string member) {
        if (!o.has_member (member) || o.get_member (member).get_node_type () != Json.NodeType.VALUE)
            return "";
        return o.get_string_member (member) ?? "";
    }
}
