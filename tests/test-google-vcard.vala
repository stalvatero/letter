/* Google CardDAV: multistatus XML and vCards → LetterGraph.BookContact.
 * Fixtures copy the shapes Google sends, with example.com people. */

const string MULTISTATUS = """<?xml version="1.0" encoding="UTF-8"?>
<d:multistatus xmlns:card="urn:ietf:params:xml:ns:carddav" xmlns:d="DAV:">
 <d:response>
  <d:href>/carddav/v1/principals/someone@example.com/lists/default/</d:href>
  <d:propstat>
   <d:status>HTTP/1.1 200 OK</d:status>
   <d:prop>
    <d:resourcetype><d:collection/><card:addressbook/></d:resourcetype>
    <d:displayname>My Contacts</d:displayname>
   </d:prop>
  </d:propstat>
 </d:response>
 <d:response>
  <d:href>/carddav/v1/principals/someone@example.com/lists/default/a852e88a7c3a5</d:href>
  <d:propstat>
   <d:status>HTTP/1.1 200 OK</d:status>
   <d:prop>
    <d:getetag>"1234"</d:getetag>
    <card:address-data>BEGIN:VCARD&#13;
VERSION:3.0&#13;
N:Rossi;Maria;;;&#13;
FN:Maria Rossi&#13;
EMAIL;TYPE=WORK:maria@work.example.com&#13;
EMAIL;TYPE=HOME,PREF:maria@example.com&#13;
TEL;TYPE=CELL,PREF:+39 333 000 0000&#13;
item1.TEL;TYPE=HOME:+39 06 000 0000&#13;
ORG:Esempio S.r.l.;Vendite&#13;
TITLE:Responsabile&#13;
ADR;TYPE=HOME,PREF:;;Via Roma 1;Roma;RM;00100;Italia&#13;
NOTE:Prima riga\nSeconda\, con virgola&#13;
BDAY;VALUE=date:1980-04-21&#13;
CATEGORIES:Lavoro,Amici&#13;
PHOTO;ENCODING=B:iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9Q&#13;
 DwADhgGAWjR9awAAAABJRU5ErkJggg==&#13;
UID:a852e88a7c3a5&#13;
END:VCARD&#13;
</card:address-data>
   </d:prop>
  </d:propstat>
 </d:response>
</d:multistatus>
""";

bool has_detail (LetterGraph.BookContact p, string label, string value) {
    for (uint i = 0; i < p.details.length; i++) {
        if (p.details[i].label == label && p.details[i].value == value)
            return true;
    }
    return false;
}

void test_multistatus () {
    LetterGoogle.Contacts.Answer[] got = {};
    try {
        var answers = LetterGoogle.Contacts.parse_multistatus (MULTISTATUS);
        for (uint i = 0; i < answers.length; i++)
            got += answers[i];
    } catch (Error e) {
        error ("parse: %s", e.message);
    }
    assert (got.length == 2);
    assert (got[0].addressbook);
    assert (got[0].displayname == "My Contacts");
    assert (got[0].href.has_suffix ("/lists/default/"));
    assert (!got[1].addressbook);
    assert (got[1].etag == "\"1234\"");
    assert (got[1].address_data.has_prefix ("BEGIN:VCARD"));
    assert (LetterGoogle.Contacts.resource_name (got[1].href) == "a852e88a7c3a5");
}

void test_full_card () {
    try {
        var answers = LetterGoogle.Contacts.parse_multistatus (MULTISTATUS);
        Bytes? photo;
        var p = LetterGoogle.Contacts.contact_from_vcard (answers[1].address_data, out photo);
        assert (p != null);
        assert (p.name == "Maria Rossi");
        assert (p.given_name == "Maria");
        assert (p.surname == "Rossi");
        /* The preferred address leads, the other becomes a detail. */
        assert (p.email == "maria@example.com");
        assert (has_detail (p, "email", "maria@work.example.com"));
        assert (p.phone == "+39 333 000 0000");
        assert (has_detail (p, "phone", "+39 06 000 0000"));
        assert (p.details.length == 3);
        assert (p.company == "Esempio S.r.l.");
        assert (p.department == "Vendite");
        assert (p.job_title == "Responsabile");
        assert (p.address == "Via Roma 1, Roma, RM, 00100, Italia");
        assert (p.notes == "Prima riga\nSeconda, con virgola");
        assert (p.categories.length == 2 && p.categories[1] == "Amici");
        assert (photo != null && photo.get_size () > 8);
        assert (photo.get_data ()[1] == 'P');
    } catch (Error e) {
        error ("parse: %s", e.message);
    }
}

void test_phone_only () {
    Bytes? photo;
    var p = LetterGoogle.Contacts.contact_from_vcard (
        "BEGIN:VCARD\r\nVERSION:3.0\r\nN:;;;;\r\nFN:\r\nTEL:+39 02 000 0000\r\nEND:VCARD\r\n", out photo);
    assert (p != null);
    assert (p.name == "+39 02 000 0000");
    assert (photo == null);
    assert (LetterGoogle.Contacts.contact_from_vcard ("BEGIN:VCARD\r\nVERSION:3.0\r\nN:;;;;\r\nEND:VCARD\r\n", out photo) == null);
}

const string SERVER_CARD = "BEGIN:VCARD\r\nVERSION:3.0\r\nN:Rossi;Maria;Anna;Dott.;\r\nFN:Maria Rossi\r\n"
    + "item1.EMAIL;TYPE=INTERNET:old@example.com\r\nitem1.X-ABLabel:Club\r\n"
    + "EMAIL;TYPE=HOME,PREF:maria@example.com\r\nTEL;TYPE=WORK:+39 06 111\r\n"
    + "ADR;TYPE=HOME,PREF:;;Via Roma 1;Roma;RM;00100;Italia\r\nADR;TYPE=WORK:;;Via Po 2;Torino;;;\r\n"
    + "BDAY:1980-04-21\r\nPHOTO;ENCODING=B:iVBORw0KGgo=\r\nX-CUSTOM:tenuto\r\nUID:abc\r\nREV:2026-01-01T00:00:00Z\r\nEND:VCARD\r\n";

void test_write_merge () {
    Bytes? photo;
    var p = LetterGoogle.Contacts.contact_from_vcard (SERVER_CARD, out photo);
    /* Edited in Letter: phone changed, the club address dropped, note added. */
    p.phone = "+39 333 222";
    p.notes = "Riga uno\nRiga, due";
    p.details = new GenericArray<LetterGraph.ContactDetail> ();
    var card = LetterGoogle.Contacts.vcard_for (p, SERVER_CARD, "abc");
    assert (card.has_prefix ("BEGIN:VCARD\r\nVERSION:3.0\r\n"));
    assert (card.has_suffix ("END:VCARD\r\n"));
    assert (card.contains ("\r\nEMAIL;TYPE=HOME,PREF:maria@example.com\r\n"));
    assert (!card.contains ("old@example.com"));
    assert (!card.contains ("X-ABLabel"));
    assert (card.contains ("TEL;TYPE=CELL,PREF:+39 333 222\r\n"));
    assert (!card.contains ("+39 06 111"));
    assert (card.contains ("N:Rossi;Maria;Anna;Dott.;\r\n"));
    assert (card.contains ("ADR;TYPE=HOME,PREF:;;Via Roma 1;Roma;RM;00100;Italia\r\n"));
    assert (card.contains ("ADR;TYPE=WORK:;;Via Po 2;Torino;;;\r\n"));
    assert (card.contains ("NOTE:Riga uno\\nRiga\\, due\r\n"));
    assert (card.contains ("BDAY:1980-04-21\r\n") && card.contains ("PHOTO;ENCODING=B:") && card.contains ("X-CUSTOM:tenuto"));
    assert (card.contains ("UID:abc\r\n") && !card.contains ("REV:"));

    /* Read back: what Letter wrote is what it shows. */
    var back = LetterGoogle.Contacts.contact_from_vcard (card, out photo);
    assert (back.phone == "+39 333 222" && back.email == "maria@example.com");
    assert (back.notes == "Riga uno\nRiga, due");
    assert (back.address == p.address);

    /* A new picture replaces the server's one. */
    var jpeg = new Bytes ({ 0xff, 0xd8, 0xff, 0xe0, 1, 2, 3 });
    card = LetterGoogle.Contacts.vcard_for (p, SERVER_CARD, "abc", jpeg);
    assert (!card.contains ("iVBORw0KGgo="));
    assert (card.contains ("PHOTO;ENCODING=b;TYPE=JPEG:" + Base64.encode (jpeg.get_data ())));
    var shown = LetterGoogle.Contacts.contact_from_vcard (card, out photo);
    assert (shown != null && photo != null && photo.compare (jpeg) == 0);

    /* A new address replaces the shown one only. */
    p.address = "Piazza Duomo 3, Milano";
    card = LetterGoogle.Contacts.vcard_for (p, SERVER_CARD, "abc");
    assert (card.contains ("ADR;TYPE=HOME:;;Piazza Duomo 3\\, Milano;;;;\r\n"));
    assert (!card.contains ("Via Roma 1") && card.contains ("Via Po 2"));
}

void test_write_new () {
    var p = new LetterGraph.BookContact () {
        name = "Luca Bianchi", given_name = "Luca", surname = "Bianchi",
        email = "luca@example.com", company = "Esempio; S.p.A.",
        notes = "%s".printf (string.nfill (120, 'x')),
    };
    p.add_detail ("phone", "+39 02 000");
    var card = LetterGoogle.Contacts.vcard_for (p, null, "new-1");
    assert (card.contains ("UID:new-1\r\n"));
    assert (card.contains ("FN:Luca Bianchi\r\nN:Bianchi;Luca;;;\r\n"));
    assert (card.contains ("EMAIL;TYPE=INTERNET,PREF:luca@example.com\r\n"));
    assert (card.contains ("TEL;TYPE=CELL,PREF:+39 02 000\r\n"));
    assert (card.contains ("ORG:Esempio\\; S.p.A.;\r\n"));
    foreach (var line in card.split ("\r\n"))
        assert (line.length <= 75);
    Bytes? photo;
    var back = LetterGoogle.Contacts.contact_from_vcard (card, out photo);
    assert (back.notes.length == 120 && back.company == "Esempio; S.p.A.");
}

int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/google-vcard/multistatus", test_multistatus);
    Test.add_func ("/google-vcard/full-card", test_full_card);
    Test.add_func ("/google-vcard/phone-only", test_phone_only);
    Test.add_func ("/google-vcard/write-merge", test_write_merge);
    Test.add_func ("/google-vcard/write-new", test_write_new);
    return Test.run ();
}
