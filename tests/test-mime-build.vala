/* Outgoing RFC 822 from LetterSmtp.MimeBuilder: wire rules (RFC 5322 line
 * limits, ASCII headers) and a round trip through the engine's own parser. */

using Mail;

GenericArray<string> one (string s) {
    var list = new GenericArray<string> ();
    list.add (s);
    return list;
}

string build_sample (string html) {
    var files = new GenericArray<Attachment> ();
    files.add (new Attachment () {
        filename = "relazione.pdf",
        mime_type = "application/pdf",
        data = new Bytes ("%PDF-1.4\n".data),
    });
    return LetterSmtp.MimeBuilder.build (
        "Niccolò Bianchi", "niccolo@example.com",
        one ("Anna <anna@example.com>"), new GenericArray<string> (), new GenericArray<string> (),
        "Perché è urgente", "Testo semplice", html,
        files, null, null, false
    );
}

void test_roundtrip () {
    var raw = build_sample ("<p>Ciao <b>Anna</b>, è pronto.</p>");
    var c = ImapMailBackend.content_from_rfc822 ("x", raw);
    assert (c.subject == "Perché è urgente");
    assert (c.from == "Niccolò Bianchi");
    assert (c.from_email == "niccolo@example.com");
    assert (c.rich_html);
    assert (c.html.contains ("è pronto"));
    assert (c.plain_text == "Testo semplice");
    assert (c.attachments.length == 1);
    assert (c.attachments[0].filename == "relazione.pdf");
    assert (c.attachments[0].data.get_size () == 9);
}

void test_headers_are_ascii () {
    var raw = build_sample ("<p>x</p>");
    var head = raw.substring (0, raw.index_of ("\r\n\r\n"));
    for (int i = 0; i < head.length; i++)
        assert ((uint8) head[i] < 0x80);
}

/* RFC 5322 §2.1.1: a line is at most 998 octets plus CRLF. WebKit compose
 * HTML is often one long line, so the body encoding must wrap it. */
void test_line_length_limit () {
    var sb = new StringBuilder ("<div>");
    for (int i = 0; i < 400; i++)
        sb.append ("<span>parola</span> ");
    sb.append ("</div>");
    var raw = build_sample (sb.str);
    foreach (var line in raw.split ("\r\n"))
        assert (line.length <= 998);
}

void test_long_html_roundtrip () {
    var sb = new StringBuilder ("<div>");
    for (int i = 0; i < 300; i++)
        sb.append ("<span>perché = sì</span>\t ");
    sb.append ("</div>");
    var html = sb.str;
    var raw = build_sample (html);
    assert (raw.contains ("Content-Transfer-Encoding: quoted-printable"));
    var c = ImapMailBackend.content_from_rfc822 ("y", raw);
    assert (c.html == html);
    /* Short parts keep 8bit, exactly as before. */
    var short_raw = build_sample ("<p>breve</p>");
    assert (!short_raw.contains ("quoted-printable"));
}

void test_quoted_printable_encoder () {
    /* Trailing whitespace before a break and '=' are always encoded. */
    var qp = LetterSmtp.MimeBuilder.encode_quoted_printable ("a = b \nfine\t");
    assert (qp == "a =3D b=20\r\nfine=09");
    assert (ImapMailBackend.decode_quoted_printable (qp) == "a = b \r\nfine\t");
    var long_text = string.nfill (2000, 'x');
    foreach (var line in LetterSmtp.MimeBuilder.encode_quoted_printable (long_text).split ("\r\n"))
        assert (line.length <= 76);
    assert (LetterSmtp.MimeBuilder.has_long_line (long_text));
    assert (!LetterSmtp.MimeBuilder.has_long_line ("breve\naltra riga"));
}

/* Compose hands the engines a Camel-encoded list: display names with a
 * comma are quoted, non-ASCII names are RFC 2047 words. */
string compose_list (string name_a, string email_a, string name_b, string email_b) {
    var list = new GenericArray<Recipient> ();
    list.add (new Recipient () { name = name_a, email = email_a });
    list.add (new Recipient () { name = name_b, email = email_b });
    return Utils.format_recipient_list (list);
}

void test_address_list_quoted_comma () {
    var raw = compose_list ("CALVO, Silvia", "s.calvo@example.com", "CASANI, Anna", "a.casani@example.com");
    var list = LetterSmtp.MimeBuilder.parse_address_list (raw);
    assert (list.length == 2);
    assert (LetterSmtp.MimeBuilder.extract_email (list[0]) == "s.calvo@example.com");
    assert (LetterSmtp.MimeBuilder.extract_email (list[1]) == "a.casani@example.com");
}

void test_address_list_edge_cases () {
    var list = LetterSmtp.MimeBuilder.parse_address_list (
        "\"Rossi, \\\"Mario\\\"\" <m.rossi@example.com>, plain@example.com,, (Ufficio, Roma) <u@example.com>"
    );
    assert (list.length == 3);
    assert (LetterSmtp.MimeBuilder.extract_email (list[0]) == "m.rossi@example.com");
    assert (list[1] == "plain@example.com");
    assert (LetterSmtp.MimeBuilder.extract_email (list[2]) == "u@example.com");
    /* An angle bracket inside the quoted name is not the address. */
    assert (LetterSmtp.MimeBuilder.extract_email ("\"A <b>\" <real@example.com>") == "real@example.com");
}

void test_graph_recipient_names () {
    var raw = compose_list ("CALVO, Silvia", "s.calvo@example.com", "Nicolò Città", "n@example.com");
    var json = GraphMailBackend.recipients_json (raw);
    assert ("\"name\":\"CALVO, Silvia\"" in json);
    assert ("\"address\":\"s.calvo@example.com\"" in json);
    assert ("\"name\":\"Nicolò Città\"" in json);
    assert (!("=?" in json));
}

int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/mime-build/roundtrip", test_roundtrip);
    Test.add_func ("/mime-build/headers-ascii", test_headers_are_ascii);
    Test.add_func ("/mime-build/line-length", test_line_length_limit);
    Test.add_func ("/mime-build/long-html-roundtrip", test_long_html_roundtrip);
    Test.add_func ("/mime-build/qp-encoder", test_quoted_printable_encoder);
    Test.add_func ("/mime-build/address-list-quoted-comma", test_address_list_quoted_comma);
    Test.add_func ("/mime-build/address-list-edge-cases", test_address_list_edge_cases);
    Test.add_func ("/mime-build/graph-recipient-names", test_graph_recipient_names);
    return Test.run ();
}
