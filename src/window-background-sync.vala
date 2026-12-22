/* Mail.Window — new mail for the accounts not on screen.
 *
 * Every account is checked, not only the selected one: the sync timer (and
 * the end of each I1 flush) runs a short tip of each other account's Inbox
 * tree, keeps the result in Letter's header cache and notifies new mail.
 * The full catalog (Sent, Archive, the first walk) still runs only for the
 * account on screen; it resumes from that account's cursor when selected.
 */

public partial class Mail.Window {
    /* Inbox subfolders checked per account at most — server rules can file
     * mail into many; past this, they wait for the account to be opened. */
    private const uint BACKGROUND_FOLDERS_MAX = 8;

    private async void check_background_accounts () {
        if (this.mail_session == null || this.background_check_running || this.tearing_down)
            return;
        if (!network_is_available ())
            return;
        var app = get_application () as Application;
        if (app == null)
            return;
        var others = new GenericArray<Account> ();
        for (uint i = 0; i < app.accounts.items.get_n_items (); i++) {
            var account = app.accounts.items.get_item (i) as Account;
            if (account == null || !account.enabled || !account.has_mail)
                continue;
            if (account.kind == AccountKind.LOCAL || !is_letter_engine_account (account))
                continue;
            if (is_current_account (account))
                continue;
            others.add (account);
        }
        if (others.length == 0)
            return;

        this.background_check_running = true;
        try {
            for (uint i = 0; i < others.length && !this.tearing_down; i++)
                yield check_background_account (others[i]);
        } finally {
            this.background_check_running = false;
        }
    }

    private async void check_background_account (Account account) {
        var tree = cached_folder_tree (account);
        if (tree == null || tree.length == 0) {
            /* Never opened in this install: nothing to compare against yet.
             * Its tree and Inbox arrive the first time it is selected. */
            Utils.sync_log_detail ("background “%s” — no folder tree yet".printf (
                account.display_name
            ));
            return;
        }
        var folders = new GenericArray<Folder> ();
        for (uint i = 0; i < tree.length && folders.length < BACKGROUND_FOLDERS_MAX; i++) {
            var folder = tree[i];
            if (folder.is_virtual_view || folder.is_gmail_namespace || folder.is_local_outbox)
                continue;
            if (sync_folder_group (tree, i) != 0 || folder_is_bulk_storage (folder))
                continue;
            if (folder.kind != FolderKind.INBOX && this.settings.get_boolean ("notifications-inbox-only"))
                continue;
            folder.watch_new_mail = true;
            folders.add (folder);
        }
        uint fresh = 0;
        for (uint i = 0; i < folders.length; i++) {
            if (this.tearing_down || is_current_account (account))
                return;
            fresh += yield check_background_folder (account, folders[i]);
        }
        Utils.sync_log_detail ("background “%s” — %u folder(s), %u new".printf (
            account.display_name,
            folders.length,
            fresh
        ));
    }

    /* One tip of one folder. Returns how many headers were new. */
    private async uint check_background_folder (Account account, Folder folder) {
        if (this.mail_session.folder_has_pending_mutations (account, folder))
            return 0;
        var key = message_cache_key (account, folder);
        var previous = this.message_cache.get (key);
        if (previous == null || previous.length == 0)
            previous = load_header_list_cache (account, folder);
        if (previous != null && account.backend_name == "letter-graph")
            previous = scrub_graph_disk_headers (account, folder, previous);
        GenericArray<Message> listed;
        try {
            listed = yield this.mail_session.list_messages (
                account,
                folder,
                true,
                this.idle_cancellable,
                false,
                previous,
                false,
                MailCache.REFRESH_INFO_BRIEF
            );
        } catch (Error e) {
            if (!Utils.is_cancelled_error (e))
                Utils.sync_log ("background “%s” “%s” failed: %s".printf (
                    account.display_name,
                    folder.name,
                    e.message
                ));
            return 0;
        }
        /* Selected meanwhile: the foreground sync owns this account now. */
        if (this.tearing_down || is_current_account (account))
            return 0;
        var visible = visible_messages (account, folder, listed);
        sort_messages_by_date (visible);
        var known = snapshot_uids (previous);
        uint fresh = 0;
        for (uint i = 0; i < visible.length; i++) {
            if (!known.contains (visible[i].uid))
                fresh++;
        }
        this.message_cache.set (key, visible);
        touch_message_cache_key (key);
        note_header_high_water (account, folder, visible.length);
        queue_header_list_cache_save (account, folder, visible);
        /* The first check of a folder is the baseline: no flood of
         * notifications for mail that was already there. */
        if (previous != null && previous.length > 0 && fresh > 0)
            notify_new_arrivals (account, folder, visible, known);
        enforce_message_cache_ceiling ();
        return fresh;
    }

    /* A notification of another account: select it, open after load. */
    private bool defer_notification_to_account (string kind, string token, string account_uid) {
        var app = get_application () as Application;
        if (app == null)
            return false;
        for (uint i = 0; i < app.accounts.items.get_n_items (); i++) {
            var account = app.accounts.items.get_item (i) as Account;
            if (account == null || (account.source_uid ?? account.uid) != account_uid)
                continue;
            this.pending_notification_kind = kind;
            this.pending_notification_token = token;
            show_shell_mode ("mail");
            activate_account (account);
            return true;
        }
        return false;
    }

    private void open_pending_notification (Account account) {
        var kind = this.pending_notification_kind;
        var token = this.pending_notification_token;
        if (kind == null || token == null)
            return;
        string account_uid;
        string folder_name;
        string uid;
        if (!parse_notification_token (token, out account_uid, out folder_name, out uid))
            return;
        if ((account.source_uid ?? account.uid) != account_uid)
            return;
        this.pending_notification_kind = null;
        this.pending_notification_token = null;
        act_on_notification (account, kind, folder_name, uid);
    }
}
