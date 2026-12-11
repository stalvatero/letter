/* Event kinds: title suggestions and defaults. */

void expect_kind (string title, string kind) {
    var got = Mail.EventKind.suggest (title);
    if (got != kind)
        error ("“%s” → “%s”, expected “%s”", title, got, kind);
}

void test_suggest () {
    expect_kind ("Riunione di reparto", "meeting");
    expect_kind ("Riunioni settimanali", "meeting");
    expect_kind ("Call con Marco", "call");
    expect_kind ("call su Teams con il cliente", "video");
    expect_kind ("Volo per Roma", "travel");
    expect_kind ("Pranzo con Anna", "meal");
    expect_kind ("Compleanno di Luca", "birthday");
    expect_kind ("Dentista", "health");
    expect_kind ("Studio dentistico", "health");
    expect_kind ("Palestra", "sport");
    expect_kind ("Ferie", "holiday");
    expect_kind ("Scadenza F24", "deadline");
    expect_kind ("Esame di analisi", "study");
    expect_kind ("Workshop UX", "meeting");
    expect_kind ("Weekly sync", "meeting");
    expect_kind ("Meetup", "");
    expect_kind ("Cena", "meal");
    expect_kind ("Training", "");
    expect_kind ("Due chiacchiere", "");
    expect_kind ("", "");
    expect_kind ("Meeting", "meeting");
}

void test_defaults () {
    assert (Mail.EventKind.default_minutes ("call") == 30);
    assert (Mail.EventKind.default_minutes ("meal") == 90);
    assert (Mail.EventKind.default_minutes ("study") == 0);
    assert (Mail.EventKind.default_all_day ("birthday"));
    assert (!Mail.EventKind.default_all_day ("meeting"));
    assert (Mail.EventKind.is_known ("deadline"));
    assert (!Mail.EventKind.is_known ("party"));
    assert (!Mail.EventKind.is_known (""));
    assert (Mail.EventKind.icon ("travel") == "letter-event-travel-symbolic");
    assert (Mail.EventKind.icon ("") == "letter-event-none-symbolic");
    assert (Mail.EventKind.default_reminder ("meeting", false) == 15);
    assert (Mail.EventKind.default_reminder ("deadline", true) == 900);
    assert (Mail.EventKind.default_reminder ("holiday", true) == -1);
    assert (Mail.EventKind.default_show_as ("travel", false) == "oof");
    assert (Mail.EventKind.default_show_as ("birthday", true) == "free");
    assert (Mail.EventKind.default_show_as ("", true) == "free");
    assert (Mail.EventKind.default_show_as ("call", false) == "busy");
}

int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/event-kind/suggest", test_suggest);
    Test.add_func ("/event-kind/defaults", test_defaults);
    return Test.run ();
}
