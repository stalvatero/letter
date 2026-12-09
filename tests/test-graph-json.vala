/* Microsoft Graph JSON → LetterGraph headers / folders. Objects are trimmed
 * copies of real /messages/delta and /mailFolders responses. */

using LetterGraph;

Json.Object parse (string json) {
    var parser = new Json.Parser ();
    try {
        parser.load_from_data (json);
    } catch (Error e) {
        error ("bad fixture: %s", e.message);
    }
    return parser.get_root ().get_object ();
}

void test_full_header () {
    var h = Client.header_from_object (parse ("""{
        "id": "AAMkAD1",
        "subject": "Fattura dicembre",
        "from": {"emailAddress": {"name": "Ufficio Acquisti", "address": "acquisti@example.com"}},
        "toRecipients": [
            {"emailAddress": {"name": "Anna", "address": "anna@example.com"}},
            {"emailAddress": {"name": "", "address": "bob@example.com"}}
        ],
        "receivedDateTime": "2026-12-09T09:10:37Z",
        "isRead": false,
        "flag": {"flagStatus": "flagged"},
        "hasAttachments": true,
        "internetMessageId": "<x1@example.com>",
        "conversationId": "AAQkAD-conv",
        "bodyPreview": "In allegato la fattura"
    }"""));
    assert (h.id == "AAMkAD1");
    assert (h.subject == "Fattura dicembre");
    assert (h.from != null && h.from.contains ("acquisti@example.com"));
    assert (h.to != null && h.to.contains ("anna@example.com") && h.to.contains ("bob@example.com"));
    assert (h.received == "2026-12-09T09:10:37Z");
    assert (!h.seen);
    assert (h.flagged);
    assert (h.has_attachment);
    assert (h.internet_message_id == "<x1@example.com>");
    assert (h.preview == "In allegato la fattura");
    var all = HeaderField.SUBJECT | HeaderField.FROM | HeaderField.TO | HeaderField.DATE
        | HeaderField.SEEN | HeaderField.FLAGGED | HeaderField.ATTACH | HeaderField.PREVIEW
        | HeaderField.MSGID | HeaderField.CONVERSATION | HeaderField.PARSED;
    assert (h.present == all);
}

/* Delta pages often carry only what changed. The presence mask is what
 * stops the merge from wiping the rest. */
void test_partial_header () {
    var h = Client.header_from_object (parse ("""{
        "id": "AAMkAD1",
        "isRead": true
    }"""));
    assert (h.seen);
    assert (h.present == (HeaderField.PARSED | HeaderField.SEEN));
}

void test_null_members () {
    var h = Client.header_from_object (parse ("""{
        "id": "AAMkAD2",
        "subject": null,
        "flag": {"flagStatus": "notFlagged"},
        "from": null
    }"""));
    assert (h.subject == null);
    assert (!h.flagged);
    assert ((h.present & HeaderField.SUBJECT) == 0);
    assert ((h.present & HeaderField.FROM) == 0);
}

void test_folder () {
    var f = Client.folder_from_object (parse ("""{
        "id": "AQMkAD-inbox",
        "displayName": "Posta in arrivo",
        "parentFolderId": "AQMkAD-root",
        "childFolderCount": 2,
        "unreadItemCount": 5,
        "totalItemCount": 1234
    }"""), null);
    assert (f.id == "AQMkAD-inbox");
    assert (f.display_name == "Posta in arrivo");
    assert (f.parent_id == "AQMkAD-root");
    assert (f.total_item_count == 1234);
    assert (f.unread_item_count == 5);
    assert (f.child_folder_count == 2);

    var child = Client.folder_from_object (parse ("""{"id": "c", "displayName": "Clienti"}"""), "AQMkAD-inbox");
    assert (child.parent_id == "AQMkAD-inbox");
    assert (child.total_item_count == 0);
}

int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/graph-json/full-header", test_full_header);
    Test.add_func ("/graph-json/partial-header", test_partial_header);
    Test.add_func ("/graph-json/null-members", test_null_members);
    Test.add_func ("/graph-json/folder", test_folder);
    return Test.run ();
}
