using Mail;

/* A line of the header list cache hands its People addresses back, and they
 * do not end up in the thread references. */

Message row (string line) {
    var folder = new Folder () { name = "Inbox", full_name = "INBOX" };
    var message = Mail.Window.message_from_header_cache_line (folder, line, false);
    assert (message != null);
    return message;
}

void test_addresses () {
    var message = row ("1\t1766000000\t1\t11\tHello\tAda\tme@example.com\t\tHi\t\t\tada@example.org\tme@example.com");
    assert (message.from_address == "ada@example.org");
    assert (message.recipient_addresses == "me@example.com");
    assert (message.msgid_refs.length == 0);
}

void test_addresses_and_references () {
    var message = row ("2\t1766000001\t1\t12\tRe: Hello\tAda\tme@example.com\t\tHi\t\t11,10\tada@example.org\tme@example.com");
    assert (message.from_address == "ada@example.org");
    assert (message.msgid_refs.length == 2);
    assert (message.msgid_refs[1] == 10);
}

void test_line_without_addresses () {
    var message = row ("3\t1766000002\t1\t13\tOld cache\tAda\tme@example.com\t\tHi\t\t11");
    assert (message.from_address == null || message.from_address.length == 0);
    assert (message.msgid_refs.length == 1);
}

int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/header-cache/addresses", test_addresses);
    Test.add_func ("/header-cache/addresses-and-references", test_addresses_and_references);
    Test.add_func ("/header-cache/line-without-addresses", test_line_without_addresses);
    return Test.run ();
}
