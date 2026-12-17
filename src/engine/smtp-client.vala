/**
 * Bare SMTP over GIO TLS — no Camel.
 * Implicit TLS (port 465) or STARTTLS (587). AUTH LOGIN.
 */
public errordomain LetterSmtp.Error {
    PROTOCOL,
    AUTH,
    IO
}

public class LetterSmtp.Client : Object {
    private IOStream? stream;
    private DataInputStream? input;
    private DataOutputStream? output;

    /* Any certificate: only when the user said so in Online Accounts. */
    public bool accept_invalid { get; set; default = false; }

    public void connect_host (
        string host,
        uint16 port,
        bool starttls,
        Cancellable? cancellable = null
    ) throws GLib.Error {
        if (starttls && port != 465)
            connect_starttls (host, port, cancellable);
        else
            connect_implicit_tls (host, port == 0 ? 465 : port, cancellable);
    }

    public void connect_implicit_tls (
        string host,
        uint16 port = 465,
        Cancellable? cancellable = null
    ) throws GLib.Error {
        var client = new SocketClient () {
            tls = true,
            tls_validation_flags = TlsCertificateFlags.VALIDATE_ALL,
        };
        if (this.accept_invalid) {
            client.event.connect ((event, connectable, stream) => {
                if (event == SocketClientEvent.TLS_HANDSHAKING && stream is TlsClientConnection)
                    ((TlsClientConnection) stream).accept_certificate.connect (() => true);
            });
        }
        var conn = client.connect_to_host (host, port, cancellable);
        bind_stream (conn);
        expect (220, cancellable);
    }

    public void connect_starttls (
        string host,
        uint16 port = 587,
        Cancellable? cancellable = null
    ) throws GLib.Error {
        var client = new SocketClient ();
        var conn = client.connect_to_host (host, port, cancellable);
        bind_stream (conn);
        expect (220, cancellable);
        ehlo (host, cancellable);
        write_line ("STARTTLS", cancellable);
        expect (220, cancellable);

        /* SocketConnectable identity is required for VALIDATE_ALL — without it
         * GIO rejects the peer cert as “unacceptable” (Hotmail/Office365 :587).
         * Implicit TLS (:465) is fine: SocketClient sets identity from the host. */
        var identity = new NetworkAddress (host, port);
        var tls = TlsClientConnection.@new (conn, identity);
        tls.set_validation_flags (TlsCertificateFlags.VALIDATE_ALL);
        if (this.accept_invalid)
            tls.accept_certificate.connect (() => true);
        tls.handshake (cancellable);
        bind_stream (tls);
    }

    private void bind_stream (IOStream stream) {
        this.stream = stream;
        /* close_base_stream must stay false: after STARTTLS we replace these
         * filters with ones on the TLS connection. Default true would close the
         * TCP streams under TlsClientConnection and yield G_TLS_ERROR_CERTIFICATE_REQUIRED
         * (“Il server richiede un certificato TLS”) on the next EHLO/AUTH. */
        this.input = new DataInputStream (stream.get_input_stream ());
        this.input.set_close_base_stream (false);
        this.input.set_newline_type (DataStreamNewlineType.LF);
        this.output = new DataOutputStream (stream.get_output_stream ());
        this.output.set_close_base_stream (false);
    }

    public void ehlo (string host, Cancellable? cancellable = null) throws GLib.Error {
        var name = (host != null && host.length > 0 && !host.contains (" ")) ? host : "letter";
        write_line ("EHLO %s".printf (name), cancellable);
        read_multiline (250, cancellable);
    }

    public void auth_login (
        string username,
        string password,
        Cancellable? cancellable = null
    ) throws GLib.Error {
        write_line ("AUTH LOGIN", cancellable);
        expect (334, cancellable);
        write_line (Base64.encode (username.data), cancellable);
        expect (334, cancellable);
        write_line (Base64.encode (password.data), cancellable);
        string text;
        var code = read_reply (cancellable, out text);
        if (code != 235) {
            throw new LetterSmtp.Error.AUTH ("AUTH LOGIN failed (%d): %s".printf (code, text));
        }
    }

    public void auth_xoauth2 (
        string username,
        string access_token,
        Cancellable? cancellable = null
    ) throws GLib.Error {
        var raw = "user=%s\u0001auth=Bearer %s\u0001\u0001".printf (username, access_token);
        write_line ("AUTH XOAUTH2 %s".printf (Base64.encode (raw.data)), cancellable);
        string text;
        var code = read_reply (cancellable, out text);
        if (code != 235) {
            throw new LetterSmtp.Error.AUTH ("AUTH XOAUTH2 failed (%d): %s".printf (code, text));
        }
    }

    public void send_mail (
        string from_addr,
        GenericArray<string> recipients,
        string rfc822,
        Cancellable? cancellable = null
    ) throws GLib.Error {
        if (recipients.length == 0) {
            throw new LetterSmtp.Error.PROTOCOL ("No SMTP recipients");
        }
        write_line ("MAIL FROM:<%s>".printf (bare_addr (from_addr)), cancellable);
        expect (250, cancellable);
        for (uint i = 0; i < recipients.length; i++) {
            write_line ("RCPT TO:<%s>".printf (bare_addr (recipients[i])), cancellable);
            expect (250, cancellable);
        }
        write_line ("DATA", cancellable);
        expect (354, cancellable);
        var normalized = rfc822.replace ("\r\n", "\n").replace ("\r", "\n");
        var lines = normalized.split ("\n");
        for (uint i = 0; i < lines.length; i++) {
            var line = lines[i];
            if (line.has_prefix ("."))
                line = "." + line;
            this.output.put_string (line + "\r\n", cancellable);
        }
        this.output.put_string (".\r\n", cancellable);
        this.output.flush (cancellable);
        expect (250, cancellable);
    }

    public void quit (Cancellable? cancellable = null) {
        try {
            write_line ("QUIT", cancellable);
            string ignore;
            read_reply (cancellable, out ignore);
        } catch (GLib.Error e) {
        }
        try {
            this.stream?.close (null);
        } catch (GLib.Error e) {
        }
        this.stream = null;
        this.input = null;
        this.output = null;
    }

    private void expect (int want, Cancellable? cancellable) throws GLib.Error {
        string text;
        var code = read_reply (cancellable, out text);
        if (code != want) {
            throw new LetterSmtp.Error.PROTOCOL (
                "SMTP expected %d, got %d: %s".printf (want, code, text)
            );
        }
    }

    private void read_multiline (int want, Cancellable? cancellable) throws GLib.Error {
        while (true) {
            var line = read_line (cancellable);
            if (line == null) {
                throw new LetterSmtp.Error.IO ("SMTP connection closed");
            }
            if (line.length < 3) {
                throw new LetterSmtp.Error.PROTOCOL ("Short SMTP reply: %s".printf (line));
            }
            int code = int.parse (line.substring (0, 3));
            if (line.length >= 4 && line[3] == '-')
                continue;
            if (code != want) {
                throw new LetterSmtp.Error.PROTOCOL (
                    "SMTP expected %d, got %d: %s".printf (want, code, line)
                );
            }
            return;
        }
    }

    private int read_reply (Cancellable? cancellable, out string text) throws GLib.Error {
        var line = read_line (cancellable);
        if (line == null) {
            throw new LetterSmtp.Error.IO ("SMTP connection closed");
        }
        text = line;
        if (line.length < 3) {
            throw new LetterSmtp.Error.PROTOCOL ("Short SMTP reply: %s".printf (line));
        }
        while (line.length >= 4 && line[3] == '-') {
            line = read_line (cancellable);
            if (line == null) {
                throw new LetterSmtp.Error.IO ("SMTP connection closed mid-reply");
            }
            text = line;
        }
        return int.parse (text.substring (0, 3));
    }

    private void write_line (string line, Cancellable? cancellable) throws GLib.Error {
        this.output.put_string (line + "\r\n", cancellable);
        this.output.flush (cancellable);
    }

    private string? read_line (Cancellable? cancellable) throws GLib.Error {
        var line = this.input.read_line (null, cancellable);
        if (line != null && line.has_suffix ("\r"))
            return line.substring (0, line.length - 1);
        return line;
    }

    private static string bare_addr (string raw) {
        var s = raw.strip ();
        var lt = s.index_of_char ('<');
        var gt = s.index_of_char ('>');
        if (lt >= 0 && gt > lt)
            return s.substring (lt + 1, gt - lt - 1).strip ();
        return s;
    }
}

/** Build a minimal RFC822 message for SMTP (no Camel). */
public class LetterSmtp.MimeBuilder : Object {
    public static string build (
        string from_name,
        string from_addr,
        GenericArray<string> to,
        GenericArray<string> cc,
        GenericArray<string> bcc,
        string subject,
        string plain,
        string? html,
        GenericArray<Mail.Attachment>? attachments,
        string? in_reply_to,
        string? references,
        bool high_priority
    ) {
        var sb = new StringBuilder ();
        var date = new DateTime.now_local ().format ("%a, %d %b %Y %H:%M:%S %z");
        var msgid = "<%s@%s>".printf (
            Uuid.string_random (),
            domain_of (from_addr) ?? "localhost"
        );

        sb.append ("From: %s\r\n".printf (format_mailbox (from_name, from_addr)));
        if (to.length > 0)
            sb.append ("To: %s\r\n".printf (join_addrs (to)));
        if (cc.length > 0)
            sb.append ("Cc: %s\r\n".printf (join_addrs (cc)));
        sb.append ("Subject: %s\r\n".printf (encode_header (
            subject.strip ().length > 0 ? subject.strip () : _("(No subject)")
        )));
        sb.append ("Date: %s\r\n".printf (date));
        sb.append ("Message-ID: %s\r\n".printf (msgid));
        sb.append ("MIME-Version: 1.0\r\n");
        if (in_reply_to != null && in_reply_to.length > 0)
            sb.append ("In-Reply-To: %s\r\n".printf (in_reply_to));
        if (references != null && references.length > 0)
            sb.append ("References: %s\r\n".printf (references));
        if (high_priority) {
            sb.append ("X-Priority: 1\r\n");
            sb.append ("Importance: high\r\n");
        }

        var inlines = new GenericArray<Mail.Attachment> ();
        var use_html = html;
        if (html != null && html.contains ("data:image/"))
            use_html = Mail.MailSession.extract_inline_data_images (html, inlines);

        var has_html = use_html != null && use_html.strip ().length > 0;
        var has_files = attachments != null && attachments.length > 0;
        var has_inline = inlines.length > 0;
        var plain_body = plain ?? "";

        if (!has_html && !has_files && !has_inline) {
            append_text_part (sb, "text/plain", plain_body);
            if (!sb.str.has_suffix ("\n"))
                sb.append ("\r\n");
            return sb.str;
        }

        if (has_files) {
            var mixed = "letter-mixed-%s".printf (Uuid.string_random ());
            sb.append ("Content-Type: multipart/mixed; boundary=\"%s\"\r\n\r\n".printf (mixed));
            sb.append ("--%s\r\n".printf (mixed));
            append_related_or_body (sb, plain_body, use_html, inlines);
            for (uint i = 0; i < attachments.length; i++) {
                if (attachments[i].inline_part)
                    continue;
                sb.append ("--%s\r\n".printf (mixed));
                append_attachment (sb, attachments[i]);
            }
            sb.append ("--%s--\r\n".printf (mixed));
            return sb.str;
        }

        append_related_or_body (sb, plain_body, use_html, inlines);
        return sb.str;
    }

    private static void append_related_or_body (
        StringBuilder sb,
        string plain,
        string? html,
        GenericArray<Mail.Attachment> inlines
    ) {
        if (inlines.length == 0) {
            append_body_headers_and_content (sb, plain, html);
            return;
        }
        var rel = "letter-rel-%s".printf (Uuid.string_random ());
        sb.append ("Content-Type: multipart/related; boundary=\"%s\"\r\n\r\n".printf (rel));
        sb.append ("--%s\r\n".printf (rel));
        append_body_headers_and_content (sb, plain, html);
        for (uint i = 0; i < inlines.length; i++) {
            sb.append ("--%s\r\n".printf (rel));
            append_inline (sb, inlines[i]);
        }
        sb.append ("--%s--\r\n".printf (rel));
    }

    private static void append_body_part (StringBuilder sb, string plain, string? html) {
        append_body_headers_and_content (sb, plain, html);
        if (!sb.str.has_suffix ("\n"))
            sb.append ("\r\n");
    }

    private static void append_body_headers_and_content (
        StringBuilder sb,
        string plain,
        string? html
    ) {
        var has_html = html != null && html.strip ().length > 0;
        if (!has_html) {
            append_text_part (sb, "text/plain", plain);
            return;
        }
        var alt = "letter-alt-%s".printf (Uuid.string_random ());
        sb.append ("Content-Type: multipart/alternative; boundary=\"%s\"\r\n\r\n".printf (alt));
        sb.append ("--%s\r\n".printf (alt));
        append_text_part (sb, "text/plain", plain);
        sb.append ("\r\n--%s\r\n".printf (alt));
        append_text_part (sb, "text/html", html);
        sb.append ("\r\n--%s--\r\n".printf (alt));
    }

    /* RFC 5322 §2.1.1: at most 998 octets per line. Compose HTML from WebKit
     * is often a single line, so long parts go out quoted-printable (soft
     * breaks the reader never sees); everything else stays 8bit as before. */
    private const int MAX_LINE_OCTETS = 998;

    /* An iTIP answer (RFC 6047): a short text for people, and the
     * text/calendar part calendars act on. */
    public static string build_imip_reply (
        string from_name,
        string from_addr,
        string organizer,
        string subject,
        string plain,
        string ics
    ) {
        var sb = new StringBuilder ();
        var to = new GenericArray<string> ();
        to.add (organizer);
        sb.append ("From: %s\r\n".printf (format_mailbox (from_name, from_addr)));
        sb.append ("To: %s\r\n".printf (join_addrs (to)));
        sb.append ("Subject: %s\r\n".printf (encode_header (subject)));
        sb.append ("Date: %s\r\n".printf (new DateTime.now_local ().format ("%a, %d %b %Y %H:%M:%S %z")));
        sb.append ("Message-ID: <%s@%s>\r\n".printf (Uuid.string_random (), domain_of (from_addr) ?? "localhost"));
        sb.append ("MIME-Version: 1.0\r\n");
        var boundary = "letter-alt-%s".printf (Uuid.string_random ());
        sb.append ("Content-Type: multipart/alternative; boundary=\"%s\"\r\n\r\n".printf (boundary));
        sb.append ("--%s\r\n".printf (boundary));
        append_text_part (sb, "text/plain", plain);
        sb.append ("\r\n--%s\r\n".printf (boundary));
        sb.append ("Content-Type: text/calendar; charset=UTF-8; method=REPLY\r\n");
        sb.append ("Content-Transfer-Encoding: base64\r\n\r\n");
        var encoded = Base64.encode (ics.data);
        for (int i = 0; i < encoded.length; i += 76)
            sb.append ("%s\r\n".printf (encoded.substring (i, int.min (76, encoded.length - i))));
        sb.append ("--%s--\r\n".printf (boundary));
        return sb.str;
    }

    private static void append_text_part (StringBuilder sb, string mime_type, string text) {
        sb.append ("Content-Type: %s; charset=UTF-8\r\n".printf (mime_type));
        if (!has_long_line (text)) {
            sb.append ("Content-Transfer-Encoding: 8bit\r\n\r\n");
            sb.append (text);
            return;
        }
        sb.append ("Content-Transfer-Encoding: quoted-printable\r\n\r\n");
        sb.append (encode_quoted_printable (text));
    }

    internal static bool has_long_line (string text) {
        int run = 0;
        for (int i = 0; i < text.length; i++) {
            var c = text[i];
            if (c == '\n' || c == '\r') {
                run = 0;
                continue;
            }
            if (++run > MAX_LINE_OCTETS)
                return true;
        }
        return false;
    }

    /* RFC 2045 §6.7, on UTF-8 bytes. Hard line breaks become CRLF; encoded
     * lines stay within 76 characters including the soft-break “=”. */
    internal static string encode_quoted_printable (string text) {
        const int LIMIT = 76;
        var out = new StringBuilder ();
        int col = 0;
        unowned uint8[] data = text.data;
        int n = text.length;
        for (int i = 0; i < n; i++) {
            uint8 b = data[i];
            if (b == '\r' && i + 1 < n && data[i + 1] == '\n')
                continue; /* the \n that follows emits the break */
            if (b == '\n' || b == '\r') {
                out.append ("\r\n");
                col = 0;
                continue;
            }
            bool at_line_end = i + 1 >= n || data[i + 1] == '\n' || data[i + 1] == '\r';
            bool literal = (b >= 33 && b <= 126 && b != '=')
                || ((b == ' ' || b == '\t') && !at_line_end);
            int width = literal ? 1 : 3;
            if (col + width > LIMIT - 1) {
                out.append ("=\r\n");
                col = 0;
            }
            if (literal)
                out.append_c ((char) b);
            else
                out.append ("=%02X".printf (b));
            col += width;
        }
        return out.str;
    }

    private static void append_inline (StringBuilder sb, Mail.Attachment att) {
        var name = att.save_filename;
        var type = att.mime_type ?? "image/png";
        var cid = att.content_id ?? name;
        sb.append ("Content-Type: %s; name=\"%s\"\r\n".printf (type, escape_quote (name)));
        sb.append ("Content-Transfer-Encoding: base64\r\n");
        sb.append ("Content-ID: <%s>\r\n".printf (cid));
        sb.append ("Content-Disposition: inline; filename=\"%s\"\r\n\r\n".printf (
            escape_quote (name)
        ));
        append_base64 (sb, att);
    }

    private static void append_attachment (StringBuilder sb, Mail.Attachment att) {
        var name = att.save_filename;
        var type = att.mime_type ?? "application/octet-stream";
        sb.append ("Content-Type: %s; name=\"%s\"\r\n".printf (type, escape_quote (name)));
        sb.append ("Content-Transfer-Encoding: base64\r\n");
        sb.append ("Content-Disposition: attachment; filename=\"%s\"\r\n\r\n".printf (
            escape_quote (name)
        ));
        append_base64 (sb, att);
    }

    private static void append_base64 (StringBuilder sb, Mail.Attachment att) {
        if (att.data == null || att.data.get_size () == 0)
            return;
        unowned uint8[] raw = att.data.get_data ();
        var b64 = Base64.encode (raw);
        for (int i = 0; i < b64.length; i += 76) {
            var len = int.min (76, b64.length - i);
            sb.append (b64.substring (i, len));
            sb.append ("\r\n");
        }
    }

    /* RFC 5322 address list. A comma or semicolon separates mailboxes only
     * outside a quoted display name ("CALVO, Silvia"), a <…> address and a
     * (comment); a backslash escapes the next character inside quotes. */
    public static GenericArray<string> parse_address_list (string? raw) {
        var list = new GenericArray<string> ();
        if (raw == null || raw.strip ().length == 0)
            return list;
        var current = new StringBuilder ();
        var in_quotes = false;
        var in_angle = false;
        var comment_depth = 0;
        var escaped = false;
        for (int i = 0; i < raw.length; i++) {
            var c = raw[i];
            if (escaped) {
                escaped = false;
            } else if (c == '\\' && (in_quotes || comment_depth > 0)) {
                escaped = true;
            } else if (c == '"' && comment_depth == 0 && !in_angle) {
                in_quotes = !in_quotes;
            } else if (!in_quotes) {
                if (c == '(' && !in_angle)
                    comment_depth++;
                else if (c == ')' && comment_depth > 0)
                    comment_depth--;
                else if (c == '<' && comment_depth == 0)
                    in_angle = true;
                else if (c == '>' && in_angle)
                    in_angle = false;
                else if ((c == ',' || c == ';') && !in_angle && comment_depth == 0) {
                    add_mailbox (list, current.str);
                    current.truncate (0);
                    continue;
                }
            }
            current.append_c (c);
        }
        add_mailbox (list, current.str);
        return list;
    }

    private static void add_mailbox (GenericArray<string> list, string part) {
        var p = part.strip ();
        if (p.length > 0)
            list.add (p);
    }

    /* Index of the '<' that opens the address, skipping any inside quotes. */
    private static int address_open (string s) {
        var in_quotes = false;
        var escaped = false;
        var open = -1;
        for (int i = 0; i < s.length; i++) {
            var c = s[i];
            if (escaped) {
                escaped = false;
            } else if (c == '\\' && in_quotes) {
                escaped = true;
            } else if (c == '"') {
                in_quotes = !in_quotes;
            } else if (c == '<' && !in_quotes) {
                open = i;
            }
        }
        return open;
    }

    public static string extract_email (string mailbox) {
        var s = mailbox.strip ();
        var lt = address_open (s);
        var gt = lt >= 0 ? s.index_of_char ('>', lt) : -1;
        if (lt >= 0 && gt > lt)
            return s.substring (lt + 1, gt - lt - 1).strip ();
        return s;
    }

    /* Human display name of one mailbox: quotes removed, \" and \\ unescaped,
     * RFC 2047 words decoded. Empty when the mailbox is a bare address. */
    public static string extract_display_name (string mailbox) {
        var s = mailbox.strip ();
        var lt = address_open (s);
        if (lt <= 0)
            return "";
        var phrase = s.substring (0, lt).strip ();
        var sb = new StringBuilder ();
        var escaped = false;
        for (int i = 0; i < phrase.length; i++) {
            var c = phrase[i];
            if (escaped) {
                sb.append_c (c);
                escaped = false;
            } else if (c == '\\') {
                escaped = true;
            } else if (c != '"') {
                sb.append_c (c);
            }
        }
        var name = sb.str.strip ();
        if (name.contains ("=?"))
            name = (Mail.ImapMailBackend.decode_rfc2047 (name) ?? name).strip ();
        return name;
    }

    private static string join_addrs (GenericArray<string> addrs) {
        var sb = new StringBuilder ();
        for (uint i = 0; i < addrs.length; i++) {
            if (i > 0)
                sb.append (", ");
            sb.append (addrs[i]);
        }
        return sb.str;
    }

    private static string format_mailbox (string name, string addr) {
        if (name == null || name.strip ().length == 0 || name == addr)
            return addr;
        return "%s <%s>".printf (encode_header (name), addr);
    }

    private static string? domain_of (string addr) {
        var at = addr.last_index_of_char ('@');
        if (at < 0 || at + 1 >= addr.length)
            return null;
        return addr.substring (at + 1);
    }

    private static string escape_quote (string s) {
        return s.replace ("\\", "\\\\").replace ("\"", "\\\"");
    }

    private static string encode_header (string raw) {
        bool non_ascii = false;
        for (int i = 0; i < raw.length; i++) {
            if ((uint8) raw[i] >= 0x80) {
                non_ascii = true;
                break;
            }
        }
        if (!non_ascii)
            return raw;
        return "=?UTF-8?B?%s?=".printf (Base64.encode (raw.data));
    }
}
