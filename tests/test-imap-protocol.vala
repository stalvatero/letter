/* IMAP wire parsing in LetterImap.Client (no network). Lines are real
 * server shapes: Gmail, Dovecot, Exchange Online. */

using LetterImap;

void test_mailbox_name_modified_utf7 () {
    assert (Client.decode_mailbox_name ("INBOX") == "INBOX");
    assert (Client.decode_mailbox_name ("Citt&AOA-") == "Città");
    /* RFC 3501 example: 台北 */
    assert (Client.decode_mailbox_name ("&U,BTFw-") == "台北");
    /* "&-" is a literal ampersand. */
    assert (Client.decode_mailbox_name ("Q&-A") == "Q&A");
    assert (Client.decode_mailbox_name ("[Gmail]/Posta inviata") == "[Gmail]/Posta inviata");
    assert (Client.decode_mailbox_name ("Cose &AOA- fare/Bozze") == "Cose à fare/Bozze");
}

void test_mailbox_name_emoji_surrogates () {
    /* 📁 Lavoro — U+1F4C1 travels as the UTF-16 surrogate pair D83D DCC1. */
    var decoded = Client.decode_mailbox_name ("&2D3cwQ- Lavoro");
    assert (decoded.validate ());
    assert (decoded == "📁 Lavoro");
}

void test_list_mailbox () {
    assert (Client.extract_list_mailbox ("* LIST (\\HasNoChildren) \"/\" \"INBOX\"") == "INBOX");
    assert (Client.extract_list_mailbox ("* LIST () NIL INBOX") == "INBOX");
    assert (Client.extract_list_mailbox (
        "* LIST (\\Noselect \\HasChildren) \"/\" \"[Gmail]\"") == "[Gmail]");
    assert (Client.extract_list_mailbox (
        "* LIST (\\HasNoChildren \\Sent) \"/\" \"[Gmail]/Posta inviata\"") == "[Gmail]/Posta inviata");
    /* Quoted delimiter and escaped quote inside the name. */
    assert (Client.extract_list_mailbox (
        "* LIST (\\HasNoChildren) \".\" \"Say \\\"hi\\\"\"") == "Say \"hi\"");
    assert (Client.extract_list_mailbox ("* LIST (\\HasNoChildren) \"/\" Archive") == "Archive");
    assert (Client.extract_list_mailbox ("* STATUS \"INBOX\" (MESSAGES 1)") == null);
}

void test_status_line () {
    var st = new Client.MailboxStatus ();
    Client.parse_status_line ("* STATUS \"INBOX\" (MESSAGES 31 UNSEEN 12)", st);
    assert (st.messages == 31);
    assert (st.unseen == 12);

    var reversed = new Client.MailboxStatus ();
    Client.parse_status_line ("* STATUS Archive (UNSEEN 0 MESSAGES 9120)", reversed);
    assert (reversed.messages == 9120);
    assert (reversed.unseen == 0);

    /* A mailbox name with parentheses must not confuse the counter list. */
    var tricky = new Client.MailboxStatus ();
    Client.parse_status_line ("* STATUS \"Clienti (2026)\" (MESSAGES 5 UNSEEN 2)", tricky);
    assert (tricky.messages == 5);
    assert (tricky.unseen == 2);
}

void test_flags () {
    var h = new Client.Header ();
    Client.apply_flags (h, "* 4 FETCH (UID 120 FLAGS (\\Seen \\Flagged) INTERNALDATE \"08-Sep-2016 08:27:44 +0000\")");
    assert (h.seen);
    assert (h.flagged);

    var none = new Client.Header ();
    none.seen = true;
    Client.apply_flags (none, "* 5 FETCH (UID 121 FLAGS ())");
    assert (!none.seen);
    assert (!none.flagged);

    /* Keywords that merely contain the word are not \Seen. */
    var kw = new Client.Header ();
    Client.apply_flags (kw, "* 6 FETCH (UID 122 FLAGS ($NotJunk NonJunk))");
    assert (!kw.seen);
}

void test_atoms_and_quoted () {
    var line = "* 4 FETCH (UID 120 INTERNALDATE \"08-Sep-2016 08:27:44 +0000\" FLAGS (\\Seen))";
    assert (Client.extract_atom_after (line, "UID ") == "120");
    assert (Client.extract_quoted_after (line, "INTERNALDATE ") == "08-Sep-2016 08:27:44 +0000");
    assert (Client.extract_atom_after ("* 4 FETCH (UID 99)", "UID ") == "99");
    assert (Client.extract_atom_after ("* 4 FETCH (FLAGS ())", "UID ") == null);
}

void test_appenduid () {
    assert (Client.parse_appenduid ("A12 OK [APPENDUID 1630000000 4242] APPEND completed") == "4242");
    assert (Client.parse_appenduid ("A12 OK APPEND completed") == null);
}

void test_literal_size () {
    size_t n;
    assert (Client.try_literal_size ("* 4 FETCH (UID 1 BODY[HEADER.FIELDS (FROM)] {342}", out n));
    assert (n == 342);
    /* {0} is an empty literal that still has to be consumed. */
    assert (Client.try_literal_size ("* 4 FETCH (BODY[1]<0> {0}", out n));
    assert (n == 0);
    assert (!Client.try_literal_size ("* 4 FETCH (UID 1)", out n));
    assert (!Client.try_literal_size ("weird {abc}", out n));
}

void test_quote () {
    assert (Client.quote ("plain") == "\"plain\"");
    assert (Client.quote ("pa\"ss\\word") == "\"pa\\\"ss\\\\word\"");
}

void test_header_fields () {
    var h = new Client.Header ();
    Client.apply_header_fields (h,
        "From: \"Mario Rossi\" <mario@example.com>\r\n"
        + "Subject: =?UTF-8?Q?Riunione_di_luned=C3=AC?=\r\n"
        + " seconda riga\r\n"
        + "Message-ID: <abc@example.com>\r\n"
        + "Content-Type: multipart/mixed;\r\n"
        + "\tboundary=\"b1\"\r\n");
    assert (h.from == "\"Mario Rossi\" <mario@example.com>");
    assert (h.subject == "=?UTF-8?Q?Riunione_di_luned=C3=AC?= seconda riga");
    assert (h.message_id == "<abc@example.com>");
    assert (h.has_attachment);

    var related = new Client.Header ();
    Client.apply_header_fields (related,
        "Content-Type: multipart/related; boundary=\"x\"\r\n");
    assert (!related.has_attachment);
}

void test_idle_untagged () {
    var batch = new Client.IdleBatch ();
    assert (Client.absorb_idle_untagged ("* 23 EXISTS", batch));
    assert (Client.absorb_idle_untagged ("* 7 EXPUNGE", batch));
    assert (Client.absorb_idle_untagged ("* 3 FETCH (FLAGS (\\Seen) UID 88)", batch));
    assert (!Client.absorb_idle_untagged ("* OK Still here", batch));
    assert (!Client.absorb_idle_untagged ("+ idling", batch));

    assert (batch.has_exists);
    assert (batch.exists_hint == 23);
    assert (batch.events.length == 3);
    assert (batch.events[1].wake == Client.IdleWake.EXPUNGE);
    assert (batch.events[1].expunge_seq == 7);
    var fetch = batch.events[2];
    assert (fetch.wake == Client.IdleWake.FLAGS);
    assert (fetch.fetch_seq == 3);
    assert (fetch.fetch_uid == "88");
    assert (fetch.flags_present);
    assert (fetch.seen);
    assert (!fetch.flagged);
}

int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/imap/mailbox-name/modified-utf7", test_mailbox_name_modified_utf7);
    Test.add_func ("/imap/mailbox-name/emoji-surrogates", test_mailbox_name_emoji_surrogates);
    Test.add_func ("/imap/list", test_list_mailbox);
    Test.add_func ("/imap/status", test_status_line);
    Test.add_func ("/imap/flags", test_flags);
    Test.add_func ("/imap/atoms-and-quoted", test_atoms_and_quoted);
    Test.add_func ("/imap/appenduid", test_appenduid);
    Test.add_func ("/imap/literal-size", test_literal_size);
    Test.add_func ("/imap/quote", test_quote);
    Test.add_func ("/imap/header-fields", test_header_fields);
    Test.add_func ("/imap/idle-untagged", test_idle_untagged);
    return Test.run ();
}
