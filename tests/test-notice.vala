/* orbylis-keep-file */

class Fixture {
    public Sandbox box = new Sandbox ();
    public GenericArray<string> told = new GenericArray<string> ();

    ~Fixture () {
        box.remove ();
    }

    public void run () {
        var notice = new Migrate.Notice (box.at ("kept"), box.at ("not-installed"),
                                         box.at ("state"),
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

/* A service that appears a moment later is waited for; one that never does is given up on */
void test_waits_for_the_service () {
    var bus = new TestDBus (TestDBusFlags.NONE);
    bus.up ();
    try {
        var connection = new DBusConnection.for_address_sync (bus.get_bus_address (),
            DBusConnectionFlags.AUTHENTICATION_CLIENT | DBusConnectionFlags.MESSAGE_BUS_CONNECTION);
        Timeout.add (500, () => {
            Bus.own_name_on_connection (connection, "org.example.Late", BusNameOwnerFlags.NONE);
            return Source.REMOVE;
        });
        assert_true (Migrate.wait_for_name (connection, "org.example.Late", 10));
        assert_false (Migrate.wait_for_name (connection, "org.example.Never", 1));
        connection.close_sync ();
    } catch (Error e) {
        error ("%s", e.message);
    }
    bus.down ();
}

void test_not_installed_once () {
    var f = new Fixture ();
    f.box.put ("not-installed", "");
    f.run ();
    f.box.put ("not-installed", "com.example.Refused\n");
    f.run ();
    f.run ();
    assert_cmpint (f.told.length, CompareOperator.EQ, 1);
    assert_true ("Software: com.example.Refused" in f.told[0]);
}

public static int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/notice/nothing", test_nothing_to_say);
    Test.add_func ("/notice/kept-apps", test_kept_apps_once);
    Test.add_func ("/notice/not-installed", test_not_installed_once);
    Test.add_func ("/notice/failed", test_failed_move_told_once_each_time);
    Test.add_func ("/notice/waits-for-the-service", test_waits_for_the_service);
    return Test.run ();
}
