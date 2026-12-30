/* orbylis-keep-file */

class Fixture {
    public Sandbox box;
    public FakeRunner runner;
    public GenericArray<string> messages = new GenericArray<string> ();
    public Migrate.System migration;

    public Fixture (int status = 0) {
        box = new Sandbox ();
        runner = new FakeRunner ((argv) => new Migrate.Result (status));
        migration = new Migrate.System (box.root, runner);
        migration.logged.connect ((message) => messages.add (message));
    }

    ~Fixture () {
        box.remove ();
    }
}

void test_accounts () {
    var f = new Fixture ();
    f.box.put ("etc/group", "root:x:0:\noculus-rgb:x:970:oculus-lighting\n");
    f.box.put ("etc/passwd", "root:x:0:0::/root:/bin/sh\n"
               + "oculus-lighting:x:971:971::/var/lib/oculus-lighting:/bin/sh\n");
    try {
        f.migration.accounts ();
    } catch (Error e) {
        error ("%s", e.message);
    }
    var prefix = "--prefix " + f.box.root;
    assert_cmpstr (f.runner.all (), CompareOperator.EQ,
                   "groupmod %s -n orbylis-rgb oculus-rgb\n".printf (prefix)
                   + "usermod %s -l orbylis-lighting -d /var/lib/orbylis-lighting oculus-lighting".printf (prefix));
}

void test_accounts_alone () {
    var f = new Fixture ();
    f.box.put ("etc/group", "oculus-rgb:x:970:\n");
    f.box.put ("var/lib/oculus-pairing/devices.json", "{}");
    assert_cmpint (f.migration.migrate_accounts (), CompareOperator.EQ, 0);
    assert_cmpstr (f.runner.all (), CompareOperator.EQ,
                   "groupmod --prefix %s -n orbylis-rgb oculus-rgb".printf (f.box.root));
    assert_true (f.box.exists ("var/lib/oculus-pairing/devices.json"));
    assert_false (f.box.exists ("etc/orbylis-migrate/system.done"));

    f.box.put ("etc/orbylis-migrate/system.done");
    assert_cmpint (f.migration.migrate_accounts (), CompareOperator.EQ, 0);
    assert_cmpint (f.runner.commands.length, CompareOperator.EQ, 1);
}

string[] ordered (string unit, string key) {
    var file = new KeyFile ();
    try {
        file.load_from_file (Path.build_filename (Environment.get_variable ("UNITS"), unit), KeyFileFlags.NONE);
        return file.has_key ("Unit", key) ? file.get_string ("Unit", key).split (" ") : new string[0];
    } catch (Error e) {
        error ("%s: %s", unit, e.message);
    }
}

/* systemd-sysusers runs before any disk is mounted: a unit can be before it or after the mounts, never both. Both
 * makes a cycle that stops the computer from starting. */
void test_units_make_no_cycle () {
    const string ACCOUNTS = "orbylis-migrate-accounts.service";
    const string SYSTEM = "orbylis-migrate-system.service";
    assert_true ("systemd-sysusers.service" in ordered (ACCOUNTS, "Before"));
    assert_false ("local-fs.target" in ordered (ACCOUNTS, "After"));
    assert_true ("local-fs.target" in ordered (SYSTEM, "After"));
    assert_false ("systemd-sysusers.service" in ordered (SYSTEM, "Before"));
    assert_true (ACCOUNTS in ordered (SYSTEM, "Wants"));
}

void test_account_already_there () {
    var f = new Fixture ();
    f.box.put ("etc/group", "oculus-rgb:x:970:\norbylis-rgb:x:969:\n");
    try {
        f.migration.accounts ();
    } catch (Error e) {
        error ("%s", e.message);
    }
    assert_cmpint (f.runner.commands.length, CompareOperator.EQ, 0);
    assert_true ("both accounts exist" in f.messages[0]);
}

void test_state_folder_moves () {
    var f = new Fixture ();
    f.box.put ("var/lib/oculus-pairing/devices.json", "{}");
    f.box.folder ("var/lib/orbylis-pairing");  // tmpfiles made it, empty
    try {
        f.migration.folders ();
    } catch (Error e) {
        error ("%s", e.message);
    }
    assert_cmpstr (f.box.link ("var/lib/oculus-pairing"), CompareOperator.EQ, "orbylis-pairing");
    assert_cmpstr (f.box.read ("var/lib/oculus-pairing/devices.json"), CompareOperator.EQ, "{}");
}

void test_two_folders_are_kept () {
    var f = new Fixture ();
    f.box.put ("var/lib/oculus-family/a", "1");
    f.box.put ("var/lib/orbylis-family/b", "2");
    try {
        f.migration.folders ();
    } catch (Error e) {
        error ("%s", e.message);
    }
    assert_cmpstr (f.box.read ("var/lib/oculus-family/a"), CompareOperator.EQ, "1");
    assert_true ("both exist" in f.messages[0]);
}

void test_the_app_plan_keeps_the_old_names () {
    var f = new Fixture ();
    var plan = "{\"old\" : [\"app/com.oculusdesktop.web/x86_64/stable\"]}";
    f.box.put ("var/lib/orbylis-migrate/plan.json", plan);
    f.box.put ("var/lib/orbylis-pairing/devices.json", "com.oculusdesktop.web");
    try {
        f.migration.state ();
    } catch (Error e) {
        error ("%s", e.message);
    }
    assert_cmpstr (f.box.read ("var/lib/orbylis-migrate/plan.json"), CompareOperator.EQ, plan);
    assert_cmpstr (f.box.read ("var/lib/orbylis-pairing/devices.json"), CompareOperator.EQ, "org.orbylis.web");
}

void test_configuration () {
    var f = new Fixture ();
    f.box.put ("usr/libexec/orbylis-pin");
    f.box.put ("etc/polkit-1/rules.d/47-oculus-family.rules",
               "action == \"com.oculusdesktop.Family1.manage\"; run(\"oculus-pin\"); // oculus-mine");
    try {
        f.migration.configuration ();
    } catch (Error e) {
        error ("%s", e.message);
    }
    assert_cmpstr (f.box.read ("etc/polkit-1/rules.d/47-orbylis-family.rules"), CompareOperator.EQ,
                   "action == \"org.orbylis.Family1.manage\"; run(\"orbylis-pin\"); // oculus-mine");
}

void test_new_image_file_wins () {
    var f = new Fixture ();
    f.box.put ("etc/flatpak/remotes.d/oculus.flatpakrepo", "old");
    f.box.put ("etc/flatpak/remotes.d/orbylis.flatpakrepo", "new");
    try {
        f.migration.configuration ();
    } catch (Error e) {
        error ("%s", e.message);
    }
    assert_cmpstr (f.box.read ("etc/flatpak/remotes.d/orbylis.flatpakrepo"), CompareOperator.EQ, "new");
}

void test_units () {
    var f = new Fixture ();
    f.box.put ("usr/lib/systemd/system/orbylis-boot-menu.service");
    f.box.folder ("etc/systemd/system/multi-user.target.wants");
    FileUtils.symlink ("/dev/null", f.box.at ("etc/systemd/system/oculus-home-space.timer"));
    FileUtils.symlink ("/usr/lib/systemd/system/oculus-boot-menu.service",
                       f.box.at ("etc/systemd/system/multi-user.target.wants/oculus-boot-menu.service"));
    f.box.put ("etc/systemd/system/oculus-boot-good.service.d/mine.conf", "[Service]");
    try {
        f.migration.units ();
    } catch (Error e) {
        error ("%s", e.message);
    }
    assert_cmpstr (f.box.link ("etc/systemd/system/orbylis-home-space.timer"), CompareOperator.EQ, "/dev/null");
    assert_cmpstr (f.box.link ("etc/systemd/system/multi-user.target.wants/orbylis-boot-menu.service"),
                   CompareOperator.EQ, "/usr/lib/systemd/system/orbylis-boot-menu.service");
    assert_cmpstr (f.box.read ("etc/systemd/system/orbylis-boot-good.service.d/mine.conf"), CompareOperator.EQ,
                   "[Service]");
    assert_false (f.box.exists ("etc/systemd/system/oculus-home-space.timer"));
}

void test_authselect () {
    var f = new Fixture ();
    f.box.put ("etc/authselect/authselect.conf", "custom/oculus\nwith-fingerprint\n");
    f.box.folder ("etc/authselect/custom/orbylis");
    try {
        f.migration.authselect ();
    } catch (Error e) {
        error ("%s", e.message);
    }
    assert_cmpstr (f.runner.all (), CompareOperator.EQ,
                   "authselect select custom/orbylis with-fingerprint --force");
}

void test_service_records () {
    var f = new Fixture ();
    f.box.put ("var/lib/AccountsService/users/ada",
               "[io.elementary.pantheon.AccountsService]\nPrefersColorScheme=1\n");
    f.box.put ("var/lib/orbylis-services/grants/com.oculusdesktop.web.json", "{\"app\": \"com.oculusdesktop.web\"}");
    f.box.put ("var/lib/orbylis-services/activity.db", "x");
    try {
        uint8[] binary = { 0 };
        foreach (var c in "com.oculusdesktop.web".data) {
            binary += c;
        }
        FileUtils.set_data (f.box.at ("var/lib/orbylis-services/activity.db"), binary);
        f.migration.account_records ();
        f.migration.state ();
    } catch (Error e) {
        error ("%s", e.message);
    }
    assert_true ("[org.orbylis.pantheon.AccountsService]" in f.box.read ("var/lib/AccountsService/users/ada"));
    assert_cmpstr (f.box.read ("var/lib/orbylis-services/grants/org.orbylis.web.json"), CompareOperator.EQ,
                   "{\"app\": \"org.orbylis.web\"}");
    assert_true ("activity.db" in f.messages[0]);
}

void test_whole_run_once () {
    var f = new Fixture ();
    f.box.put ("etc/group", "oculus-rgb:x:970:\n");
    f.box.put ("var/lib/oculus/x", "1");
    assert_cmpint (f.migration.migrate (), CompareOperator.EQ, 0);
    assert_true (f.box.exists ("etc/orbylis-migrate/system.done"));
    assert_true (f.box.exists ("var/lib/orbylis-migrate/from-oculus"));
    var run = f.runner.commands.length;
    assert_cmpint (new Migrate.System (f.box.root, f.runner).migrate (), CompareOperator.EQ, 0);
    assert_cmpint (f.runner.commands.length, CompareOperator.EQ, run);
}

void test_new_installation_has_nothing_to_move () {
    var f = new Fixture ();
    assert_cmpint (f.migration.migrate (), CompareOperator.EQ, 0);
    assert_false (f.box.exists ("var/lib/orbylis-migrate/from-oculus"));
}

void test_folder_the_kernel_will_not_rename () {
    var f = new Fixture ();
    f.box.put ("etc/oculus/a.conf", "1");
    Migrate.Files.RenameFunc refuse = (old_path, new_path) => {
        Posix.errno = Posix.EXDEV;
        return -1;
    };
    Migrate.Files.rename_for_test = refuse;
    try {
        f.migration.folders ();
    } catch (Error e) {
        error ("%s", e.message);
    }
    Migrate.Files.rename_for_test = null;
    assert_cmpstr (f.box.read ("etc/orbylis/a.conf"), CompareOperator.EQ, "1");
    assert_cmpstr (f.box.link ("etc/oculus"), CompareOperator.EQ, "orbylis");
}

void test_failure_is_tried_again () {
    var f = new Fixture (1);
    f.box.put ("etc/group", "oculus-rgb:x:970:\n");
    assert_cmpint (f.migration.migrate (), CompareOperator.EQ, 1);
    assert_false (f.box.exists ("etc/orbylis-migrate/system.done"));
}

public static int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/system/accounts", test_accounts);
    Test.add_func ("/system/accounts-alone", test_accounts_alone);
    Test.add_func ("/system/unit-order", test_units_make_no_cycle);
    Test.add_func ("/system/account-already-there", test_account_already_there);
    Test.add_func ("/system/state-folder", test_state_folder_moves);
    Test.add_func ("/system/two-folders", test_two_folders_are_kept);
    Test.add_func ("/system/app-plan", test_the_app_plan_keeps_the_old_names);
    Test.add_func ("/system/configuration", test_configuration);
    Test.add_func ("/system/new-image-file-wins", test_new_image_file_wins);
    Test.add_func ("/system/units", test_units);
    Test.add_func ("/system/authselect", test_authselect);
    Test.add_func ("/system/service-records", test_service_records);
    Test.add_func ("/system/whole-run", test_whole_run_once);
    Test.add_func ("/system/new-installation", test_new_installation_has_nothing_to_move);
    Test.add_func ("/system/cross-device", test_folder_the_kernel_will_not_rename);
    Test.add_func ("/system/failure", test_failure_is_tried_again);
    return Test.run ();
}
