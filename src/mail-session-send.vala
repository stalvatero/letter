/* Mail.MailSession — identities, sending, drafts, outgoing MIME and thread headers, Sent copies. */

public partial class Mail.MailSession {
    public Identity? get_identity (Account account) {
        if (account.source_uid == null)
            return null;

        var source = this.registry.ref_source (account.source_uid);
        if (source == null)
            return null;

        var mail_account = (E.SourceMailAccount) source.get_extension (E.SOURCE_EXTENSION_MAIL_ACCOUNT);
        var identity_uid = mail_account.get_identity_uid ();
        E.Source? identity_source = identity_uid != null ? this.registry.ref_source (identity_uid) : source;
        if (identity_source == null || !identity_source.has_extension (E.SOURCE_EXTENSION_MAIL_IDENTITY))
            identity_source = source.has_extension (E.SOURCE_EXTENSION_MAIL_IDENTITY) ? source : null;
        if (identity_source == null)
            return null;

        var identity = (E.SourceMailIdentity) identity_source.get_extension (E.SOURCE_EXTENSION_MAIL_IDENTITY);
        var address = identity.get_address ();
        if (address == null || address.length == 0)
            address = account.email;
        if (address == null || address.length == 0)
            return null;

        string[] aliases = {};
        var table = identity.get_aliases_as_hash_table ();
        if (table != null) {
            table.foreach ((key, name) => {
                var alias = (key ?? "").strip ().down ();
                if (alias.contains ("@") && alias != address.down ())
                    aliases += alias;
            });
        }

        return new Identity () {
            name = identity.get_name () ?? account.display_name,
            address = address,
            aliases = aliases,
        };
    }

    public void ensure_can_send (Account account, string to, string? cc, string? bcc) throws Error {
        if (get_identity (account) == null)
            throw new IOError.FAILED (_("This account has no sending identity."));

        var to_addr = parse_addresses (to);
        if (to_addr.length () == 0)
            throw new IOError.INVALID_ARGUMENT (_("Add at least one recipient."));

        ensure_valid_recipients (to_addr);
        ensure_valid_recipients (parse_addresses (cc));
        ensure_valid_recipients (parse_addresses (bcc));
    }

    public async void send_message (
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
    ) throws Error {
        ensure_can_send (account, to, cc, bcc);
        var identity = get_identity (account);
        if (identity == null)
            throw new IOError.FAILED (_("This account has no sending identity."));
        var to_addr = parse_addresses (to);
        var cc_addr = parse_addresses (cc);
        var bcc_addr = parse_addresses (bcc);

        var from_addr = new Camel.InternetAddress ();
        from_addr.add (identity.name, identity.address);

        var recipients = new Camel.InternetAddress ();
        recipients.cat (to_addr);
        if (cc_addr.length () > 0)
            recipients.cat (cc_addr);
        if (bcc_addr.length () > 0)
            recipients.cat (bcc_addr);

        var mime = build_outgoing_mime (
            identity,
            to_addr,
            cc_addr,
            bcc_addr,
            subject,
            body,
            html,
            attachments,
            reply_of,
            is_forward,
            high_priority
        );

        var transport = yield open_transport (account, cancellable);
        bool saved = false;
        var t0 = Utils.sync_tick ();
        Utils.sync_log ("send start from=%s to=%s".printf (identity.address, to));
        Utils.sync_log ("send mime recipients to=%s cc=%s bcc=%s".printf (
            to_addr.encode () ?? "",
            cc_addr.length () > 0 ? (cc_addr.encode () ?? "") : "",
            bcc_addr.length () > 0 ? (bcc_addr.encode () ?? "") : ""
        ));
        send_starting ();
        this.send_waiters++;
        try {
            yield enter_camel (true);
            ulong parent_id = 0;
            uint timeout_id = 0;
            var timed = bound_cancellable (cancellable, 90, out parent_id, out timeout_id);
            try {
                yield transport.send_to (mime, from_addr, recipients, Priority.DEFAULT, timed, out saved);
            } finally {
                unbind_cancellable (cancellable, parent_id, timeout_id);
                leave_camel (true);
            }
        } finally {
            this.send_waiters--;
            send_finished ();
        }
        Utils.sync_log ("send_to done %s saved_on_server=%s".printf (Utils.sync_ms (t0), saved.to_string ()));

        Message? sent = null;
        Folder? sent_folder = null;
        string? uid = null;
        if (!saved && !backend_saves_sent_on_server (account)) {
            try {
                uid = yield save_to_folder (account, FolderKind.SENT, mime, cancellable, out sent_folder);
            } catch (Error save_error) {
                warning ("Could not copy the sent message: %s", save_error.message);
            }
        } else if (!saved) {
            Utils.sync_log ("skip Sent append; %s already saves a server copy".printf (
                account.backend_name ?? account.kind.label ()
            ));
        }
        if (sent_folder == null)
            sent_folder = yield find_special_folder (account, FolderKind.SENT, cancellable);
        if (sent_folder != null) {
            var id = uid != null && uid.length > 0
                ? uid
                : "local-sent-%lld".printf (get_real_time ());
            var content = MessageContent.from_mime (id, mime);
            save_local_mime (account, id, mime);
            remember_body_cache (body_key (account, sent_folder, id), content);
            sent = message_from_mime (id, mime, sent_folder, content.plain_text ?? body);
            apply_reply_thread (sent, reply_of);
        }

        message_sent (account, sent);
    }

    public async Message? save_draft (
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
        out Folder? drafts_folder = null
    ) throws Error {
        drafts_folder = null;
        var identity = get_identity (account);
        if (identity == null) {
            throw new IOError.FAILED (_("This account has no sending identity."));
        }

        var to_addr = parse_addresses (to);
        var cc_addr = parse_addresses (cc);
        var bcc_addr = parse_addresses (bcc);
        var mime = build_outgoing_mime (
            identity,
            to_addr,
            cc_addr,
            bcc_addr,
            subject,
            body,
            html,
            attachments,
            reply_of,
            is_forward,
            high_priority
        );
        Folder? drafts;
        var uid = yield save_to_folder (account, FolderKind.DRAFTS, mime, cancellable, out drafts);
        if (drafts == null)
            return null;

        drafts_folder = drafts;
        if (uid == null || uid.length == 0)
            uid = "local-draft-%lld".printf (get_real_time ());
        var content = MessageContent.from_mime (uid, mime);
        save_local_mime (account, uid, mime);
        remember_body_cache (body_key (account, drafts, uid), content);
        var draft = message_from_mime (uid, mime, drafts, content.plain_text ?? body);

        /* Replace previous revision: purge locally and push to the server now.
         * Deferred flag flush left duplicate Drafts on Microsoft 365. */
        if (replace_uid != null && replace_uid.length > 0 && replace_uid != uid) {
            var old_folder = replace_folder ?? drafts;
            try {
                yield purge_replaced_draft (account, old_folder, replace_uid, cancellable);
            } catch (Error e) {
                warning ("Could not replace previous draft: %s", e.message);
            }
        }

        draft_saved (account, draft, replace_uid);
        return draft;
    }

    /* Drop a superseded Drafts UID from Camel and the server immediately. */
    private async void purge_replaced_draft (
        Account account,
        Folder folder,
        string uid,
        Cancellable? cancellable
    ) throws Error {
        var camel_folder = yield open_camel_folder (account, folder, cancellable);
        camel_folder.set_message_flags (uid, Camel.MessageFlags.DELETED, Camel.MessageFlags.DELETED);
        drop_body (account, folder, uid);
        apply_camel_counts (folder, camel_folder);
        if (folder.kind == FolderKind.DRAFTS)
            draft_removed (account, folder, uid);

        try {
            /* Graph: synchronize pushes DELETED; full-folder expunge is unsafe.
             * Other backends can expunge the single deleted UID. */
            yield push_deleted_and_expunge (
                camel_folder,
                folder.name,
                1,
                true,
                !backend_saves_sent_on_server (account),
                cancellable
            );
        } catch (Error e) {
            warning ("Immediate draft purge deferred to flag flush: %s", e.message);
            var uids = new GenericArray<string> ();
            uids.add (uid);
            enqueue_flag_flush (account, folder, uids);
        }
    }

    private static Camel.MimeMessage build_outgoing_mime (
        Identity identity,
        Camel.InternetAddress to_addr,
        Camel.InternetAddress cc_addr,
        Camel.InternetAddress bcc_addr,
        string subject,
        string body,
        string? html,
        GenericArray<Attachment>? attachments,
        MessageContent? reply_of = null,
        bool is_forward = false,
        bool high_priority = false
    ) {
        var from_addr = new Camel.InternetAddress ();
        from_addr.add (identity.name, identity.address);

        var mime = new Camel.MimeMessage ();
        mime.set_from (from_addr);
        if (to_addr.length () > 0)
            mime.set_recipients (Camel.RECIPIENT_TYPE_TO, to_addr);
        if (cc_addr.length () > 0)
            mime.set_recipients (Camel.RECIPIENT_TYPE_CC, cc_addr);
        if (bcc_addr.length () > 0)
            mime.set_recipients (Camel.RECIPIENT_TYPE_BCC, bcc_addr);
        mime.set_subject (subject.strip ().length > 0 ? subject.strip () : _("(No subject)"));
        mime.set_date ((time_t) new DateTime.now_local ().to_unix (), 0);
        apply_outgoing_thread_headers (mime, identity, reply_of, is_forward);
        MessageContent.apply_priority_headers (mime, high_priority);

        var plain = body ?? "";
        var has_html = html != null && html.strip ().length > 0;
        var has_files = attachments != null && attachments.length > 0;
        if (!has_html && !has_files)
            mime.set_content (plain.data, "text/plain; charset=UTF-8");
        else
            ((Camel.Medium) mime).set_content (build_outgoing_body (plain, html, attachments));

        mime.set_best_encoding (Camel.BestencRequired.GET_ENCODING, Camel.BestencEncoding.@8BIT);
        return mime;
    }

    private static void apply_outgoing_thread_headers (
        Camel.MimeMessage mime,
        Identity identity,
        MessageContent? reply_of,
        bool is_forward = false
    ) {
        mime.set_message_id (Camel.header_msgid_generate (message_id_domain (identity.address)));
        if (reply_of == null)
            return;

        var parent_id = angle_message_id (reply_of.message_id);
        if (parent_id != null) {
            var medium = (Camel.Medium) mime;
            /* Forwards keep References / Conversation-ID but not In-Reply-To
             * (that would look like a reply). */
            if (!is_forward)
                medium.set_header ("In-Reply-To", parent_id);
            var refs = unfold_header (reply_of.references);
            if (refs.length == 0)
                refs = unfold_header (reply_of.in_reply_to);
            medium.set_header (
                "References",
                refs.length > 0 ? "%s %s".printf (refs, parent_id) : parent_id
            );
        }

        var topic = unfold_header (reply_of.thread_topic);
        if (topic.length == 0) {
            topic = Conversation.display_subject (reply_of.subject);
            if (topic == _("(No subject)"))
                topic = "";
        }
        if (topic.length > 0)
            ((Camel.Medium) mime).set_header ("Thread-Topic", topic);

        var conversation_id = unfold_header (reply_of.conversation_id);
        if (conversation_id.length > 0)
            ((Camel.Medium) mime).set_header ("Conversation-ID", conversation_id);

        var thread_index = next_thread_index (reply_of.thread_index);
        if (thread_index != null)
            ((Camel.Medium) mime).set_header ("Thread-Index", thread_index);
    }

    private static string? message_id_domain (string address) {
        var at = address.last_index_of_char ('@');
        if (at < 0 || at + 1 >= address.length)
            return null;
        return address.substring (at + 1);
    }

    private static string unfold_header (string? raw) {
        if (raw == null || raw.length == 0)
            return "";

        var builder = new StringBuilder ();
        bool space = false;
        for (int i = 0; i < raw.length; i++) {
            var c = raw[i];
            if (c == ' ' || c == '\t' || c == '\r' || c == '\n') {
                space = true;
                continue;
            }
            if (space && builder.len > 0)
                builder.append_c (' ');
            space = false;
            builder.append_c (c);
        }
        return builder.str;
    }

    private static string compact_header (string? raw) {
        if (raw == null)
            return "";

        var builder = new StringBuilder ();
        for (int i = 0; i < raw.length; i++) {
            var c = raw[i];
            if (c != ' ' && c != '\t' && c != '\r' && c != '\n')
                builder.append_c (c);
        }
        return builder.str;
    }

    private static string? angle_message_id (string? raw) {
        var id = unfold_header (raw);
        if (id.length == 0)
            return null;
        if (id.has_prefix ("<") && id.has_suffix (">"))
            return id;
        return "<%s>".printf (id);
    }

    private const uint64 FILETIME_UNIX_EPOCH = 116444736000000000;

    private static uint64 unix_to_filetime (int64 unix_sec) {
        if (unix_sec < 0)
            unix_sec = 0;
        return ((uint64) unix_sec) * 10000000 + FILETIME_UNIX_EPOCH;
    }

    private static string? next_thread_index (string? parent) {
        var compact = compact_header (parent);
        if (compact.length == 0)
            return null;

        uint8[] decoded = Base64.decode (compact);
        if (decoded.length < 22)
            return null;

        uint64 header_ft = 0;
        for (int i = 0; i < 5; i++)
            header_ft = (header_ft << 8) | decoded[1 + i];
        header_ft <<= 24;

        var now_ft = unix_to_filetime (new DateTime.now_utc ().to_unix ());
        uint64 diff = now_ft > header_ft ? now_ft - header_ft : 0;
        if (diff == 0)
            diff = ((uint64) 1) << 18;

        uint32 packed;
        if (diff < (((uint64) 1) << 49))
            packed = (uint32) ((diff >> 18) & 0x7FFFFFFF);
        else
            packed = (uint32) ((diff >> 23) & 0x7FFFFFFF) | 0x80000000;

        var next = new uint8[decoded.length + 5];
        for (int i = 0; i < decoded.length; i++)
            next[i] = decoded[i];
        var offset = decoded.length;
        next[offset] = (uint8) ((packed >> 24) & 0xFF);
        next[offset + 1] = (uint8) ((packed >> 16) & 0xFF);
        next[offset + 2] = (uint8) ((packed >> 8) & 0xFF);
        next[offset + 3] = (uint8) (packed & 0xFF);
        next[offset + 4] = (uint8) Random.int_range (0, 256);
        return Base64.encode (next);
    }

    private static Camel.DataWrapper build_outgoing_body (
        string plain,
        string? html,
        GenericArray<Attachment>? attachments
    ) {
        var inlines = new GenericArray<Attachment> ();
        var use_html = html;
        if (html != null && html.strip ().length > 0)
            use_html = extract_inline_data_images (html, inlines);

        var has_html = use_html != null && use_html.strip ().length > 0;
        var has_files = attachments != null && attachments.length > 0;
        var has_inline = inlines.length > 0;

        Camel.DataWrapper body;
        if (has_html)
            body = build_alternative (plain, use_html);
        else {
            var text_part = new Camel.MimePart ();
            text_part.set_content (plain.data, "text/plain; charset=UTF-8");
            text_part.set_encoding (Camel.TransferEncoding.ENCODING_8BIT);
            body = text_part;
        }

        if (has_inline)
            body = wrap_related (body, inlines);

        if (!has_files)
            return body;

        var mixed = new Camel.Multipart ();
        mixed.set_mime_type ("multipart/mixed");
        mixed.set_boundary (null);

        var body_part = new Camel.MimePart ();
        ((Camel.Medium) body_part).set_content (body);
        mixed.add_part (body_part);

        for (uint i = 0; i < attachments.length; i++) {
            var attachment = attachments[i];
            if (attachment.inline_part)
                continue;
            var part = new Camel.MimePart ();
            unowned uint8[] data = attachment.data.get_data ();
            var type = attachment.mime_type;
            if (type == null || type.length == 0)
                type = "application/octet-stream";
            part.set_content (data, type);
            part.set_filename (attachment.filename);
            part.set_disposition ("attachment");
            part.set_encoding (Camel.TransferEncoding.ENCODING_BASE64);
            mixed.add_part (part);
        }

        return mixed;
    }

    private static Camel.DataWrapper wrap_related (Camel.DataWrapper body, GenericArray<Attachment> inlines) {
        var related = new Camel.Multipart ();
        related.set_mime_type ("multipart/related");
        related.set_boundary (null);

        var body_part = new Camel.MimePart ();
        ((Camel.Medium) body_part).set_content (body);
        related.add_part (body_part);

        for (uint i = 0; i < inlines.length; i++) {
            var image = inlines[i];
            var part = new Camel.MimePart ();
            unowned uint8[] data = image.data.get_data ();
            var type = image.mime_type;
            if (type == null || type.length == 0)
                type = "image/png";
            part.set_content (data, type);
            if (image.content_id != null && image.content_id.length > 0)
                part.set_content_id (image.content_id);
            if (image.filename != null && image.filename.length > 0)
                part.set_filename (image.filename);
            part.set_disposition ("inline");
            part.set_encoding (Camel.TransferEncoding.ENCODING_BASE64);
            related.add_part (part);
        }

        return related;
    }

    /* Turn data:image…;base64,… HTML into CID parts.
     * Graph and Gmail drop raw data-URI images, so the recipient sees the
     * <img> tag as text. Callers attach the bytes with a matching Content-ID. */
    public static string extract_inline_data_images (string html, GenericArray<Attachment> inlines) {
        var result = new StringBuilder ();
        int cursor = 0;
        uint serial = 0;
        while (cursor < html.length) {
            var start = html.index_of ("data:image/", cursor);
            if (start < 0) {
                result.append (html.substring (cursor));
                break;
            }

            var quote = '\0';
            if (start > 0 && (html[start - 1] == '"' || html[start - 1] == '\''))
                quote = html[start - 1];

            var meta_end = html.index_of (";base64,", start);
            if (meta_end < 0) {
                result.append (html.substring (cursor, start + 11 - cursor));
                cursor = start + 11;
                continue;
            }

            var mime = html.substring (start + 5, meta_end - (start + 5)).strip ();
            var data_start = meta_end + 8; /* ";base64," */
            int data_end;
            if (quote != '\0') {
                data_end = html.index_of_char (quote, data_start);
                if (data_end < 0)
                    data_end = html.length;
            } else {
                data_end = data_start;
                while (data_end < html.length) {
                    var c = html[data_end];
                    if (c == ' ' || c == '\t' || c == '\n' || c == '\r'
                        || c == '"' || c == '\'' || c == '>' || c == ')')
                        break;
                    data_end++;
                }
            }

            var b64 = html.substring (data_start, data_end - data_start)
                .replace ("\n", "")
                .replace ("\r", "")
                .replace (" ", "");
            var raw = Base64.decode (b64);
            if (raw.length == 0) {
                result.append (html.substring (cursor, data_end - cursor));
                cursor = data_end;
                continue;
            }

            serial++;
            var cid = "letter.%s@letter".printf (Uuid.string_random ());
            var ext = "png";
            var mime_down = mime.down ();
            if (mime_down.has_suffix ("jpeg") || mime_down.has_suffix ("jpg"))
                ext = "jpg";
            else if (mime_down.has_suffix ("gif"))
                ext = "gif";
            else if (mime_down.has_suffix ("webp"))
                ext = "webp";
            inlines.add (new Attachment () {
                filename = "image-%u.%s".printf (serial, ext),
                mime_type = mime,
                data = new Bytes (raw),
                content_id = cid,
                inline_part = true,
            });

            result.append (html.substring (cursor, start - cursor));
            result.append ("cid:");
            result.append (cid);
            /* Leave the closing quote / following HTML for the next copy. */
            cursor = data_end;
        }

        if (inlines.length > 0)
            Utils.sync_log ("outgoing inline images: %u CID part(s)".printf (inlines.length));
        var html_out = result.str;
        if (html_out.contains ("mail-img-selected"))
            html_out = Utils.replace_literal (html_out, " mail-img-selected", "");
        return html_out;
    }

    private static Camel.Multipart build_alternative (string plain, string html) {
        var plain_part = new Camel.MimePart ();
        plain_part.set_content (plain.data, "text/plain; charset=UTF-8");
        plain_part.set_encoding (Camel.TransferEncoding.ENCODING_8BIT);

        var html_part = new Camel.MimePart ();
        html_part.set_content (html.data, "text/html; charset=UTF-8");
        html_part.set_encoding (Camel.TransferEncoding.ENCODING_8BIT);

        var multipart = new Camel.Multipart ();
        multipart.set_mime_type ("multipart/alternative");
        multipart.set_boundary (null);
        multipart.add_part (plain_part);
        multipart.add_part (html_part);
        return multipart;
    }

    private async Camel.Transport open_transport (Account account, Cancellable? cancellable) throws Error {
        var source = this.registry.ref_source (account.source_uid);
        if (source == null)
            throw new IOError.NOT_FOUND (_("Mail source “%s” was not found.").printf (account.source_uid));

        var mail_account = (E.SourceMailAccount) source.get_extension (E.SOURCE_EXTENSION_MAIL_ACCOUNT);
        var identity_uid = mail_account.get_identity_uid ();
        E.Source? identity_source = identity_uid != null ? this.registry.ref_source (identity_uid) : null;

        E.Source? submission_source = null;
        if (identity_source != null && identity_source.has_extension (E.SOURCE_EXTENSION_MAIL_SUBMISSION))
            submission_source = identity_source;
        else if (source.has_extension (E.SOURCE_EXTENSION_MAIL_SUBMISSION))
            submission_source = source;

        if (submission_source == null) {
            throw new IOError.NOT_FOUND (
                _("No outgoing server is configured for “%s”.").printf (account.display_name)
            );
        }

        var submission = (E.SourceMailSubmission) submission_source.get_extension (E.SOURCE_EXTENSION_MAIL_SUBMISSION);
        var transport_uid = submission.get_transport_uid ();
        if (transport_uid == null || transport_uid.length == 0) {
            throw new IOError.NOT_FOUND (
                _("No outgoing server is configured for “%s”.").printf (account.display_name)
            );
        }

        var transport_source = this.registry.ref_source (transport_uid);
        if (transport_source == null)
            throw new IOError.NOT_FOUND (_("Mail source “%s” was not found.").printf (transport_uid));

        var transport_ext = (E.SourceMailTransport) transport_source.get_extension (E.SOURCE_EXTENSION_MAIL_TRANSPORT);
        var protocol = transport_ext.get_backend_name ();
        if (protocol == null || protocol.length == 0)
            throw new IOError.FAILED (_("The account has no mail backend."));

        var service = ref_service (transport_uid);
        if (service == null) {
            service = add_service (transport_uid, protocol, Camel.ProviderType.TRANSPORT);
            transport_source.camel_configure_service (service);
        }

        var net = service.ref_settings () as Camel.NetworkSettings;
        var had_user = net != null && net.get_user ().length > 0;
        ensure_service_user (service, account, transport_source);
        net = service.ref_settings () as Camel.NetworkSettings;
        if (net == null || net.get_user ().length == 0) {
            try {
                var store = yield open_store (account, cancellable);
                copy_network_user (store, service);
            } catch (Error store_error) {
                debug ("Could not copy store credentials onto the transport: %s", store_error.message);
            }
        }

        net = service.ref_settings () as Camel.NetworkSettings;
        if (!had_user && net != null && net.get_user ().length > 0
            && service.get_connection_status () == Camel.ServiceConnectionStatus.CONNECTED) {
            try {
                yield service.disconnect (false, Priority.DEFAULT, cancellable);
            } catch (Error disconnect_error) {
                debug ("Could not reset outgoing connection: %s", disconnect_error.message);
            }
        }

        if (service.get_connection_status () != Camel.ServiceConnectionStatus.CONNECTED)
            yield service.connect (Priority.DEFAULT, cancellable);

        return (Camel.Transport) service;
    }

    private static bool backend_saves_sent_on_server (Account account) {
        if (account.kind == AccountKind.MICROSOFT)
            return true;

        var backend = (account.backend_name ?? "").down ();
        return backend == "microsoft365" || backend.contains ("graph");
    }

    private async string? save_to_folder (
        Account account,
        FolderKind kind,
        Camel.MimeMessage mime,
        Cancellable? cancellable,
        out Folder? mail_folder
    ) throws Error {
        mail_folder = null;
        var store = yield open_store (account, cancellable);
        var folder_name = special_folder_name (account, kind);
        Camel.Folder? folder = null;
        Folder? match = null;
        if (folder_name != null) {
            try {
                folder = yield store.get_folder (folder_name, Camel.StoreGetFolderFlags.NONE, Priority.DEFAULT, cancellable);
            } catch (Error e) {
                debug ("Configured special folder “%s” is unavailable: %s", folder_name, e.message);
            }
        }

        var folders = yield list_folders (account, cancellable, false);
        for (uint i = 0; i < folders.length; i++) {
            if (folders[i].kind != kind)
                continue;
            match = folders[i];
            if (folder == null || folders[i].full_name == folder.get_full_name ())
                break;
        }

        if (folder == null && match != null)
            folder = yield store.get_folder (match.full_name, Camel.StoreGetFolderFlags.NONE, Priority.DEFAULT, cancellable);

        if (folder == null) {
            throw new IOError.NOT_FOUND (
                kind == FolderKind.DRAFTS
                    ? _("No Drafts folder was found for this account.")
                    : _("No Sent folder was found for this account.")
            );
        }

        if (match == null) {
            match = new Folder () {
                name = folder.get_full_display_name () ?? folder.get_full_name (),
                full_name = folder.get_full_name (),
                flags = kind == FolderKind.SENT
                    ? (uint) Camel.FolderInfoFlags.TYPE_SENT
                    : (uint) Camel.FolderInfoFlags.TYPE_DRAFTS,
            };
        }

        mail_folder = match;
        string? appended = null;
        /* MessageInfo.@new is missing from some distro VAPIs (e.g. Ubuntu
         * EDS 3.56); FolderSummary.info_new_from_message is widely available. */
        Camel.MessageInfo? info = null;
        var summary = folder.get_folder_summary ();
        if (summary != null) {
            info = summary.info_new_from_message (mime);
            info.set_flags (Camel.MessageFlags.SEEN, Camel.MessageFlags.SEEN);
        }
        yield enter_camel (true);
        try {
            yield folder.append_message (mime, info, Priority.DEFAULT, cancellable, out appended);
        } finally {
            leave_camel (true);
        }

        Utils.sync_log ("saved copy in “%s” uid=%s".printf (
            match.name,
            appended != null && appended.length > 0 ? appended : "?"
        ));
        return appended;
    }

    private async Folder? find_special_folder (Account account, FolderKind kind, Cancellable? cancellable) {
        try {
            var folders = yield list_folders (account, cancellable, false);
            for (uint i = 0; i < folders.length; i++) {
                if (folders[i].kind == kind)
                    return folders[i];
            }
        } catch (Error e) {
            debug ("Could not look up special folder: %s", e.message);
        }
        return null;
    }

    private string? special_folder_name (Account account, FolderKind kind) {
        string? uri = null;
        if (kind == FolderKind.DRAFTS) {
            var source = extension_source (account, E.SOURCE_EXTENSION_MAIL_COMPOSITION);
            if (source != null) {
                var composition = (E.SourceMailComposition) source.get_extension (E.SOURCE_EXTENSION_MAIL_COMPOSITION);
                uri = composition.get_drafts_folder ();
            }
        } else if (kind == FolderKind.SENT) {
            var source = extension_source (account, E.SOURCE_EXTENSION_MAIL_SUBMISSION);
            if (source != null) {
                var submission = (E.SourceMailSubmission) source.get_extension (E.SOURCE_EXTENSION_MAIL_SUBMISSION);
                if (!submission.get_use_sent_folder ())
                    return null;
                uri = submission.get_sent_folder ();
            }
        }

        return folder_name_from_uri (uri);
    }

    private E.Source? extension_source (Account account, string extension) {
        if (account.source_uid == null)
            return null;

        var source = this.registry.ref_source (account.source_uid);
        if (source == null)
            return null;

        var mail_account = (E.SourceMailAccount) source.get_extension (E.SOURCE_EXTENSION_MAIL_ACCOUNT);
        var identity_uid = mail_account.get_identity_uid ();
        if (identity_uid != null) {
            var identity_source = this.registry.ref_source (identity_uid);
            if (identity_source != null && identity_source.has_extension (extension))
                return identity_source;
        }

        return source.has_extension (extension) ? source : null;
    }

    private static string? folder_name_from_uri (string? uri) {
        if (uri == null || uri.strip ().length == 0)
            return null;

        var value = uri.strip ();
        if (value.has_prefix ("folder://")) {
            var rest = value.substring (9);
            var slash = rest.index_of_char ('/');
            if (slash < 0 || slash + 1 >= rest.length)
                return null;
            value = Uri.unescape_string (rest.substring (slash + 1)) ?? rest.substring (slash + 1);
        }

        if (value.length == 0)
            return null;

        var leaf = value;
        var slash = value.last_index_of_char ('/');
        if (slash >= 0 && slash + 1 < value.length)
            leaf = value.substring (slash + 1);

        var down = leaf.down ();
        if (down == "mailfolders" || down == "users" || down == "messages")
            return null;

        return value;
    }

    private static void copy_network_user (Camel.Service from, Camel.Service to) {
        var src = from.ref_settings () as Camel.NetworkSettings;
        var dst = to.ref_settings () as Camel.NetworkSettings;
        if (src == null || dst == null)
            return;

        var user = src.dup_user ();
        if (user != null && user.length > 0 && dst.get_user ().length == 0)
            dst.set_user (user);

        var host = src.dup_host ();
        if (host != null && host.length > 0 && dst.get_host ().length == 0)
            dst.set_host (host);
    }

    private void ensure_service_user (Camel.Service service, Account account, E.Source source) {
        var settings = service.ref_settings () as Camel.NetworkSettings;
        if (settings == null)
            return;

        if (settings.get_user ().length > 0)
            return;

        if (source.has_extension (E.SOURCE_EXTENSION_AUTHENTICATION)) {
            var auth = (E.SourceAuthentication) source.get_extension (E.SOURCE_EXTENSION_AUTHENTICATION);
            var user = auth.get_user ();
            if (user != null && user.length > 0) {
                settings.set_user (user);
                return;
            }
        }

        var parent_uid = source.get_parent ();
        if (parent_uid != null) {
            var parent = this.registry.ref_source (parent_uid);
            if (parent != null && parent.has_extension (E.SOURCE_EXTENSION_AUTHENTICATION)) {
                var auth = (E.SourceAuthentication) parent.get_extension (E.SOURCE_EXTENSION_AUTHENTICATION);
                var user = auth.get_user ();
                if (user != null && user.length > 0) {
                    settings.set_user (user);
                    return;
                }
            }
        }

        var identity = get_identity (account);
        if (identity != null && identity.address.length > 0) {
            settings.set_user (identity.address);
            return;
        }

        if (account.email != null && account.email.length > 0)
            settings.set_user (account.email);
    }

    private static Camel.InternetAddress parse_addresses (string? raw) {
        return Utils.internet_address_from_header (raw);
    }

    private static void ensure_valid_recipients (Camel.InternetAddress addresses) throws Error {
        for (int i = 0; i < addresses.length (); i++) {
            string? name;
            string? email;
            if (!addresses.get (i, out name, out email))
                continue;

            var addr = email != null ? email.strip () : "";
            if (addr.length == 0)
                addr = (name ?? "").strip ();

            if (!is_valid_email (addr)) {
                throw new IOError.INVALID_ARGUMENT (
                    _("“%s” is not a valid email address. Group and personal names need a full address like name@example.com.").printf (
                        addr.length > 0 ? addr : _("recipient")
                    )
                );
            }
        }
    }

    private static bool is_valid_email (string addr) {
        var at = addr.index_of_char ('@');
        if (at <= 0 || at >= addr.length - 1)
            return false;

        var domain = addr.substring (at + 1);
        return domain.index_of_char ('.') > 0 && !addr.contains (" ");
    }
}
