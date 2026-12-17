/* Online Accounts IMAP/SMTP settings: "host" or "host:port". */

void test_split_host () {
    string host;
    uint16 port;
    Mail.IdentityGoa.split_host ("imap.example.com", 993, out host, out port);
    assert (host == "imap.example.com" && port == 993);
    Mail.IdentityGoa.split_host ("mail.example.com:143", 993, out host, out port);
    assert (host == "mail.example.com" && port == 143);
    Mail.IdentityGoa.split_host ("[2001:db8::1]:587", 465, out host, out port);
    assert (host == "2001:db8::1" && port == 587);
    Mail.IdentityGoa.split_host ("mail.example.com:abc", 465, out host, out port);
    assert (host == "mail.example.com:abc" && port == 465);
}

void test_goa_accounts () {
    var imap = new Mail.IdentityAccount () { kind = "imap", auth_method = "goa", email = "a@example.com" };
    assert (imap.uses_goa_password ());
    assert (!imap.uses_oauth2 ());
    assert (!imap.is_goa_google ());
    var google = new Mail.IdentityAccount () { kind = "google", auth_method = "goa", email = "b@example.com" };
    assert (google.uses_oauth2 () && google.is_goa_google () && !google.uses_goa_password ());
    var ms = new Mail.IdentityAccount () { kind = "microsoft", auth_method = "goa", email = "c@example.com" };
    assert (ms.uses_oauth2 () && !ms.is_goa_google ());
    assert (ms.to_account ().backend_name == "letter-graph");
}

void test_provider_label () {
    var acc = new Mail.IdentityAccount () { kind = "google", email = "someone@gmail.com" };
    assert (Mail.IdentityGoa.provider_label (acc) == "Gmail");
    acc.email = "someone@example.com";
    assert (Mail.IdentityGoa.provider_label (acc) == "Google Workspace");
    acc.kind = "microsoft";
    assert (Mail.IdentityGoa.provider_label (acc) == "Microsoft 365");
    acc.email = "someone@hotmail.it";
    assert (Mail.IdentityGoa.provider_label (acc) == "Outlook.com");
    acc.kind = "imap";
    acc.email = "someone@mail.example.org";
    assert (Mail.IdentityGoa.provider_label (acc) == "mail.example.org");
}

int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/goa/split-host", test_split_host);
    Test.add_func ("/goa/accounts", test_goa_accounts);
    Test.add_func ("/goa/provider-label", test_provider_label);
    return Test.run ();
}
