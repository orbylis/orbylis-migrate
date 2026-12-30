/* orbylis-keep-file */

class Fixture {
    public Sandbox box = new Sandbox ();
    public GenericArray<string> told = new GenericArray<string> ();

    ~Fixture () {
        box.remove ();
    }

    public void run () {
        var notice = new Migrate.Notice (box.at ("kept"), box.at ("state"),
                                         (title, body) => told.add (title + ": " + body));
        try {
            notice.run ();
        } catch (Error e) {
            error ("%s", e.message);
        }
    }
}

void test_nothing_to_say () {
    var f = new Fixture ();
    f.run ();
    f.box.put ("kept", "");
    f.run ();
    assert_cmpint (f.told.length, CompareOperator.EQ, 0);
}

void test_kept_apps_once () {
    var f = new Fixture ();
    f.box.put ("kept", "com.example.Gone\ncom.example.Other\n");
    f.run ();
    f.run ();
    assert_cmpint (f.told.length, CompareOperator.EQ, 1);
    assert_true ("com.example.Gone, com.example.Other" in f.told[0]);
}

void test_failed_move_told_once_each_time () {
    var f = new Fixture ();
    f.box.put ("state/failed");
    f.run ();
    f.run ();
    assert_cmpint (f.told.length, CompareOperator.EQ, 1);
    FileUtils.remove (f.box.at ("state/failed"));
    f.run ();
    f.box.put ("state/failed");
    f.run ();
    assert_cmpint (f.told.length, CompareOperator.EQ, 2);
}

public static int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/notice/nothing", test_nothing_to_say);
    Test.add_func ("/notice/kept-apps", test_kept_apps_once);
    Test.add_func ("/notice/failed", test_failed_move_told_once_each_time);
    return Test.run ();
}
