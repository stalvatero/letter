/**
 * Mail-engine seam. The UI talks to MailBackend; Letter's own engines
 * implement it (ImapMailBackend, GraphMailBackend, routed per account by
 * RoutingMailBackend). Cache-first mutation policy applies to this façade.
 * Disk paths and tuning constants live in MailCache.
 */
public delegate void Mail.QueuedMoveHideFunc (Account account, Folder from, string uid);

namespace Mail {
    private static bool camel_types_ready;

    /** libcamel still parses MIME (.eml files, Letter 1.x caches) and EDS
     *  sources carry Camel extensions. Call before the first E.SourceRegistry. */
    public void ensure_camel_types () {
        if (camel_types_ready)
            return;
        camel_types_ready = true;
        Camel.init ("", true);
        E.SourceCamel.register_types ();
    }
}

/* What one list_messages call ended with. Kept per account and folder: a
 * background check on another account must not overwrite the result the
 * open account's align is about to read. */
public class Mail.ListOutcome : Object {
    public bool incomplete;
    public bool failed;
    public bool completed;
    public bool authoritative;
}

namespace Mail.MutationErrors {
    /* A queued move or flag the server refused for good (bad request, no
     * permission, folder gone…), as opposed to a network or server hiccup
     * that the next sync may get through. */
    public bool is_permanent (GLib.Error error) {
        var msg = error.message ?? "";
        if (error is IOError.CANCELLED)
            return false;
        if (error is LetterImap.Error) {
            /* PROTOCOL carries the server's NO/BAD text; IO and AUTH are the
             * connection or the token. */
            return error is LetterImap.Error.PROTOCOL
                && (msg.contains (" failed:") || msg.contains ("No mailbox"));
        }
        var at = msg.index_of ("HTTP ");
        if (at >= 0) {
            var code = int.parse (msg.substring (at + 5, int.min (3, msg.length - at - 5)));
            if (code == 401 || code == 408 || code == 429)
                return false;
            return code >= 400 && code < 500;
        }
        return false;
    }

    /* The server answered (an HTTP status or an IMAP NO/BAD). A failure to
     * reach it at all — offline, DNS, TLS, an expired token — is not a try:
     * moves made offline must wait for the network, however long. */
    public bool server_answered (GLib.Error error) {
        if (is_permanent (error))
            return true;
        var msg = error.message ?? "";
        var at = msg.index_of ("HTTP ");
        if (at < 0)
            return false;
        var code = int.parse (msg.substring (at + 5, int.min (3, msg.length - at - 5)));
        return code >= 500 || code == 408 || code == 429;
    }

    /* Tries before a refused mutation is dropped: a few for a permanent
     * refusal, more for a flaky server. */
    public const uint PERMANENT_ATTEMPTS = 3;
    public const uint TRANSIENT_ATTEMPTS = 20;
}

public interface Mail.MailBackend : Object {
    public abstract bool header_sync_busy { get; }
    public abstract bool last_list_refresh_incomplete { get; }
    public abstract bool last_list_refresh_failed { get; }
    public abstract bool last_list_refresh_completed { get; }
    /* Finished walk with Camel already near Letter — safe catastrophic shrink. */
    public abstract bool last_list_refresh_authoritative { get; }
    /* Outcome of the last list_messages for this account and folder. Prefer
     * this to the last_list_refresh_* properties, which any concurrent call
     * overwrites. */
    public abstract ListOutcome list_outcome (Account account, Folder folder);
    /* A queued move or flag still waits to reach the server for this folder
     * (as source, destination or flag target). Header sync skips it so the
     * server list cannot bring the moved message back. */
    public abstract bool folder_has_pending_mutations (Account account, Folder folder);

    public signal void folder_changed (string account_key, string folder_name);
    /* Headers found so far. The folder list can paint before the walk ends. */
    public signal void headers_arrived (Account account, Folder folder, GenericArray<Message> headers);
    public signal void send_starting ();
    public signal void send_finished ();
    public signal void message_sent (Account account, Message? sent);
    public signal void draft_saved (Account account, Message? draft, string? replaced_uid);
    public signal void draft_removed (Account account, Folder folder, string uid);
    public signal void transfer_failed (Account account, Folder from, GenericArray<string> uids, string error);

    public abstract async GenericArray<Folder> list_folders (
        Account account,
        Cancellable? cancellable = null,
        bool refresh = true
    ) throws Error;

    public abstract async GenericArray<Message> list_messages (
        Account account,
        Folder folder,
        bool refresh,
        Cancellable? cancellable = null,
        bool watch = false,
        GenericArray<Message>? previous = null,
        bool high = false,
        uint refresh_timeout_seconds = 0
    ) throws Error;

    public abstract async void follow_folder (Account account, Folder folder) throws Error;

    public abstract async GenericArray<Message> search_folder_local (
        Account account,
        Folder folder,
        SearchQuery query,
        bool include_body = true,
        uint limit = 400
    ) throws Error;

    public abstract async uint index_more_cached_bodies (
        Account account,
        Folder folder,
        uint max_new = 500,
        Cancellable? cancellable = null
    ) throws Error;

    public abstract async int local_uid_count (
        Account account,
        Folder folder,
        Cancellable? cancellable = null
    ) throws Error;

    /**
     * Server folder totals when known without equating them to the local
     * header list length (IMAP STATUS / EXISTS). Return false if unknown.
     */
    public abstract bool peek_folder_remote_counts (
        Account account,
        Folder folder,
        out int total,
        out int unread
    );

    public abstract void unwatch_all_folders ();

    public abstract GenericArray<string> apply_live_flags (
        Account account,
        Folder folder,
        GenericArray<Message> messages
    );

    public abstract uint append_live_headers (
        Account account,
        Folder folder,
        GenericArray<Message> messages
    );

    public abstract MessageContent? peek_body (Account account, Folder folder, string uid);

    public abstract async MessageContent? try_load_body_from_disk (
        Account account,
        Folder folder,
        string uid,
        Cancellable? cancellable = null
    ) throws Error;

    public abstract void rekey_body (
        Account account,
        Folder from,
        string old_uid,
        Folder dest,
        string new_uid
    );

    public abstract async MessageContent load_message (
        Account account,
        Folder folder,
        string uid,
        Cancellable? cancellable = null
    ) throws Error;

    /**
     * Fill file attachments / cid: inlines for an already-shown body (Graph).
     * No-op on Camel / letter-imap when MIME already has parts.
     */
    public abstract async void hydrate_message_attachments (
        Account account,
        Folder folder,
        string uid,
        MessageContent content,
        Cancellable? cancellable = null
    ) throws Error;

    public abstract async void export_message_eml (
        Account account,
        Folder folder,
        string uid,
        File dest,
        Cancellable? cancellable = null
    ) throws Error;

    public abstract void queue_mark_seen (Account account, Folder folder, string uid);

    public abstract async void set_message_seen (
        Account account,
        Folder folder,
        string uid,
        bool seen,
        Cancellable? cancellable = null
    ) throws Error;

    public abstract async uint prefetch_recent (
        Account account,
        Folder folder,
        GenericArray<Message> listed,
        int days,
        Cancellable? cancellable = null,
        int max_index = -1
    ) throws Error;

    public abstract void reset_prefetch_progress (Account? account = null);
    public abstract void flush_prefetch_progress ();
    public abstract void release_transient_memory ();
    public abstract void relieve_memory_pressure ();

    public abstract async string copy_message (
        Account account,
        Folder from,
        string uid,
        Folder destination,
        Cancellable? cancellable = null
    ) throws Error;

    public abstract void enqueue_move_messages (
        Account account,
        Folder from,
        Folder destination,
        GenericArray<string> uids,
        GenericArray<Message>? messages
    );

    public abstract void cancel_queued_moves (
        Account account,
        Folder from,
        Folder destination,
        GenericArray<string> uids,
        bool delete_original = true
    );

    public abstract void enqueue_copy_messages (
        Account account,
        Folder from,
        Folder destination,
        GenericArray<string> uids,
        GenericArray<Message>? messages
    );

    public abstract void flush_pending_local_changes ();
    public abstract bool has_blocking_local_flushes ();
    public abstract void unpark_heavy_transfers ();
    public abstract async bool flush_pending_local_changes_with_timeout (uint seconds);
    public abstract void persist_mutation_registry_now ();
    public abstract uint load_mutation_registry ();
    public abstract void foreach_queued_move_hide (QueuedMoveHideFunc func);
    public abstract bool has_pending_local_flushes ();
    public abstract async void flush_pending_local_changes_async ();

    /**
     * R4.1 scoped flush — only jobs whose from/dest (or flag folder) matches.
     * Timer / startup / quit / F5 keep using the full async flush.
     */
    public abstract async void flush_pending_local_changes_for_folder (
        Account account,
        Folder folder
    );

    public abstract async void delete_message (
        Account account,
        Folder folder,
        string uid,
        Folder? trash,
        Cancellable? cancellable = null
    ) throws Error;

    public abstract async void delete_message_local (
        Account account,
        Folder folder,
        string uid
    ) throws Error;

    public abstract async void delete_uids (
        Account account,
        Folder folder,
        GenericArray<string> uids,
        Folder? trash
    ) throws Error;

    public abstract async void empty_folder (Account account, Folder folder) throws Error;

    public abstract async void set_folder_seen (Account account, Folder folder, bool seen) throws Error;

    public abstract async void set_uids_seen (
        Account account,
        Folder folder,
        GenericArray<string> uids,
        bool seen
    ) throws Error;

    public abstract async void set_uids_flagged (
        Account account,
        Folder folder,
        GenericArray<string> uids,
        bool flagged
    ) throws Error;

    public abstract bool folder_has_pending_flags (Account account, Folder folder);

    public abstract async void create_mailbox_folder (
        Account account,
        Folder parent,
        string name
    ) throws Error;

    public abstract async void rename_mailbox_folder (
        Account account,
        Folder folder,
        string new_full_name
    ) throws Error;

    public abstract async void delete_mailbox_folder (
        Account account,
        Folder folder
    ) throws Error;

    public abstract void retire_moved_uid (Account account, Folder folder, string uid);
    public abstract void unretire_moved_uid (Account account, Folder folder, string uid);

    public abstract GenericArray<Message> without_retired_moves (
        Account account,
        Folder folder,
        GenericArray<Message> messages
    );

    public abstract Identity? get_identity (Account account);

    public abstract void ensure_can_send (
        Account account,
        string to,
        string? cc,
        string? bcc
    ) throws Error;

    public abstract async void send_message (
        Account account,
        string to,
        string? cc,
        string subject,
        string body,
        string? html = null,
        string? bcc = null,
        GenericArray<Attachment>? attachments = null,
        MessageContent? reply_of = null,
        Cancellable? cancellable = null,
        bool is_forward = false,
        bool high_priority = false
    ) throws Error;

    public abstract async Message? save_draft (
        Account account,
        string to,
        string? cc,
        string subject,
        string body,
        string? html = null,
        string? bcc = null,
        GenericArray<Attachment>? attachments = null,
        MessageContent? reply_of = null,
        bool is_forward = false,
        bool high_priority = false,
        Cancellable? cancellable = null,
        string? replace_uid = null,
        Folder? replace_folder = null,
        out Folder? drafts_folder
    ) throws Error;

    public abstract async void reset_account_storage (Account account) throws Error;

    /** Letter's engines, routed per account. */
    public static MailBackend open_for_store () {
        return new RoutingMailBackend ();
    }
}
