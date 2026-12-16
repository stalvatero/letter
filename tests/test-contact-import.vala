/* Contacts from CSV and vCard files: separators, quotes, column guesses
 * (Outlook, Google, Italian headers) and the rows mapped to contacts. */

void test_csv_parse () {
    var rows = Mail.ContactImport.parse_csv ("Nome;Cognome;E-mail\r\n\"Rossi; Mario\";\"Detto \"\"Super\"\"\";mario@example.com\r\n;;\r\nAnna;Bianchi;anna@example.com");
    assert (rows.length == 3);
    assert (rows[1][0] == "Rossi; Mario");
    assert (rows[1][1] == "Detto \"Super\"");
    assert (rows[2][2] == "anna@example.com");

    var multi = Mail.ContactImport.parse_csv ("Name,Notes\n\"Ada\",\"line one\nline two\"\n");
    assert (multi.length == 2);
    assert (multi[1][1] == "line one\nline two");

    var tabs = Mail.ContactImport.parse_csv ("Name\tEmail\nAda\tada@example.com\n");
    assert (tabs[1][1] == "ada@example.com");
}

void test_guess () {
    assert (Mail.ContactImport.guess ("First Name") == Mail.ImportField.GIVEN_NAME);
    assert (Mail.ContactImport.guess ("Cognome") == Mail.ImportField.SURNAME);
    assert (Mail.ContactImport.guess ("E-mail Address") == Mail.ImportField.EMAIL);
    assert (Mail.ContactImport.guess ("E-mail 2 Address") == Mail.ImportField.EMAIL);
    assert (Mail.ContactImport.guess ("E-mail Display Name") == Mail.ImportField.IGNORE);
    assert (Mail.ContactImport.guess ("E-mail 1 - Value") == Mail.ImportField.EMAIL);
    assert (Mail.ContactImport.guess ("E-mail 1 - Type") == Mail.ImportField.IGNORE);
    assert (Mail.ContactImport.guess ("Mobile Phone") == Mail.ImportField.PHONE);
    assert (Mail.ContactImport.guess ("Telefono cellulare") == Mail.ImportField.PHONE);
    assert (Mail.ContactImport.guess ("Business Postal Code") == Mail.ImportField.POSTAL_CODE);
    assert (Mail.ContactImport.guess ("Città") == Mail.ImportField.CITY);
    assert (Mail.ContactImport.guess ("Group Membership") == Mail.ImportField.CATEGORIES);
    assert (Mail.ContactImport.guess ("Organization 1 - Name") == Mail.ImportField.COMPANY);
    assert (Mail.ContactImport.guess ("Whatever") == Mail.ImportField.IGNORE);
}

void test_rows () {
    var rows = Mail.ContactImport.parse_csv (
        "First Name,Last Name,E-mail Address,E-mail 2 Address,Mobile Phone,Company,Business Street,Business City,Business Postal Code,Categories\n" +
        "Ada,Lovelace,ada@example.com,ada.home@example.com,+39 333 1234567,Example Srl,Via Roma 1,Milano,20100,Amici;Lavoro\n" +
        ",,,,,,,,,\n" +
        ",,solo@example.com,,,,,,,\n");
    Mail.ImportField[] map = {};
    for (uint c = 0; c < rows[0].length; c++)
        map += Mail.ContactImport.guess (rows[0][c]);
    var people = Mail.ContactImport.from_rows (rows, 1, map);
    assert (people.length == 2);
    var ada = people[0].person;
    assert (ada.name == "Ada Lovelace");
    assert (ada.given_name == "Ada" && ada.surname == "Lovelace");
    assert (ada.email == "ada@example.com");
    assert (ada.details.length == 1 && ada.details[0].label == "email");
    assert (ada.phone == "+39 333 1234567");
    assert (ada.company == "Example Srl");
    assert (ada.address == "Via Roma 1, Milano, 20100");
    assert (ada.categories.length == 2);
    /* Only an address: the address becomes the name. */
    assert (people[1].person.name == "solo@example.com");

    var book = new GenericArray<LetterGraph.BookContact> ();
    book.add (new LetterGraph.BookContact () { name = "Altro", email = "ADA@example.com" });
    assert (Mail.ContactImport.already_in (ada, book));
    assert (!Mail.ContactImport.already_in (people[1].person, book));
}

void test_vcards () {
    var text = "BEGIN:VCARD\r\nVERSION:3.0\r\nFN:Ada Lovelace\r\nN:Lovelace;Ada;;;\r\nEMAIL:ada@example.com\r\nEND:VCARD\r\n" +
        "BEGIN:VCARD\r\nVERSION:3.0\r\nFN:Alan Turing\r\nTEL;TYPE=CELL:+44 20 0000\r\nEND:VCARD\r\n";
    assert (Mail.ContactImport.looks_like_vcard (text));
    var cards = Mail.ContactImport.from_vcards (text);
    assert (cards.length == 2);
    assert (cards[0].person.email == "ada@example.com");
    assert (cards[1].person.phone == "+44 20 0000");
}

void test_decode () {
    uint8[] latin = { 'C', 'i', 't', 't', 0xE0 };
    assert (Mail.ContactImport.decode (latin) == "Città");
    uint8[] bom = { 0xEF, 0xBB, 0xBF, 'A' };
    assert (Mail.ContactImport.decode (bom) == "A");
}

int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/contact-import/csv", test_csv_parse);
    Test.add_func ("/contact-import/guess", test_guess);
    Test.add_func ("/contact-import/rows", test_rows);
    Test.add_func ("/contact-import/vcards", test_vcards);
    Test.add_func ("/contact-import/decode", test_decode);
    return Test.run ();
}
