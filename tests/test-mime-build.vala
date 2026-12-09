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

int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/mime-build/roundtrip", test_roundtrip);
    Test.add_func ("/mime-build/headers-ascii", test_headers_are_ascii);
    Test.add_func ("/mime-build/line-length", test_line_length_limit);
    Test.add_func ("/mime-build/long-html-roundtrip", test_long_html_roundtrip);
    Test.add_func ("/mime-build/qp-encoder", test_quoted_printable_encoder);
    return Test.run ();
}
