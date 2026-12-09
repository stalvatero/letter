/* Letter IMAP engine: RFC 2047 / 2822 headers and the RFC 822 → MessageContent
 * walk (no network, no Camel). Messages are shaped like real Thunderbird,
 * Outlook and Gmail output. */

using Mail;

int64 utc (int y, int mo, int d, int h, int mi, int s) {
    return new DateTime.utc (y, mo, d, h, mi, (double) s).to_unix ();
}

void test_rfc2047 () {
    assert (ImapMailBackend.decode_rfc2047 (null) == null);
    assert (ImapMailBackend.decode_rfc2047 ("Plain subject") == "Plain subject");
    assert (ImapMailBackend.decode_rfc2047 ("=?UTF-8?Q?Riunione_di_luned=C3=AC?=") == "Riunione di lunedì");
    assert (ImapMailBackend.decode_rfc2047 ("=?utf-8?B?Q2l0dMOg?=") == "Città");
    assert (ImapMailBackend.decode_rfc2047 ("=?iso-8859-1?Q?Caf=E9?=") == "Café");
    assert (ImapMailBackend.decode_rfc2047 ("=?windows-1252?Q?=80_100?=") == "€ 100");
    /* Whitespace between adjacent encoded-words is dropped (RFC 2047 §6.2)… */
    assert (ImapMailBackend.decode_rfc2047 ("=?UTF-8?Q?Buon?= =?UTF-8?Q?giorno?=") == "Buongiorno");
    /* …but kept between an encoded-word and plain text. */
    assert (ImapMailBackend.decode_rfc2047 ("Re: =?UTF-8?Q?caff=C3=A8?= domani") == "Re: caffè domani");
    /* A broken word is left as it was, never dropped. */
    assert (ImapMailBackend.decode_rfc2047 ("=?UTF-8?X?abc?=") == "=?UTF-8?X?abc?=");
}

void test_mail_date () {
    var expected = utc (2026, 12, 9, 9, 10, 37);
    assert (ImapMailBackend.parse_mail_date ("Wed, 09 Dec 2026 10:10:37 +0100") == expected);
    assert (ImapMailBackend.parse_mail_date ("9 Dec 2026 03:10:37 -0600") == expected);
    assert (ImapMailBackend.parse_mail_date ("Wed, 9 Dec 2026 10:10:37 +0100 (CET)") == expected);
    assert (ImapMailBackend.parse_mail_date ("Wed, 09 Dec 2026 09:10:37 GMT") == expected);
    /* asctime from old servlet mailers. */
    assert (ImapMailBackend.parse_mail_date ("Thu Sep 08 10:27:43 CEST 2016") == utc (2016, 9, 8, 8, 27, 43));
    /* Two-digit year (RFC 822 obsolete form). */
    assert (ImapMailBackend.parse_mail_date ("Mon, 3 Mar 97 12:00:00 +0000") == utc (1997, 3, 3, 12, 0, 0));
    assert (ImapMailBackend.parse_mail_date ("") == 0);
    assert (ImapMailBackend.parse_mail_date ("not a date") == 0);
}

void test_internaldate () {
    assert (ImapMailBackend.parse_imap_internaldate ("08-Sep-2016 08:27:44 +0000") == utc (2016, 9, 8, 8, 27, 44));
    assert (ImapMailBackend.parse_imap_internaldate (" 8-Sep-2016 10:27:44 +0200") == utc (2016, 9, 8, 8, 27, 44));
    assert (ImapMailBackend.mail_tz_offset_minutes ("+0530") == 330);
    assert (ImapMailBackend.mail_tz_offset_minutes ("-0800") == -480);
    assert (ImapMailBackend.mail_tz_offset_minutes ("CEST") == 120);
}

void test_from_display () {
    assert (ImapMailBackend.format_from_display ("\"Mario Rossi\" <mario@example.com>") == "Mario Rossi");
    assert (ImapMailBackend.format_from_display ("Mario Rossi <mario@example.com>") == "Mario Rossi");
    assert (ImapMailBackend.format_from_display ("<mario@example.com>") == "mario@example.com");
    assert (ImapMailBackend.format_from_display ("mario@example.com") == "mario@example.com");
}

void test_quoted_printable () {
    assert (ImapMailBackend.decode_quoted_printable ("caff=C3=A8") == "caffè");
    assert (ImapMailBackend.decode_quoted_printable ("lunga=\r\nriga") == "lungariga");
    assert (ImapMailBackend.decode_quoted_printable ("lunga=\nriga") == "lungariga");
    /* A soft break at the very end of the part is still a soft break. */
    assert (ImapMailBackend.decode_quoted_printable ("fine=\r\n") == "fine");
    assert (ImapMailBackend.decode_quoted_printable ("3 = 3") == "3 = 3");
}

void test_mime_param () {
    var ct = "multipart/mixed; boundary=\"----=_Part_1\"; charset=utf-8";
    assert (ImapMailBackend.mime_param (ct, "boundary") == "----=_Part_1");
    assert (ImapMailBackend.mime_param (ct, "charset") == "utf-8");
    /* "name=" must not be found inside "filename=". */
    var disp = "attachment; filename=\"report.pdf\"";
    assert (ImapMailBackend.mime_param (disp, "name") == null);
}

void test_preamble_not_a_part () {
    var body = "This is a multi-part message in MIME format.\r\n"
        + "--b1\r\n"
        + "Content-Type: text/plain; charset=UTF-8\r\n\r\n"
        + "Ciao\r\n"
        + "--b1--\r\n";
    var parts = ImapMailBackend.split_mime_parts (body, "b1");
    assert (parts.length == 1);
    assert (parts[0].has_prefix ("Content-Type: text/plain"));
}

/* Thunderbird: plain text + a PDF, with the usual MIME preamble. */
void test_plain_with_attachment () {
    var raw = "From: \"Mario Rossi\" <mario@example.com>\r\n"
        + "To: Anna <anna@example.com>\r\n"
        + "Subject: =?UTF-8?Q?Preventivo_luned=C3=AC?=\r\n"
        + "Date: Wed, 09 Dec 2026 10:10:37 +0100\r\n"
        + "Message-ID: <tb-1@example.com>\r\n"
        + "MIME-Version: 1.0\r\n"
        + "Content-Type: multipart/mixed; boundary=\"------------b1\"\r\n"
        + "\r\n"
        + "This is a multi-part message in MIME format.\r\n"
        + "--------------b1\r\n"
        + "Content-Type: text/plain; charset=UTF-8; format=flowed\r\n"
        + "Content-Transfer-Encoding: 8bit\r\n"
        + "\r\n"
        + "Ecco il preventivo, è allegato.\r\n"
        + "\r\n"
        + "--------------b1\r\n"
        + "Content-Type: application/pdf; name=\"preventivo.pdf\"\r\n"
        + "Content-Disposition: attachment; filename=\"preventivo.pdf\"\r\n"
        + "Content-Transfer-Encoding: base64\r\n"
        + "\r\n"
        + "JVBERi0xLjQK\r\n"
        + "\r\n"
        + "--------------b1--\r\n";
    var c = ImapMailBackend.content_from_rfc822 ("1", raw);
    assert (c.subject == "Preventivo lunedì");
    assert (c.from == "Mario Rossi");
    assert (c.from_email == "mario@example.com");
    assert (c.message_id == "<tb-1@example.com>");
    assert (c.date == utc (2026, 12, 9, 9, 10, 37));
    assert (c.plain_text != null);
    assert (c.plain_text.contains ("Ecco il preventivo, è allegato."));
    assert (c.attachments.length == 1);
    assert (c.attachments[0].filename == "preventivo.pdf");
    assert (c.attachments[0].mime_type == "application/pdf");
    assert (c.attachments[0].data.get_size () == 9); /* "%PDF-1.4\n" */
}

/* Outlook: alternative (QP text + QP html) inside related with a cid: image. */
void test_html_with_inline_image () {
    var raw = "From: Ufficio <ufficio@example.com>\r\n"
        + "Subject: Newsletter\r\n"
        + "Content-Type: multipart/related; boundary=\"rel\"; type=\"multipart/alternative\"\r\n"
        + "\r\n"
        + "--rel\r\n"
        + "Content-Type: multipart/alternative; boundary=\"alt\"\r\n"
        + "\r\n"
        + "--alt\r\n"
        + "Content-Type: text/plain; charset=\"iso-8859-1\"\r\n"
        + "Content-Transfer-Encoding: quoted-printable\r\n"
        + "\r\n"
        + "Perch=E9 no?\r\n"
        + "--alt\r\n"
        + "Content-Type: text/html; charset=\"iso-8859-1\"\r\n"
        + "Content-Transfer-Encoding: quoted-printable\r\n"
        + "\r\n"
        + "<p>Perch=E9 no?</p><img src=3D\"cid:logo@01\">\r\n"
        + "--alt--\r\n"
        + "\r\n"
        + "--rel\r\n"
        + "Content-Type: image/png; name=\"logo.png\"\r\n"
        + "Content-ID: <logo@01>\r\n"
        + "Content-Disposition: inline; filename=\"logo.png\"\r\n"
        + "Content-Transfer-Encoding: base64\r\n"
        + "\r\n"
        + "iVBORw0KGgo=\r\n"
        + "--rel--\r\n";
    var c = ImapMailBackend.content_from_rfc822 ("2", raw);
    assert (c.rich_html);
    assert (c.plain_text == "Perché no?");
    assert (c.html.contains ("Perché no?"));
    assert (!c.html.contains ("cid:logo@01"));
    assert (c.inline_images != null && c.inline_images.length == 1);
    assert (c.inline_images[0].cid == "logo@01");
    /* A signature image is not a file attachment. */
    assert (c.attachments.length == 0);
}

void test_rfc2231_filename () {
    var raw = "Subject: x\r\n"
        + "Content-Type: multipart/mixed; boundary=\"b\"\r\n\r\n"
        + "--b\r\n"
        + "Content-Type: text/plain\r\n\r\nciao\r\n"
        + "--b\r\n"
        + "Content-Type: application/pdf\r\n"
        + "Content-Disposition: attachment; filename*=UTF-8''fattura%20n%C2%B01.pdf\r\n"
        + "Content-Transfer-Encoding: base64\r\n\r\n"
        + "JVBERi0xLjQK\r\n"
        + "--b--\r\n";
    var c = ImapMailBackend.content_from_rfc822 ("3", raw);
    assert (c.attachments.length == 1);
    assert (c.attachments[0].filename == "fattura n°1.pdf");
}

void test_rfc2231_continuation () {
    /* name*0*= carries the charset; name*1= is a plain segment. */
    var disp = "attachment; filename*0*=UTF-8''Relazione%20pi%C3%B9; filename*1=\"_lunga.pdf\"";
    assert (ImapMailBackend.mime_param_rfc2231 (disp, "filename") == "Relazione più_lunga.pdf");
    /* Latin-1 charset and an ordinary filename= next to it. */
    var latin = "attachment; filename*=iso-8859-1'it'caf%E9.txt; filename=\"cafe.txt\"";
    assert (ImapMailBackend.mime_param_rfc2231 (latin, "filename") == "café.txt");
    assert (ImapMailBackend.mime_param (latin, "filename") == "cafe.txt");
    assert (ImapMailBackend.mime_param_rfc2231 ("attachment; filename=\"a.pdf\"", "filename") == null);
}

int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/mime/rfc2047", test_rfc2047);
    Test.add_func ("/mime/date", test_mail_date);
    Test.add_func ("/mime/internaldate", test_internaldate);
    Test.add_func ("/mime/from-display", test_from_display);
    Test.add_func ("/mime/quoted-printable", test_quoted_printable);
    Test.add_func ("/mime/param", test_mime_param);
    Test.add_func ("/mime/preamble", test_preamble_not_a_part);
    Test.add_func ("/mime/plain-with-attachment", test_plain_with_attachment);
    Test.add_func ("/mime/html-with-inline-image", test_html_with_inline_image);
    Test.add_func ("/mime/rfc2231-filename", test_rfc2231_filename);
    Test.add_func ("/mime/rfc2231-continuation", test_rfc2231_continuation);
    return Test.run ();
}
