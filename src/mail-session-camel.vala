/* Mail.MailSession — Message-ID thread refs, remote counts, the Camel access gate and cancellables. */

public partial class Mail.MailSession {
    /* Matches camel_search_util_hash_message_id / FolderSearch.util_hash_message_id
     * (first 8 bytes of MD5), so conversation threading stays compatible. */
    private static uint64 hash_message_id (string message_id, bool needs_decode) {
        string text = message_id;
        if (needs_decode) {
            var decoded = Camel.header_msgid_decode (message_id);
            if (decoded != null && decoded.length > 0)
                text = decoded;
        }
        return hash_message_id_raw (text);
    }

    public static uint64[] msgid_refs_from_raw_headers (string? in_reply_to, string? references) {
        return hashes_from_id_headers (in_reply_to, references);
    }

    /* Parent Message-ID plus every ancestor already known. A local sent copy
     * often has no raw Message-ID until the folder is aligned; the hash chain
     * is what keeps the next reply or forward in the conversation. */
    public static uint64[] thread_refs_for_reply (MessageContent? reply_of) {
        if (reply_of == null)
            return {};
        var seen = new HashTable<string, uint8> (str_hash, str_equal);
        var list = new Array<uint64> ();
        if (reply_of.ancestor_refs != null) {
            for (uint i = 0; i < reply_of.ancestor_refs.length; i++)
                append_msgid_ref (list, seen, reply_of.ancestor_refs[i]);
        }
        var header = msgid_refs_from_raw_headers (reply_of.in_reply_to, reply_of.references);
        for (uint i = 0; i < header.length; i++)
            append_msgid_ref (list, seen, header[i]);
        append_msgid_ref (list, seen, hash_message_id_raw (reply_of.message_id));
        return msgid_ref_list_copy (list);
    }

    public static uint64[] union_msgid_refs (uint64[]? a, uint64[]? b) {
        var seen = new HashTable<string, uint8> (str_hash, str_equal);
        var list = new Array<uint64> ();
        if (a != null) {
            for (uint i = 0; i < a.length; i++)
                append_msgid_ref (list, seen, a[i]);
        }
        if (b != null) {
            for (uint i = 0; i < b.length; i++)
                append_msgid_ref (list, seen, b[i]);
        }
        return msgid_ref_list_copy (list);
    }

    public static void apply_reply_thread (Message message, MessageContent? reply_of) {
        if (reply_of == null)
            return;
        var refs = thread_refs_for_reply (reply_of);
        if (refs.length > 0)
            message.msgid_refs = union_msgid_refs (message.msgid_refs, refs);
        if (message.conversation_key == null || message.conversation_key.length == 0) {
            var key = conversation_key_from_raw_headers (
                reply_of.conversation_id, null, reply_of.thread_index
            );
            if (key != null && key.length > 0)
                message.conversation_key = key;
        }
    }

    private static void append_msgid_ref (
        Array<uint64> list,
        HashTable<string, uint8> seen,
        uint64 hash
    ) {
        if (hash == 0)
            return;
        var key = hash.to_string ();
        if (seen.contains (key))
            return;
        seen.set (key, 1);
        list.append_val (hash);
    }

    private static uint64[] msgid_ref_list_copy (Array<uint64> list) {
        if (list.length == 0)
            return {};
        var copy = new uint64[list.length];
        for (uint i = 0; i < list.length; i++)
            copy[i] = list.index (i);
        return copy;
    }

    public static string? conversation_key_from_raw_headers (
        string? conversation_id,
        string? gm_thrid,
        string? thread_index
    ) {
        return conversation_key_from_headers (conversation_id, gm_thrid, thread_index);
    }

    /** Camel-free Message-ID hash for ImapMailBackend (same MD5 truncation). */
    public static uint64 hash_message_id_raw (string? message_id) {
        if (message_id == null)
            return 0;
        var text = message_id.strip ();
        if (text.length == 0)
            return 0;
        var lt = text.index_of_char ('<');
        var gt = text.index_of_char ('>');
        if (lt >= 0 && gt > lt)
            text = text.substring (lt, gt - lt + 1);
        if (text.length == 0)
            return 0;

        var checksum = new Checksum (ChecksumType.MD5);
        checksum.update (text.data, text.length);
        uint8[] digest = new uint8[16];
        size_t digest_len = digest.length;
        checksum.get_digest (digest, ref digest_len);
        uint64 hash = 0;
        Memory.copy (&hash, digest, sizeof (uint64));
        return hash;
    }

    public static bool folder_is_heavy (Folder folder) {
        /* Role in the mailbox tree (IMAP/Graph special use), NOT size.
         * Size-based behaviour uses HEADER_LIST_LARGE / folder_is_large. */
        return folder.is_archive_mailbox
            || folder.kind == FolderKind.JUNK
            || folder.kind == FolderKind.TRASH;
    }

    /* Camel folder summary size (local SQLite / on-disk UIDs). Does not hit the
     * network — used to detect Letter header-list caches that lag behind Camel. */
    public async int local_uid_count (
        Account account,
        Folder folder,
        Cancellable? cancellable = null
    ) throws Error {
        if (folder.is_virtual_view)
            return 0;
        var camel_folder = yield open_camel_folder (account, folder, cancellable);
        yield enter_camel (false);
        try {
            return (int) folder_list_uids (camel_folder).length;
        } finally {
            leave_camel (false);
        }
    }

    public bool peek_folder_remote_counts (
        Account account,
        Folder folder,
        out int total,
        out int unread
    ) {
        total = -1;
        unread = -1;
        return false;
    }

    public async bool remote_counts_differ (
        Account account,
        Folder folder,
        int local_total,
        int local_unread,
        Cancellable? cancellable = null
    ) throws Error {
        int remote_total = -1;
        int remote_unread = -1;
        return yield remote_counts_differ_full (
            account,
            folder,
            local_total,
            local_unread,
            cancellable,
            out remote_total,
            out remote_unread
        );
    }

    public async bool remote_counts_differ_full (
        Account account,
        Folder folder,
        int local_total,
        int local_unread,
        Cancellable? cancellable,
        out int remote_total,
        out int remote_unread
    ) throws Error {
        remote_total = -1;
        remote_unread = -1;
        if (!yield query_remote_counts (account, folder.full_name, cancellable, out remote_total, out remote_unread))
            return false;

        if (remote_total >= 0)
            folder.total = int.max (folder.total, remote_total);
        if (remote_unread >= 0)
            folder.unread = remote_unread;

        if (remote_total >= 0 && remote_total != local_total)
            return true;
        if (remote_unread >= 0 && remote_unread != local_unread)
            return true;
        return false;
    }

    private async void enter_camel (bool high) {
        if (high)
            this.high_refresh_waiters++;

        var spins = 0;
        while (this.camel_busy || (!high && this.high_refresh_waiters > 0)) {
            /* Do not steal from flush for open-body (can leave Graph mid-move
             * and resurrect mail). Send may preempt after a short wait so
             * outbound mail is not blocked behind a slow transfer flush. */
            if (high && spins >= 100) {
                var flush_holds = this.transfer_flush_running || this.flag_flush_running;
                if (flush_holds && this.send_waiters > 0) {
                    /* Ask in-flight move/flag Graph work to abort; flushes pause
                     * on send_waiters between chunks. Steal only if cancel is ignored. */
                    if (this.transfer_op_cancellable != null
                        && !this.transfer_op_cancellable.is_cancelled ()) {
                        Utils.sync_log ("Camel lock: cancelling move so send can proceed");
                        this.transfer_op_cancellable.cancel ();
                    }
                    if (this.flag_op_cancellable != null
                        && !this.flag_op_cancellable.is_cancelled ()) {
                        Utils.sync_log ("Camel lock: cancelling flag sync so send can proceed");
                        this.flag_op_cancellable.cancel ();
                    }
                    if (spins >= 500) {
                        Utils.sync_log ("Camel lock: send preempting local flush");
                        this.camel_epoch++;
                        this.camel_busy = false;
                        break;
                    }
                    if (spins == 100 || spins % 100 == 0) {
                        Utils.sync_log ("Camel lock: waiting for flush to yield to send");
                    }
                } else if (flush_holds
                    && this.flag_op_cancellable != null
                    && !this.flag_op_cancellable.is_cancelled ()) {
                    /* Draft / open-body: abort bulk SEEN synchronize so high work
                     * can take Camel. Do not cancel in-flight moves (open-body
                     * must not interrupt Graph transfers). */
                    Utils.sync_log ("Camel lock: cancelling flag sync for priority work");
                    this.flag_op_cancellable.cancel ();
                } else if (this.graph_refresh_holders > 0) {
                    /* refresh_info owns Graph until its slice ends. This wait
                     * does not cancel it. Letter cancels a long until-done
                     * from send and the sync timer; finished pages stay saved. */
                    if (spins == 100 || spins % 500 == 0) {
                        Utils.sync_log (
                            this.send_waiters > 0
                                ? "Camel lock: send waiting for refresh_info slice"
                                : "Camel lock: waiting for refresh_info slice (open)"
                        );
                    }
                } else if (spins >= 1000) {
                    if (flush_holds) {
                        if (spins == 1000 || spins % 500 == 0) {
                            Utils.sync_log ("Camel lock held by local flush — priority still waiting");
                        }
                    } else {
                        Utils.sync_log ("Camel lock stuck — stealing for priority work (send/open)");
                        this.camel_epoch++;
                        this.camel_busy = false;
                        break;
                    }
                }
            }
            Timeout.add (high ? 20 : 80, enter_camel.callback);
            yield;
            spins++;
        }

        this.camel_busy = true;
        this.camel_owner_epoch = this.camel_epoch;
    }

    private void leave_camel (bool high) {
        if (this.camel_owner_epoch == this.camel_epoch)
            this.camel_busy = false;
        else
            Utils.sync_log ("stale Camel leave ignored (lock was stolen)");
        if (high)
            this.high_refresh_waiters--;
    }

    /* Link parent cancel + a wall-clock timeout so Graph calls cannot hold Camel forever. */
    private static Cancellable bound_cancellable (Cancellable? parent, uint seconds, out ulong parent_id, out uint timeout_id) {
        var timed = new Cancellable ();
        parent_id = 0;
        if (parent != null) {
            if (parent.is_cancelled ())
                timed.cancel ();
            else {
                parent_id = parent.connect (() => {
                    timed.cancel ();
                });
            }
        }
        timeout_id = Timeout.add_seconds (seconds, () => {
            if (!timed.is_cancelled ()) {
                Utils.sync_log ("Camel op timeout (%us) — cancelling".printf (seconds));
                timed.cancel ();
            }
            return Source.REMOVE;
        });
        return timed;
    }

    private static void unbind_cancellable (Cancellable? parent, ulong parent_id, uint timeout_id) {
        if (timeout_id != 0)
            Source.remove (timeout_id);
        if (parent != null && parent_id != 0)
            parent.disconnect (parent_id);
    }

    /* 0 → default (HIGH 45s / LOW 90s). REFRESH_INFO_SKIP → merge Camel only. */
    public const uint REFRESH_INFO_SKIP = uint.MAX;

    public const uint REFRESH_INFO_BRIEF = 15;

    public const uint REFRESH_INFO_NORMAL = 45;

    public const uint REFRESH_INFO_FULL = 90;

    /* Explicit Update Folder — run until Graph finishes (no wall-clock cancel).
     * Value equals FORCE so heartbeat interval stays 300s; distinguished by name. */
    public const uint REFRESH_INFO_FORCE = 300;

    /* User Update Folder: same as FORCE but refresh_folder_info never budget-cancels. */
    public const uint REFRESH_INFO_FORCE_UNTIL_DONE = uint.MAX - 1;

    /* Soft-extend idle/deep FORCE while Graph is still warming or Camel UIDs climb —
     * chopping at 300s restarts the warm-up and stalls Archive rebuild. */
    private const uint REFRESH_INFO_FORCE_MAX_EXTENDS = 3;

    /* Folders with at least this many known headers are treated as *large*
     * for list UX and shrink protection — objective scale, not folder kind
     * or display name (custom archive, big Sent, big Trash, …). */
    public const uint HEADER_LIST_LARGE = HeaderListPolicy.LARGE;

    /* After a timed-out / untrusted refresh, reject Camel merges that shrink
     * Letter's header list by more than this (partial summaries look "empty"). */
    public const uint INCOMPLETE_REFRESH_SHRINK_MAX = HeaderListPolicy.SHRINK_SLOP;

    public static bool is_force_refresh_timeout (uint timeout_seconds) {
        return timeout_seconds == REFRESH_INFO_FORCE
            || timeout_seconds == REFRESH_INFO_FORCE_UNTIL_DONE;
    }

    /* Bumped from the evolution-ews page callback. 0 on host deb builds. */
    private static uint m365_delta_pages (Camel.Folder folder) {
        return (uint) (size_t) folder.get_data<void*> ("letter-m365-delta-pages");
    }
}
