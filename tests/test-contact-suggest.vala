/* Compose suggestions from Letter's own data: the address books the
 * Contacts view keeps on disk and the addresses the user wrote to. A
 * mistake here hides a contact the user has, ranks a one-off address over
 * someone written to every day, or trusts a stranger's remote images. */

using Mail;

string data_dir;

void write_file (string name, string contents) {
    try {
        FileUtils.set_contents (Path.build_filename (data_dir, "letter", name), contents);
    } catch (Error e) {
        error ("%s", e.message);
    }
}

/* Cache files as ContactsView writes them. */
void write_books (bool with_new_colleague = false) {
    var extra = with_new_colleague
        ? """,{"id":"4","name":"Nuova Collega","email":"nuova.collega@example.com","details":[]}"""
        : "";
    write_file ("contacts-cache.json", """{
      "google:acc-a:contacts": [
        {"id":"1","name":"Mario Rossi","email":"mario.rossi@example.com",
         "details":[{"label":"email","value":"m.rossi@work.example.com","section":""}]},
        {"id":"2","name":"Daily Colleague","email":"dana@example.com","details":[]}%s
      ],
      "graph:acc-b:": [
        {"id":"3","name":"Bruno Bianchi","email":"bruno@example.org","details":[]}
      ]
    }""".printf (extra));
    write_file ("local-address-book.json", """{"hidden":false,"books":[
      {"id":"personal","name":"Personal","color":"","contacts":[
        {"id":"9","name":"Lucia Verdi","email":"lucia@example.net","details":[]}]}]}""");
}

Account account (string id) {
    return new Account () {
        uid = id,
        source_uid = id,
    };
}

int index_of (GenericArray<ContactHit> hits, string email) {
    for (int i = 0; i < hits.length; i++) {
        if (hits[i].email == email)
            return i;
    }
    return -1;
}

void test_books_are_searched () {
    var store = new ContactStore ();
    var hits = store.search_local ("ros", 12, null);
    var i = index_of (hits, "mario.rossi@example.com");
    assert (i >= 0);
    assert (hits[i].from_book);
    assert (hits[i].name == "Mario Rossi");
    /* The second address of the same contact. */
    assert (index_of (store.search_local ("work.example", 12, null), "m.rossi@work.example.com") >= 0);
    /* Local books too. */
    assert (index_of (store.search_local ("lucia", 12, null), "lucia@example.net") >= 0);
    assert (store.in_address_book ("Bruno@Example.org"));
    assert (!store.in_address_book ("stranger@example.com"));
}

void test_use_counts_for_book_contacts () {
    var store = new ContactStore ();
    var daily = new GenericArray<Recipient> ();
    daily.add (new Recipient () { email = "dana@example.com" });
    for (int i = 0; i < 10; i++)
        store.remember_recipients (daily, null);
    var once = new GenericArray<Recipient> ();
    once.add (new Recipient () { email = "dan.once@example.com" });
    store.remember_recipients (once, null);

    var hits = store.search_local ("dan", 12, null);
    assert (index_of (hits, "dana@example.com") == 0);
    assert (index_of (hits, "dan.once@example.com") == 1);
    /* A book address never shows as a bare collected one. */
    var collected = store.list_collected ();
    assert (index_of (collected, "dana@example.com") < 0);
    assert (index_of (collected, "dan.once@example.com") >= 0);
}

void test_empty_text_lists_books_by_name () {
    var store = new ContactStore ();
    var hits = store.search_local ("", 100, null);
    assert (hits.length >= 4);
    assert (hits[0].from_book);
    assert (hits[0].name == "Bruno Bianchi");
}

void test_from_account_only () {
    var settings = new Settings (Config.APP_ID);
    settings.set_boolean ("compose-contacts-all-accounts", false);
    var store = new ContactStore ();
    var a = account ("acc-a");
    assert (index_of (store.search_local ("bruno", 12, a), "bruno@example.org") < 0);
    assert (index_of (store.search_local ("mario", 12, a), "mario.rossi@example.com") >= 0);
    assert (index_of (store.search_local ("lucia", 12, a), "lucia@example.net") >= 0);
    settings.set_boolean ("compose-contacts-all-accounts", true);
    assert (index_of (store.search_local ("bruno", 12, a), "bruno@example.org") >= 0);
}

void test_books_reread_when_saved () {
    var store = new ContactStore ();
    assert (index_of (store.search_local ("nuova", 12, null), "nuova.collega@example.com") < 0);
    write_books (true);
    assert (index_of (store.search_local ("nuova", 12, null), "nuova.collega@example.com") >= 0);
}

int main (string[] args) {
    try {
        data_dir = DirUtils.make_tmp ("letter-contacts-XXXXXX");
    } catch (Error e) {
        error ("%s", e.message);
    }
    Environment.set_variable ("XDG_DATA_HOME", data_dir, true);
    DirUtils.create_with_parents (Path.build_filename (data_dir, "letter"), 0700);
    write_books ();

    Test.init (ref args);
    Test.add_func ("/contacts/books-searched", test_books_are_searched);
    Test.add_func ("/contacts/use-counts", test_use_counts_for_book_contacts);
    Test.add_func ("/contacts/empty-text", test_empty_text_lists_books_by_name);
    Test.add_func ("/contacts/from-account-only", test_from_account_only);
    Test.add_func ("/contacts/reread", test_books_reread_when_saved);
    return Test.run ();
}
