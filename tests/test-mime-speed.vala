/* Letter 1.x Microsoft 365 cache: big messages convert without parsing
 * their attachments (the engine fetches those on demand). */
int main (string[] args) {
    var b64 = new StringBuilder ();
    var line = string.nfill (76, 'A');
    for (int i = 0; i < 65000; i++) {
        b64.append (line);
        b64.append ("\r\n");
    }
    var raw = "From: a@example.com\r\nTo: b@example.com\r\nSubject: =?utf-8?q?Caff=C3=A8?=\r\nMIME-Version: 1.0\r\n"
        + "Content-Type: multipart/mixed; boundary=\"XX\"\r\n\r\n"
        + "--XX\r\nContent-Type: text/html; charset=utf-8\r\nContent-Transfer-Encoding: quoted-printable\r\n\r\n<p>caff=C3=A8</p>\r\n"
        + "--XX\r\nContent-Type: application/pdf; name=\"a.pdf\"\r\nContent-Disposition: attachment; filename=\"a.pdf\"\r\n"
        + "Content-Transfer-Encoding: base64\r\n\r\n" + b64.str + "--XX--\r\n";
    var t = get_monotonic_time ();
    string slim;
    try {
        slim = Mail.CamelMigration.slim_mime (raw.data);
    } catch (Error e) {
        error (e.message);
    }
    var content = Mail.ImapMailBackend.content_from_rfc822 ("1", slim);
    var ms = (get_monotonic_time () - t) / 1000;
    assert (slim.length < 4000);
    assert (content.subject == "Caffè");
    assert ((content.html ?? "").contains ("caffè"));
    assert (content.attachments != null && content.attachments.length == 1);
    assert (content.attachments[0].filename == "a.pdf");
    assert (ms < 3000);

    /* Letter's own parser on the full 5 MB message: linear, not seconds per MB. */
    t = get_monotonic_time ();
    var full = Mail.ImapMailBackend.content_from_rfc822 ("2", raw);
    ms = (get_monotonic_time () - t) / 1000;
    assert (full.attachments != null && full.attachments.length == 1);
    assert (full.attachments[0].data.get_size () == 65000 * 57);
    assert ((full.html ?? "").contains ("caffè"));
    assert (ms < 3000);
    return 0;
}
