/* Mail.MailSession — Camel folder watches and live flag/header updates. */

public partial class Mail.MailSession {
    private static string folder_watch_key (Account account, Folder folder) {
        return "%s\n%s".printf (account.source_uid ?? account.uid, folder.full_name);
    }

    private void watch_camel_folder (Account account, Folder folder, Camel.Folder camel_folder) {
        var key = folder_watch_key (account, folder);
        var existing = this.folder_watches.get (key);
        if (existing != null && existing.camel_folder == camel_folder)
            return;
        if (existing != null)
            drop_watch (key);

        var watch = new FolderWatch ();
        watch.camel_folder = camel_folder;
        watch.account_key = account.source_uid ?? account.uid;
        watch.folder_name = folder.full_name;
        watch.changed_id = camel_folder.changed.connect ((changes) => {
            schedule_folder_changed (watch);
        });
        this.folder_watches.set (key, watch);
    }

    public void unwatch_all_folders () {
        var keys = new GenericArray<string> ();
        this.folder_watches.foreach ((key, watch) => {
            keys.add (key);
        });
        for (uint i = 0; i < keys.length; i++)
            drop_watch (keys[i]);
    }

    public void unwatch_account_folders (string account_key) {
        var keys = new GenericArray<string> ();
        this.folder_watches.foreach ((key, watch) => {
            if (watch.account_key == account_key)
                keys.add (key);
        });
        for (uint i = 0; i < keys.length; i++)
            drop_watch (keys[i]);
    }

    private void drop_watch (string key) {
        var watch = this.folder_watches.get (key);
        if (watch == null)
            return;
        this.folder_watches.remove (key);
        if (watch.idle != 0) {
            Source.remove (watch.idle);
            watch.idle = 0;
        }
        var folder = watch.camel_folder;
        var id = watch.changed_id;
        watch.changed_id = 0;
        watch.camel_folder = null;
        if (folder == null || id == 0)
            return;
        if (SignalHandler.is_connected (folder, id))
            folder.disconnect (id);
    }

    private void schedule_folder_changed (FolderWatch watch) {
        if (watch.idle != 0)
            return;

        watch.idle = Timeout.add (200, () => {
            watch.idle = 0;
            folder_changed (watch.account_key, watch.folder_name);
            return Source.REMOVE;
        });
    }

    public GenericArray<string> apply_live_flags (Account account, Folder folder, GenericArray<Message> messages) {
        var removed = new GenericArray<string> ();
        var watch = this.folder_watches.get (folder_watch_key (account, folder));
        if (watch == null || watch.camel_folder == null)
            return removed;

        /* Online Archive / incomplete Graph summaries often expose far fewer
         * UIDs than Letter's durable header index. Treating missing
         * MessageInfo as "deleted" wiped 9k lists down to a few hundred on
         * every archive move (folder_changed) and mid-sync tip. Only trust
         * live removals when Camel is roughly caught up with Letter. */
        var trust_removals = true;
        if (messages.length >= HEADER_LIST_LARGE) {
            var camel_n = folder_list_uids (watch.camel_folder).length;
            trust_removals = camel_n + INCOMPLETE_REFRESH_SHRINK_MAX >= messages.length;
            if (!trust_removals) {
                Utils.sync_log (
                    "live flags “%s” skip removals (Letter %u, Camel %u)".printf (
                        folder.name,
                        messages.length,
                        camel_n
                    )
                );
            }
        }

        for (uint i = 0; i < messages.length; i++) {
            if (messages[i].is_placeholder)
                continue;
            var info = watch.camel_folder.get_message_info (messages[i].uid);
            if (info == null) {
                if (trust_removals)
                    removed.add (messages[i].uid);
                continue;
            }

            apply_info_flags (account, folder, messages[i], info);
        }

        apply_counts_from_messages (folder, messages);
        return removed;
    }

    public uint append_live_headers (Account account, Folder folder, GenericArray<Message> messages) {
        var watch = this.folder_watches.get (folder_watch_key (account, folder));
        if (watch == null || watch.camel_folder == null)
            return 0;

        var have = new HashTable<string, uint8> (str_hash, str_equal);
        for (uint i = 0; i < messages.length; i++)
            have.set (messages[i].uid, 1);

        var outgoing = folder.kind == FolderKind.SENT
            || folder.kind == FolderKind.DRAFTS
            || folder.kind == FolderKind.OUTBOX;
        var uids = folder_list_uids (watch.camel_folder);
        uint added = 0;
        for (uint i = 0; i < uids.length; i++) {
            if (have.contains (uids[i]))
                continue;
            var info = watch.camel_folder.get_message_info (uids[i]);
            if (info == null)
                continue;
            messages.add (message_from_info (account, uids[i], info, folder, outgoing));
            added++;
        }

        var before_prune = messages.length;
        Conversation.prune_duplicate_sends (messages);
        if (added == 0 && messages.length == before_prune)
            return 0;
        if (added == 0)
            added = before_prune - messages.length;

        messages.sort ((a, b) => {
            if (a.date < b.date)
                return 1;
            if (a.date > b.date)
                return -1;
            return 0;
        });
        apply_counts_from_messages (folder, messages);
        return added;
    }
}
