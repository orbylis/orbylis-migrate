/* orbylis-keep-file */

void test_identifiers () {
    string[,] cases = {
        { "com.oculusdesktop.web.WebApp_1.desktop", "org.orbylis.web.WebApp_1.desktop" },
        { "/com/oculusdesktop/terminal/", "/org/orbylis/terminal/" },
        { "com.oculusdesktop.wingpanel", "org.orbylis.panel" },
        { "/io/elementary/desktop/quick-settings/", "/org/orbylis/desktop/quick-settings/" },
        { "io.elementary.appcenter.settings", "org.orbylis.appcenter.settings" },
        { "io.elementary.stylesheet.mint", "io.elementary.stylesheet.mint" }
    };
    for (int i = 0; i < cases.length[0]; i++) {
        assert_cmpstr (Migrate.Names.identifiers (cases[i, 0]), CompareOperator.EQ, cases[i, 1]);
    }
}

void test_own_words_stay () {
    foreach (unowned string text in new string[] { "my oculus-rift notes", "/home/ada/oculus-desktop/file",
                                                   "'/usr/share/oculus-mine.png'" }) {
        assert_cmpstr (Migrate.Names.references (text, "/nonexistent"), CompareOperator.EQ, text);
    }
}

void test_filenames () {
    assert_cmpstr (Migrate.Names.filename (".oculus-pairing"), CompareOperator.EQ, ".orbylis-pairing");
    assert_cmpstr (Migrate.Names.filename ("goa-oculus"), CompareOperator.EQ, "goa-orbylis");
    assert_cmpstr (Migrate.Names.filename ("oculusx"), CompareOperator.EQ, "oculusx");
}

public static int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/names/identifiers", test_identifiers);
    Test.add_func ("/names/own-words", test_own_words_stay);
    Test.add_func ("/names/filenames", test_filenames);
    return Test.run ();
}
