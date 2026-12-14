/* Mail data types shared by every backend: identities, attachments, recipients, inline images, message content. */

public class Mail.Identity : Object {
    public string name { get; set; }
    public string address { get; set; }
    public string[] aliases { get; set; }
}

public class Mail.Attachment : Object {
    public string filename { get; set; }
    public string mime_type { get; set; }
    public Bytes data { get; set; }
    public File? file { get; set; }
    public string? content_id { get; set; }
    public bool inline_part { get; set; }
    /* Display size when data is not held in RAM (disk sidecar / pending). */
    public int64 size_bytes { get; set; default = -1; }

    public bool is_message {
        get {
            var type = this.mime_type ?? "";
            var name = this.filename ?? "";
            return type.has_prefix ("message/") || name.down ().has_suffix (".eml");
        }
    }

    public string save_filename {
        owned get {
            var name = Path.get_basename (this.filename ?? "");
            if (name.length == 0)
                name = "attachment";
            name = name.replace ("/", "-").replace ("\\", "-");
            if (this.is_message && !name.down ().has_suffix (".eml"))
                name += ".eml";
            return name;
        }
    }

    public string size_label {
        owned get {
            var n = resolved_size_bytes ();
            if (n <= 0)
                return "";
            return format_size (n);
        }
    }

    public int64 resolved_size_bytes () {
        if (this.data != null && this.data.get_size () > 0)
            return (int64) this.data.get_size ();
        if (this.size_bytes > 0)
            return this.size_bytes;
        if (this.file != null) {
            try {
                return (int64) this.file.query_info (
                    FileAttribute.STANDARD_SIZE,
                    FileQueryInfoFlags.NONE,
                    null
                ).get_size ();
            } catch (Error e) {
            }
        }
        return 0;
    }
}

public class Mail.Recipient : Object {
    public string name { get; set; default = ""; }
    public string email { get; set; default = ""; }

    public string chip_label {
        owned get {
            var display = Utils.sanitize_recipient_text (this.name);
            var addr = Utils.sanitize_recipient_text (this.email);
            if (display.length > 0 && !display.contains ("@"))
                return display;
            if (display.length > 0 && display.down () != addr.down ())
                return display;
            return addr;
        }
    }

    public string tooltip {
        owned get {
            var display = Utils.sanitize_recipient_text (this.name);
            var addr = Utils.sanitize_recipient_text (this.email);
            if (display.length > 0 && addr.length > 0 && display.down () != addr.down ())
                return "%s <%s>".printf (display, addr);
            if (addr.length > 0)
                return addr;
            return display;
        }
    }
}

public class Mail.InlineImage : Object {
    public string cid { get; set; default = ""; }
    public string mime_type { get; set; default = "application/octet-stream"; }
    public Bytes data { get; set; }
}

/* Bytes for cid: images of messages still alive. The reader asks for each
 * one by letterimg: after the text is already on screen. The table does not
 * own the message: the body cache does, and a weak notify drops the page. */
public class Mail.InlineImagePages {
    private static HashTable<string, InlineImageSet>? pages;
    private static uint64 next_token = 1;

    /* Same origin as the reader document. about:blank cannot request these
     * images, so the page and the pictures share this URL. */
    public const string DOCUMENT = "letterimg://page/";

    public static uint64 reserve () {
        return next_token++;
    }

    public static void publish (MessageContent content) {
        if (content.inline_token == 0 || content.inline_images == null)
            return;
        if (pages == null)
            pages = new HashTable<string, InlineImageSet> (str_hash, str_equal);
        var key = content.inline_token.to_string ();
        var set = new InlineImageSet ();
        for (uint i = 0; i < content.inline_images.length; i++)
            set.images.add (content.inline_images[i]);
        content.set_data ("letter-inline-pin", new InlineImagePin (key));
        pages.set (key, set);
    }

    public static void drop (string? key) {
        if (key == null || pages == null)
            return;
        pages.remove (key);
    }

    public static string uri (uint64 token, uint index) {
        /* The closing slash keeps …/1/ from matching the start of …/16/. */
        return "%s%s/%u/".printf (DOCUMENT, token.to_string (), index);
    }

    /* A saved body may already point at letterimg://page/<old>/<index>/.
     * Point those indexes at this session’s images. */
    public static string retarget_html (string html, uint64 token, uint count) {
        var builder = new StringBuilder ();
        int i = 0;
        while (i < html.length) {
            var at = html.index_of (DOCUMENT, i);
            if (at < 0) {
                builder.append (html.substring (i));
                break;
            }
            builder.append (html.substring (i, at - i));
            int next;
            uint index;
            if (!letterimg_index (html, at, out index, out next)) {
                builder.append (DOCUMENT);
                i = at + DOCUMENT.length;
                continue;
            }
            if (index < count)
                builder.append (uri (token, index));
            else
                builder.append (html.substring (at, next - at));
            i = next;
        }
        return builder.str;
    }

    private static bool letterimg_index (string html, int at, out uint index, out int next) {
        index = 0;
        next = at;
        int p = at + DOCUMENT.length;
        int token_end = p;
        while (token_end < html.length && digit_at (html, token_end))
            token_end++;
        if (token_end == p || token_end >= html.length || !slash_at (html, token_end))
            return false;
        int index_start = token_end + 1;
        int index_end = index_start;
        while (index_end < html.length && digit_at (html, index_end))
            index_end++;
        if (index_end == index_start)
            return false;
        index = (uint) int.parse (html.substring (index_start, index_end - index_start));
        next = index_end;
        if (next < html.length && slash_at (html, next))
            next++;
        return true;
    }

    private static bool digit_at (string text, int index) {
        unichar c = text.get_char (index);
        return c >= '0' && c <= '9';
    }

    private static bool slash_at (string text, int index) {
        return text.get_char (index) == '/';
    }

    public static InlineImage? lookup (string? uri) {
        uint64 token;
        uint index;
        if (!parse (uri, out token, out index) || pages == null)
            return null;
        var set = pages.get (token.to_string ());
        if (set == null || index >= set.images.length)
            return null;
        return set.images[index];
    }

    private static bool parse (string? uri, out uint64 token, out uint index) {
        token = 0;
        index = 0;
        if (uri == null)
            return false;
        var s = uri;
        var query = s.index_of_char ('?');
        if (query >= 0)
            s = s.substring (0, query);
        var hash = s.index_of_char ('#');
        if (hash >= 0)
            s = s.substring (0, hash);
        if (!s.has_prefix (DOCUMENT))
            return false;
        var rest = s.substring (DOCUMENT.length);
        if (rest.has_suffix ("/"))
            rest = rest.substring (0, rest.length - 1);
        var slash = rest.index_of_char ('/');
        if (slash <= 0)
            return false;
        var token_text = rest.substring (0, slash);
        var index_text = rest.substring (slash + 1);
        uint64 parsed_index = 0;
        if (!uint64.try_parse (token_text, out token) || !uint64.try_parse (index_text, out parsed_index))
            return false;
        if (parsed_index > uint.MAX)
            return false;
        index = (uint) parsed_index;
        return true;
    }
}

private class Mail.InlineImageSet : Object {
    public GenericArray<InlineImage> images = new GenericArray<InlineImage> ();
}

private class Mail.InlineImagePin : Object {
    public string key { get; private set; }

    public InlineImagePin (string key) {
        this.key = key;
    }

    ~InlineImagePin () {
        InlineImagePages.drop (this.key);
    }
}

public class Mail.MessageContent : Object {
    public string uid { get; set; }
    public string subject { get; set; }
    public string from { get; set; }
    public string? from_email { get; set; }
    public string to { get; set; }
    public string? cc { get; set; }
    public string? bcc { get; set; }
    public GenericArray<Recipient> to_recipients { get; set; }
    public GenericArray<Recipient> cc_recipients { get; set; }
    public GenericArray<Recipient> bcc_recipients { get; set; }
    public int64 date { get; set; }
    public string html { get; set; }
    public string? plain_text { get; set; }
    /* True when the body came from a text/html part (not text_to_html). */
    public bool rich_html { get; set; }
    /* letterimg: token. Zero when this message has no inline images. */
    public uint64 inline_token { get; set; }
    public GenericArray<InlineImage>? inline_images { get; set; }
    public bool has_remote_images { get; set; }
    /* Graph attachment classification. 3 keeps inline images in the body. */
    public const int GRAPH_PARTS_REV = 3;
    public int graph_parts_rev = 0;
    /* Graph: asked whether this is meeting mail (older caches did not). */
    public bool meeting_checked = false;

    /* The reader keeps letterimg: so the text can paint first. A reply still
     * needs ordinary data: URIs, which the outgoing path turns back into parts. */
    public string html_for_compose () {
        var result = this.html ?? "";
        if (this.inline_token == 0 || this.inline_images == null)
            return result;
        for (int i = (int) this.inline_images.length - 1; i >= 0; i--) {
            var image = this.inline_images[i];
            if (image == null || image.data == null)
                continue;
            unowned uint8[] raw = image.data.get_data ();
            var data_uri = "data:%s;base64,%s".printf (
                image.mime_type,
                Base64.encode (raw)
            );
            var current = InlineImagePages.uri (this.inline_token, (uint) i);
            var legacy = current.has_suffix ("/")
                ? current.substring (0, current.length - 1)
                : current;
            result = Utils.replace_literal (result, current, data_uri);
            result = Utils.replace_literal (result, legacy, data_uri);
        }
        return result;
    }
    /* An inline image in the saved copy is cut off. One server fetch replaces it. */
    public bool body_incomplete { get; set; }
    /* Empty MIME seen after a real download, not a tip that has not finished. */
    public bool shell_confirmed { get; set; }

    /* The list row can exist before Camel has From, Subject, or a body.
     * Parsing that object is the “(No subject)” / “Unknown sender” reader. */
    public bool is_unready_shell () {
        if (this.invitation != null)
            return false;
        if (this.attachments != null && this.attachments.length > 0)
            return false;
        if (this.inline_images != null && this.inline_images.length > 0)
            return false;
        if (this.plain_text != null && this.plain_text.strip ().length > 0)
            return false;
        if (this.html != null && this.html.strip ().length > 0
            && this.html != text_to_html (_("This message has no readable content.")))
            return false;
        if (this.to.strip ().length > 0)
            return false;
        return this.from == _("Unknown sender") && this.subject == _("(No subject)");
    }

    public static bool mime_unready_shell (Camel.MimeMessage mime) {
        if ((mime.get_subject () ?? "").strip ().length > 0)
            return false;
        if (Utils.format_internet_address (mime.get_from ()).strip ().length > 0)
            return false;
        if ((Utils.address_email (mime.get_from ()) ?? "").strip ().length > 0)
            return false;
        var to = Utils.format_internet_address (mime.get_recipients (Camel.RECIPIENT_TYPE_TO));
        if (to.strip ().length > 0)
            return false;
        return true;
    }
    public GenericArray<Attachment> attachments { get; set; }
    public Invitation? invitation { get; set; }
    public string? message_id { get; set; }
    public string? in_reply_to { get; set; }
    public string? references { get; set; }
    public string? thread_index { get; set; }
    public string? thread_topic { get; set; }
    public string? conversation_id { get; set; }
    /* Message-ID hashes this reply stays with. Field, not a property:
     * uint64[] is not a valid GObject property type. */
    public uint64[]? ancestor_refs;
    public bool high_priority { get; set; }

    public static bool mime_has_high_priority (Camel.MimeMessage mime) {
        var medium = (Camel.Medium) mime;
        var importance = (medium.get_header ("Importance") ?? "").strip ().down ();
        if (importance == "high")
            return true;
        var ms = (medium.get_header ("X-MSMail-Priority") ?? "").strip ().down ();
        if (ms == "high")
            return true;
        var priority = (medium.get_header ("Priority") ?? "").strip ().down ();
        if (priority == "urgent")
            return true;
        var x_priority = (medium.get_header ("X-Priority") ?? "").strip ();
        if (x_priority.length > 0) {
            var first = x_priority.get_char (0);
            if (first == '1' || first == '2')
                return true;
        }
        return false;
    }

    public static void apply_priority_headers (Camel.MimeMessage mime, bool high) {
        var medium = (Camel.Medium) mime;
        if (high) {
            medium.set_header ("Importance", "high");
            medium.set_header ("X-Priority", "1");
            medium.set_header ("Priority", "urgent");
            medium.set_header ("X-MSMail-Priority", "High");
            return;
        }
        medium.remove_header ("Importance");
        medium.remove_header ("X-Priority");
        medium.remove_header ("Priority");
        medium.remove_header ("X-MSMail-Priority");
    }

    /* A cancelled or cut-off download leaves a MIME file that ends inside an
     * image. WebKit then blinks that picture. PNG/JPEG/GIF/WEBP that do not
     * finish their container are incomplete; SVG and other types are left. */
    public static bool mime_body_incomplete (Camel.MimeMessage mime) {
        var incomplete = false;
        mime.foreach_part ((message, part, parent) => {
            if (incomplete)
                return false;
            var type = part.get_content_type ();
            if (type == null || !type.@is ("image", "*"))
                return true;
            var simple = type.simple ().down ();
            if (simple.has_prefix ("image/svg"))
                return true;
            var bytes = decode_part_bytes (part.get_content ());
            if (bytes == null || image_bytes_incomplete (simple, bytes))
                incomplete = true;
            return !incomplete;
        });
        return incomplete;
    }

    private static bool image_bytes_incomplete (string mime_type, Bytes bytes) {
        unowned uint8[] data = bytes.get_data ();
        if (data.length < 8)
            return true;
        if (mime_type.has_prefix ("image/png") || png_signature (data))
            return png_incomplete (data);
        if (mime_type.has_prefix ("image/jpeg") || mime_type.has_prefix ("image/jpg")
            || (data[0] == 0xff && data[1] == 0xd8))
            return data[data.length - 2] != 0xff || data[data.length - 1] != 0xd9;
        if (mime_type.has_prefix ("image/gif"))
            return data[data.length - 1] != 0x3b;
        if (mime_type.has_prefix ("image/webp"))
            return webp_incomplete (data);
        return false;
    }

    private static bool png_signature (uint8[] data) {
        return data.length >= 8
            && data[0] == 0x89 && data[1] == 0x50 && data[2] == 0x4e && data[3] == 0x47
            && data[4] == 0x0d && data[5] == 0x0a && data[6] == 0x1a && data[7] == 0x0a;
    }

    private static bool png_incomplete (uint8[] data) {
        if (!png_signature (data))
            return true;
        uint pos = 8;
        var saw_iend = false;
        while (pos + 8 <= data.length) {
            uint32 len = ((uint32) data[pos] << 24)
                | ((uint32) data[pos + 1] << 16)
                | ((uint32) data[pos + 2] << 8)
                | (uint32) data[pos + 3];
            var iend = data[pos + 4] == 'I' && data[pos + 5] == 'E'
                && data[pos + 6] == 'N' && data[pos + 7] == 'D';
            uint64 next = (uint64) pos + 12 + (uint64) len;
            if (next > data.length)
                return true;
            pos = (uint) next;
            if (iend) {
                saw_iend = true;
                break;
            }
        }
        return !saw_iend;
    }

    private static bool webp_incomplete (uint8[] data) {
        if (data.length < 12)
            return true;
        if (data[0] != 'R' || data[1] != 'I' || data[2] != 'F' || data[3] != 'F')
            return true;
        uint32 size = (uint32) data[4]
            | ((uint32) data[5] << 8)
            | ((uint32) data[6] << 16)
            | ((uint32) data[7] << 24);
        return (uint64) data.length < (uint64) size + 8;
    }

    public static MessageContent from_mime (string uid, Camel.MimeMessage mime) {
        var subject = mime.get_subject ();
        if (subject == null || subject.length == 0)
            subject = _("(No subject)");

        var from_email = Utils.address_email (mime.get_from ());
        var from = Utils.format_internet_address (mime.get_from ());
        if (from.length == 0)
            from = _("Unknown sender");

        var to_list = mime.get_recipients (Camel.RECIPIENT_TYPE_TO);
        var cc_list = mime.get_recipients (Camel.RECIPIENT_TYPE_CC);
        var bcc_list = mime.get_recipients (Camel.RECIPIENT_TYPE_BCC);
        var to = Utils.format_internet_address (to_list);
        var cc = Utils.format_internet_address (cc_list);
        var bcc = Utils.format_internet_address (bcc_list);
        if (cc != null && cc.length == 0)
            cc = null;
        if (bcc != null && bcc.length == 0)
            bcc = null;
        var to_recipients = Utils.recipients_from_address (to_list);
        var cc_recipients = Utils.recipients_from_address (cc_list);
        var bcc_recipients = Utils.recipients_from_address (bcc_list);

        int offset = 0;
        int64 date = (int64) mime.get_date (out offset);
        if (date <= 0)
            date = (int64) mime.get_date_received (out offset);

        string? html = null;
        string? text = null;
        string? calendar = null;
        var images = new GenericArray<InlineImage> ();
        var attachments = new GenericArray<Attachment> ();
        var inside_nested = new HashTable<Camel.MimePart, uint> (direct_hash, direct_equal);

        mime.foreach_part ((message, part, parent) => {
            if (parent != null && (is_opaque_message (parent) || inside_nested.contains (parent))) {
                inside_nested.set (part, 1);
                return true;
            }
            collect_calendar (part, ref calendar);
            collect_body (part, ref html, ref text);
            collect_cid_image (part, images);
            collect_attachment (part, attachments);
            return true;
        });
        if (html == null && text == null)
            collect_body (mime, ref html, ref text);
        if (calendar == null)
            collect_calendar (mime, ref calendar);

        var invitation = CalendarStore.parse (calendar);
        var incomplete = mime_body_incomplete (mime);
        uint64 inline_token = 0;
        if (images.length > 0)
            inline_token = InlineImagePages.reserve ();
        string body;
        var rich_html = false;
        if (html != null && html.strip ().length > 0) {
            body = rewrite_cids (html, images, inline_token);
            rich_html = true;
        } else if (text != null && text.strip ().length > 0) {
            body = text_to_html (text);
        } else if (invitation != null) {
            body = text_to_html (invitation.fallback_text ());
        } else {
            body = text_to_html (_("This message has no readable content."));
        }

        var content = new MessageContent () {
            uid = uid,
            subject = subject,
            from = from,
            from_email = from_email,
            to = to,
            cc = cc,
            bcc = bcc,
            to_recipients = to_recipients,
            cc_recipients = cc_recipients,
            bcc_recipients = bcc_recipients,
            date = date,
            html = body,
            plain_text = text,
            rich_html = rich_html,
            inline_token = inline_token,
            inline_images = images.length > 0 ? images : null,
            has_remote_images = Utils.html_has_remote_images (body),
            body_incomplete = incomplete,
            attachments = attachments,
            invitation = invitation,
            message_id = mime.get_message_id (),
            in_reply_to = ((Camel.Medium) mime).get_header ("In-Reply-To"),
            references = ((Camel.Medium) mime).get_header ("References"),
            thread_index = ((Camel.Medium) mime).get_header ("Thread-Index"),
            thread_topic = ((Camel.Medium) mime).get_header ("Thread-Topic"),
            conversation_id = ((Camel.Medium) mime).get_header ("Conversation-ID"),
            high_priority = mime_has_high_priority (mime),
        };
        if (inline_token != 0)
            InlineImagePages.publish (content);
        return content;
    }

    private static void collect_body (Camel.MimePart part, ref string? html, ref string? text) {
        if (is_file_attachment (part) || is_cid_image (part))
            return;

        var type = part.get_content_type ();
        var wrapper = part.get_content ();
        if (type == null || wrapper == null)
            return;

        if (type.@is ("text", "html") && (html == null || html.length == 0))
            html = decode_part_text (wrapper);
        else if (type.@is ("text", "plain") && (text == null || text.length == 0))
            text = decode_part_text (wrapper);
    }

    private static void collect_cid_image (Camel.MimePart part, GenericArray<InlineImage> images) {
        if (!is_cid_image (part))
            return;

        var bytes = decode_part_bytes (part.get_content ());
        if (bytes == null)
            return;

        var cid = strip_cid (part.get_content_id ());
        if (cid.length == 0)
            return;

        var type = part.get_content_type ();
        images.add (new InlineImage () {
            cid = cid,
            mime_type = type != null ? type.simple () : "image/png",
            data = bytes,
        });
    }

    private static void collect_calendar (Camel.MimePart part, ref string? ics) {
        if (ics != null && ics.length > 0)
            return;

        var type = part.get_content_type ();
        var wrapper = part.get_content ();
        if (type == null || wrapper == null)
            return;
        if (!type.@is ("text", "calendar") && !type.@is ("application", "ics"))
            return;

        var text = decode_part_text (wrapper);
        if (text != null && text.contains ("BEGIN:VCALENDAR"))
            ics = text;
    }

    private static void collect_attachment (Camel.MimePart part, GenericArray<Attachment> attachments) {
        if (is_protocol_part (part))
            return;
        /* A real file (Content-Disposition: attachment) stays a chip even when
         * the part also carries a Content-ID. Inline images are promoted later
         * if the HTML never references that id. */
        var disposition = part.get_disposition ();
        var filed = disposition != null && disposition.down () == "attachment";
        if (is_cid_image (part) && !filed)
            return;
        if (!is_opaque_message (part) && !is_file_attachment (part))
            return;

        var type = part.get_content_type ();
        if (type != null && (type.@is ("text", "calendar") || type.@is ("application", "ics")))
            return;

        var bytes = decode_part_bytes (part.get_content ());
        if (bytes == null || bytes.get_size () == 0)
            return;

        attachments.add (new Attachment () {
            filename = attachment_filename (part),
            mime_type = type != null ? type.simple () : "application/octet-stream",
            data = bytes,
        });
    }

    private static bool is_opaque_message (Camel.MimePart part) {
        var type = part.get_content_type ();
        if (type != null && type.@is ("message", "*"))
            return true;

        var filename = part.get_filename ();
        return filename != null && filename.down ().has_suffix (".eml");
    }

    private static bool is_protocol_part (Camel.MimePart part) {
        var type = part.get_content_type ();
        if (type != null
            && (type.@is ("application", "pkcs7-signature")
                || type.@is ("application", "x-pkcs7-signature")
                || type.@is ("application", "pgp-signature")))
            return true;

        var filename = part.get_filename ();
        if (filename == null || filename.length == 0)
            return false;

        var down = filename.down ();
        return down == "smime.p7s"
            || down == "signature.asc"
            || down == "daticert.xml";
    }

    private static string attachment_filename (Camel.MimePart part) {
        if (is_opaque_message (part)) {
            var nested = part as Camel.MimeMessage;
            if (nested == null)
                nested = part.get_content () as Camel.MimeMessage;
            if (nested != null) {
                var subject = nested.get_subject ();
                if (subject != null && subject.strip ().length > 0)
                    return subject.strip ();
            }
        }

        var filename = part.get_filename ();
        if (filename != null && filename.length > 0)
            return filename;

        var type = part.get_content_type ();
        var named = type != null ? type.param ("name") : null;
        if (named != null && named.length > 0)
            return named;

        return is_opaque_message (part) ? _("Forwarded message") : _("Attachment");
    }

    private static bool is_cid_image (Camel.MimePart part) {
        var type = part.get_content_type ();
        var cid = part.get_content_id ();
        return type != null && type.@is ("image", "*") && cid != null && cid.length > 0;
    }

    private static bool is_file_attachment (Camel.MimePart part) {
        var disposition = part.get_disposition ();
        if (disposition != null && disposition.down () == "attachment")
            return true;

        var filename = part.get_filename ();
        if (filename == null || filename.length == 0)
            return false;

        return !is_cid_image (part);
    }

    private static string strip_cid (string? cid) {
        if (cid == null || cid.length == 0)
            return "";

        var builder = new StringBuilder ();
        for (int i = 0; i < cid.length; i++) {
            var ch = cid[i];
            if (ch == '<' || ch == '>')
                continue;
            builder.append_c (ch);
        }
        return builder.str.strip ();
    }

    /* Longer cid first, so a short id does not eat the start of a longer one.
     * Match is ASCII-case-insensitive and accepts cid: with @ encoded as %40. */
    public static string rewrite_cid_html (
        string html,
        GenericArray<InlineImage> images,
        uint64 token
    ) {
        if (token == 0 || images.length == 0)
            return html;

        var done = new bool[images.length];
        var result = html;
        for (uint n = 0; n < images.length; n++) {
            uint best = images.length;
            for (uint i = 0; i < images.length; i++) {
                if (done[i] || images[i].cid == null || images[i].cid.length == 0)
                    continue;
                if (best == images.length || images[i].cid.length > images[best].cid.length)
                    best = i;
            }
            if (best == images.length)
                break;
            done[best] = true;
            result = replace_cid_form (
                result,
                images[best].cid,
                InlineImagePages.uri (token, best)
            );
        }
        return result;
    }

    private static string rewrite_cids (string html, GenericArray<InlineImage> images, uint64 token) {
        return rewrite_cid_html (html, images, token);
    }

    private static string replace_cid_form (string html, string cid, string uri) {
        var result = replace_ascii_ci (html, "cid:" + cid, uri);
        var unescaped = Uri.unescape_string (cid);
        if (unescaped != null && unescaped.length > 0 && unescaped != cid)
            result = replace_ascii_ci (result, "cid:" + unescaped, uri);
        if (cid.contains ("@"))
            result = replace_ascii_ci (result, "cid:" + cid.replace ("@", "%40"), uri);
        return result;
    }

    /* Content-IDs are ASCII. Walk bytes so a UTF-8 body keeps the same length. */
    private static string ascii_down (string text) {
        uint8[] raw = text.data;
        var builder = new StringBuilder.sized (raw.length);
        for (int i = 0; i < raw.length; i++) {
            uint8 ch = raw[i];
            if (ch >= 'A' && ch <= 'Z')
                ch = (uint8) (ch + 32);
            builder.append_c ((char) ch);
        }
        return builder.str;
    }

    private static string replace_ascii_ci (string html, string needle, string replacement) {
        if (needle.length == 0)
            return html;
        var down_html = ascii_down (html);
        var down_needle = ascii_down (needle);
        var builder = new StringBuilder ();
        int i = 0;
        while (i < html.length) {
            var at = down_html.index_of (down_needle, i);
            if (at < 0) {
                builder.append (html.substring (i));
                break;
            }
            builder.append (html.substring (i, at - i));
            builder.append (replacement);
            i = at + needle.length;
        }
        return builder.str;
    }

    private static string decode_part_text (Camel.DataWrapper wrapper) {
        var bytes = decode_part_bytes (wrapper);
        if (bytes == null)
            return "";

        string charset = "utf-8";
        var type = wrapper.get_mime_type_field ();
        if (type != null) {
            var param = type.param ("charset");
            if (param != null && param.length > 0)
                charset = param;
        }

        unowned uint8[] data = bytes.get_data ();
        try {
            return convert ((string) data, data.length, "UTF-8", charset);
        } catch (Error e) {
            return (string) data;
        }
    }

    private static Bytes? decode_part_bytes (Camel.DataWrapper? wrapper) {
        if (wrapper == null)
            return null;

        var output = new MemoryOutputStream.resizable ();
        try {
            wrapper.decode_to_output_stream_sync (output);
            output.close ();
        } catch (Error e) {
            warning ("Could not decode message part: %s", e.message);
            return null;
        }

        var bytes = output.steal_as_bytes ();
        return bytes.get_size () == 0 ? null : bytes;
    }

    public static string text_to_html (string text) {
        var escaped = Markup.escape_text (text).replace ("\n", "<br>\n");
        return "<!DOCTYPE html><html><head><meta charset=\"utf-8\"></head><body>%s</body></html>".printf (escaped);
    }
}
