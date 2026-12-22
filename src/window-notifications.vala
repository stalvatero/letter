/* Mail.Window — new-mail watching and desktop notifications. */

public partial class Mail.Window {
    private Folder? folder_by_full_name (string full_name) {
        var folders = folders_from_tree ();
        for (uint i = 0; i < folders.length; i++) {
            if (folders[i].full_name == full_name)
                return folders[i];
        }
        return null;
    }

    private Message? find_cached_message (Account? account, Folder folder, string uid) {
        if (account == null)
            return null;
        var cache = this.message_cache.get (message_cache_key (account, folder));
        if (cache == null)
            return null;
        for (uint i = 0; i < cache.length; i++) {
            if (cache[i].uid == uid)
                return cache[i];
        }
        return null;
    }

    private Conversation? conversation_for_message (Message message) {
        for (uint i = 0; i < this.message_store.n_items; i++) {
            var conversation = this.message_store.get_item (i) as Conversation;
            if (conversation != null && conversation.contains (message.uid, message.folder_full_name))
                return conversation;
        }
        return null;
    }

    private void open_notified_message (Folder folder, string uid) {
        FolderRow? row = null;
        for (int i = 0; this.folder_list.get_row_at_index (i) != null; i++) {
            var candidate = this.folder_list.get_row_at_index (i) as FolderRow;
            if (candidate == null || candidate.folder.full_name != folder.full_name)
                continue;
            row = candidate;
            break;
        }
        if (row == null)
            return;

        this.pending_select_uid = uid;
        this.folder_list.select_row (row);
        on_folder_activated (row);
    }

    private static HashTable<string, uint8> snapshot_uids (GenericArray<Message>? messages) {
        var known = new HashTable<string, uint8> (str_hash, str_equal);
        if (messages == null)
            return known;
        for (uint i = 0; i < messages.length; i++)
            known.set (messages[i].uid, 1);
        return known;
    }

    private bool user_is_looking_at (Account account, Folder folder) {
        if (!is_current_account (account) || !is_current_folder (folder))
            return false;
        if (!this.get_mapped ())
            return false;
        if (this.is_suspended ())
            return false;
        return this.is_active;
    }

    private async void watch_new_mail_folders () {
        var account = this.selected_account;
        if (this.mail_session == null || account == null || account.kind == AccountKind.LOCAL || !account.has_mail)
            return;

        var letter_imap = is_letter_imap_account (account);
        var folders = folders_from_tree ();
        uint n = 0;
        for (uint i = 0; i < folders.length; i++) {
            var folder = folders[i];
            /* letter-imap IDLE cap is Inbox + open folder; open_folder follows
             * the selected mailbox. Do not IDLE every watch_new_mail role. */
            if (letter_imap) {
                if (folder.kind != FolderKind.INBOX)
                    continue;
            } else if (!folder.watch_new_mail && folder.kind != FolderKind.INBOX) {
                continue;
            }
            try {
                yield this.mail_session.follow_folder (account, folder);
                n++;
            } catch (Error e) {
                debug ("Could not watch “%s”: %s", folder.name, e.message);
            }
        }
        Utils.sync_log ("watching %u new-mail folder(s)".printf (n));
    }

    private void notify_new_arrivals (
        Account account,
        Folder folder,
        GenericArray<Message> messages,
        HashTable<string, uint8> known
    ) {
        if (!this.settings.get_boolean ("notifications"))
            return;
        if (this.mailbox_bootstrapping)
            return;
        /* A pending archive/delete here: the server still lists those UIDs. */
        if (this.mail_session != null && this.mail_session.folder_has_pending_mutations (account, folder))
            return;
        if (folder.kind == FolderKind.SENT || folder.kind == FolderKind.DRAFTS
            || folder.kind == FolderKind.OUTBOX || folder.kind == FolderKind.JUNK
            || folder.kind == FolderKind.TRASH || folder.kind == FolderKind.STARRED
            || folder.kind == FolderKind.IMPORTANT)
            return;
        if (!folder.watch_new_mail && folder.kind != FolderKind.INBOX)
            return;
        /* Server rules that file mail into subfolders would otherwise flood
         * the desktop: the user can ask for the main Inbox only. */
        if (folder.kind != FolderKind.INBOX && this.settings.get_boolean ("notifications-inbox-only"))
            return;

        var fresh = new GenericArray<Message> ();
        for (uint i = 0; i < messages.length; i++) {
            var message = messages[i];
            if (known.contains (message.uid) || message.seen || message.outgoing || message.is_placeholder)
                continue;
            if (this.hidden_uids.contains (hide_key (account, folder, message.uid)))
                continue;
            var seen_key = hide_key (account, folder, message.uid);
            if (this.notified_uids.contains (seen_key))
                continue;
            fresh.add (message);
        }
        if (fresh.length == 0)
            return;

        if (user_is_looking_at (account, folder)) {
            Utils.sync_log ("skip notify “%s”: looking at folder (%u new)".printf (
                folder.name,
                fresh.length
            ));
            return;
        }

        var app = get_application () as Application;
        if (app == null)
            return;

        uint shown = 0;
        uint extra = 0;
        const uint LIMIT = 5;
        var aggregate = this.settings.get_boolean ("notification-sound-aggregate");
        for (uint i = 0; i < fresh.length; i++) {
            var message = fresh[i];
            this.notified_uids.set (hide_key (account, folder, message.uid), 1);
            if (shown >= LIMIT) {
                extra++;
                continue;
            }
            var sound = aggregate ? take_aggregated_notification_sound () : true;
            send_mail_notification (app, account, folder, message, sound);
            shown++;
        }
        Utils.sync_log ("notify “%s”: %u shown, %u extra".printf (folder.name, shown, extra));
        if (extra == 0)
            return;

        var title = ngettext ("%u more new message", "%u more new messages", extra).printf (extra);
        app.notifier.show_more (title, account.display_name, "more\x1f%s\x1f%s".printf (
            account.source_uid ?? account.uid,
            folder.full_name
        ));
    }

    /* One sound for a whole arrival burst (mail-check / Camel watch). Further
     * alerts in this window stay silent; the next mail-check resets the slot. */
    private const int64 NOTIFICATION_SOUND_AGGREGATE_WINDOW = 45 * TimeSpan.SECOND;

    private bool take_aggregated_notification_sound () {
        var now = Utils.sync_tick ();
        if (this.last_notification_sound_at > 0
            && (now - this.last_notification_sound_at) < NOTIFICATION_SOUND_AGGREGATE_WINDOW)
            return false;
        this.last_notification_sound_at = now;
        return true;
    }

    private void reset_notification_sound_cycle () {
        this.last_notification_sound_at = 0;
    }

    private void send_mail_notification (Application app, Account account, Folder folder, Message message, bool sound) {
        var token = notification_token (account, folder, message);
        var title = message.subject != null && message.subject.length > 0
            ? message.subject
            : _("(No subject)");
        app.notifier.show_new_mail (title, message.from, token, sound);
    }
}
