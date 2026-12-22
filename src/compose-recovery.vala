/* A local copy of every message being written, for a crash or a power cut.
 *
 * Drafts on the server are not enough: Microsoft Graph saves drafts online
 * only, so offline (or with the server slow) nothing would survive. Each
 * open compose window writes its fields here every few seconds; a normal
 * close (send, save, discard) deletes the copy. A copy still here when
 * Letter starts belongs to a window that never closed, and is reopened.
 *
 * ~/.local/share/letter/compose-recovery/<compose id>.ini  fields
 * ~/.local/share/letter/compose-recovery/<compose id>/att-N  attachments
 */
public class Mail.ComposeRecovery : Object {
    public string id;
    public string account_uid;
    public string to;
    public string cc;
    public string bcc;
    public string subject;
    public string plain;
    public string html;
    public bool high_priority;
    public bool is_forward;
    public string? reply_uid;
    public string? reply_message_id;
    public string? reply_in_reply_to;
    public string? reply_conversation_id;
    public GenericArray<Attachment> attachments = new GenericArray<Attachment> ();

    public static string dir () {
        return Path.build_filename (Environment.get_user_data_dir (), "letter", "compose-recovery");
    }

    private static string fields_path (string id) {
        return Path.build_filename (dir (), id + ".ini");
    }

    private static string files_dir (string id) {
        return Path.build_filename (dir (), id);
    }

    /* Write the fields. Attachments only when with_files: they can be
     * large and change rarely. */
    public void save (bool with_files) throws Error {
        DirUtils.create_with_parents (dir (), 0700);
        var key = new KeyFile ();
        key.set_integer ("compose", "version", 1);
        key.set_string ("compose", "account", this.account_uid ?? "");
        key.set_string ("compose", "to", this.to ?? "");
        key.set_string ("compose", "cc", this.cc ?? "");
        key.set_string ("compose", "bcc", this.bcc ?? "");
        key.set_string ("compose", "subject", this.subject ?? "");
        key.set_string ("compose", "plain", this.plain ?? "");
        key.set_string ("compose", "html", this.html ?? "");
        key.set_boolean ("compose", "high-priority", this.high_priority);
        key.set_boolean ("compose", "forward", this.is_forward);
        key.set_string ("reply", "uid", this.reply_uid ?? "");
        key.set_string ("reply", "message-id", this.reply_message_id ?? "");
        key.set_string ("reply", "in-reply-to", this.reply_in_reply_to ?? "");
        key.set_string ("reply", "conversation-id", this.reply_conversation_id ?? "");
        string[] names = {};
        string[] types = {};
        if (with_files) {
            remove_files (this.id);
            var files = files_dir (this.id);
            if (this.attachments.length > 0)
                DirUtils.create_with_parents (files, 0700);
            for (uint i = 0; i < this.attachments.length; i++) {
                var a = this.attachments[i];
                Bytes? data = a.data;
                if (data == null && a.file != null) {
                    uint8[] raw;
                    FileUtils.get_data (a.file.get_path (), out raw);
                    data = new Bytes (raw);
                }
                if (data == null)
                    continue;
                FileUtils.set_data (Path.build_filename (files, "att-%d".printf (names.length)), data.get_data ());
                names += a.filename ?? "attachment";
                types += a.mime_type ?? "application/octet-stream";
            }
            key.set_string_list ("attachments", "names", names);
            key.set_string_list ("attachments", "types", types);
        } else {
            /* Keep the attachment list already on disk. */
            var old = new KeyFile ();
            try {
                old.load_from_file (fields_path (this.id), KeyFileFlags.NONE);
                key.set_string_list ("attachments", "names", old.get_string_list ("attachments", "names"));
                key.set_string_list ("attachments", "types", old.get_string_list ("attachments", "types"));
            } catch (Error e) {
            }
        }
        var tmp = fields_path (this.id) + ".tmp";
        FileUtils.set_contents (tmp, key.to_data ());
        FileUtils.chmod (tmp, 0600);
        FileUtils.rename (tmp, fields_path (this.id));
    }

    public static void remove (string id) {
        FileUtils.unlink (fields_path (id));
        remove_files (id);
    }

    private static void remove_files (string id) {
        var files = files_dir (id);
        try {
            var d = Dir.open (files);
            string? name;
            while ((name = d.read_name ()) != null)
                FileUtils.unlink (Path.build_filename (files, name));
        } catch (Error e) {
        }
        DirUtils.remove (files);
    }

    /* Copies left by windows that never closed. */
    public static GenericArray<ComposeRecovery> leftovers () {
        var list = new GenericArray<ComposeRecovery> ();
        try {
            var d = Dir.open (dir ());
            string? name;
            while ((name = d.read_name ()) != null) {
                if (!name.has_suffix (".ini"))
                    continue;
                var id = name.substring (0, name.length - 4);
                var item = load (id);
                if (item != null)
                    list.add (item);
            }
        } catch (Error e) {
        }
        return list;
    }

    private static ComposeRecovery? load (string id) {
        var key = new KeyFile ();
        try {
            key.load_from_file (fields_path (id), KeyFileFlags.NONE);
            var item = new ComposeRecovery () {
                id = id,
                account_uid = key.get_string ("compose", "account"),
                to = key.get_string ("compose", "to"),
                cc = key.get_string ("compose", "cc"),
                bcc = key.get_string ("compose", "bcc"),
                subject = key.get_string ("compose", "subject"),
                plain = key.get_string ("compose", "plain"),
                html = key.get_string ("compose", "html"),
                high_priority = key.get_boolean ("compose", "high-priority"),
                is_forward = key.get_boolean ("compose", "forward"),
            };
            item.reply_uid = optional (key, "reply", "uid");
            item.reply_message_id = optional (key, "reply", "message-id");
            item.reply_in_reply_to = optional (key, "reply", "in-reply-to");
            item.reply_conversation_id = optional (key, "reply", "conversation-id");
            if (key.has_group ("attachments")) {
                var names = key.get_string_list ("attachments", "names");
                var types = key.get_string_list ("attachments", "types");
                for (int i = 0; i < names.length; i++) {
                    uint8[] raw;
                    try {
                        FileUtils.get_data (Path.build_filename (files_dir (id), "att-%d".printf (i)), out raw);
                    } catch (Error e) {
                        continue;
                    }
                    item.attachments.add (new Attachment () {
                        filename = names[i],
                        mime_type = i < types.length ? types[i] : "application/octet-stream",
                        data = new Bytes (raw),
                    });
                }
            }
            return item;
        } catch (Error e) {
            warning ("Compose recovery %s unreadable: %s", id, e.message);
            return null;
        }
    }

    private static string? optional (KeyFile key, string group, string name) {
        try {
            var value = key.get_string (group, name);
            return value.length > 0 ? value : null;
        } catch (Error e) {
            return null;
        }
    }

    public MessageContent content () {
        return new MessageContent () {
            uid = this.id,
            subject = this.subject,
            to = this.to,
            cc = this.cc,
            bcc = this.bcc,
            html = this.html,
            plain_text = this.plain,
            attachments = this.attachments,
            high_priority = this.high_priority,
        };
    }

    public MessageContent? thread_parent () {
        if (this.reply_uid == null && this.reply_message_id == null && this.reply_conversation_id == null)
            return null;
        return new MessageContent () {
            uid = this.reply_uid ?? "recovered-thread",
            message_id = this.reply_message_id,
            in_reply_to = this.reply_in_reply_to,
            conversation_id = this.reply_conversation_id,
        };
    }
}
