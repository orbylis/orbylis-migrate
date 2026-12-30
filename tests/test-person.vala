/* orbylis-keep-file
 *
 * The sign-in service against a private bus and the real keyring daemon, in a home of the test's own. */

string user_tool;

class Fixture {
    public Sandbox box = new Sandbox ();
    public GenericArray<string> lines = new GenericArray<string> ();
    public Migrate.Person.Account account;
    public string asked = "";

    public Fixture () {
        box.folder ("home");
        box.put ("state/from-oculus");
        // As root the child becomes another user, which must be able to reach its home
        var uid = (uint) Posix.getuid ();
        var gid = (uint) Posix.getgid ();
        account = new Migrate.Person.Account ("tester", uid == 0 ? 1000 : uid, uid == 0 ? 1000 : gid, box.at ("home"));
    }

    ~Fixture () {
        box.remove ();
    }

    public void own () {
        if (Posix.getuid () != 0) {
            return;
        }
        try {
            add_user ();
            FileUtils.chmod (box.root, 0755);
            new Subprocess.newv ({ "chown", "-R", "%u:%u".printf (account.uid, account.gid), box.at ("home") },
                                 SubprocessFlags.NONE).wait_check ();
        } catch (Error e) {
            error ("%s", e.message);
        }
    }

    /* The message bus only starts for a user the system knows, and a CI container has none but root. Never outside
     * a container. */
    private void add_user () throws Error {
        if (Posix.getpwuid ((Posix.uid_t) account.uid) != null) {
            return;
        }
        if (!FileUtils.test ("/run/.containerenv", FileTest.EXISTS) && !FileUtils.test ("/.dockerenv", FileTest.EXISTS)) {
            return;
        }
        new Subprocess.newv ({ "useradd", "--no-create-home", "--uid", account.uid.to_string (), "migrate-test" },
                             SubprocessFlags.NONE).wait_check ();
    }

    public Migrate.Person person (string password = "", Migrate.Person.Ask? ask = null) {
        var person = new Migrate.Person (account, password, box.at ("run"), ask);
        person.state = box.at ("state");
        person.systemctl = "true";
        person.said.connect ((line) => lines.add (line));
        return person;
    }

    /* The tool under test, copied to where the other user may run it: a build folder can be closed to it */
    public string user_copy () {
        var copy = box.at ("orbylis-migrate-user");
        try {
            File.new_for_path (user_tool).copy (File.new_for_path (copy), FileCopyFlags.NONE);
        } catch (Error e) {
            error ("%s", e.message);
        }
        FileUtils.chmod (copy, 0755);
        return copy;
    }

    public void helper (Migrate.Person person, string script) {
        person.helper = box.put ("helper", "#!/bin/sh\n" + script, 0755);
    }
}

/* The service ends right after asking for the cleanup: the asking must be over by then */
void test_cleanup_is_asked_for () {
    var f = new Fixture ();
    f.own ();
    var person = f.person ();
    var asked = f.box.at ("asked");
    person.systemctl = f.box.put ("systemctl", "#!/bin/sh\nsleep 1\necho \"$@\" > %s\n".printf (asked), 0755);
    f.helper (person, "exit 0");
    assert_cmpint (person.serve (), CompareOperator.EQ, 0);
    assert_cmpstr (f.box.read ("asked"), CompareOperator.EQ, "start --no-block orbylis-migrate-cleanup.service\n");
}

void test_not_an_upgraded_computer () {
    var f = new Fixture ();
    FileUtils.remove (f.box.at ("state/from-oculus"));
    assert_cmpint (f.person ().serve (), CompareOperator.EQ, 0);
    assert_cmpstr (joined (f.lines), CompareOperator.EQ, "skip");
}

void test_moves_once () {
    var f = new Fixture ();
    f.own ();
    var person = f.person ();
    f.helper (person, "echo 'progress 0 2'\necho noise\necho 'progress 2 2'\n");
    assert_cmpint (person.serve (), CompareOperator.EQ, 0);
    assert_cmpstr (joined (f.lines), CompareOperator.EQ, "state starting\nprogress 0 2\nprogress 2 2\ndone");
    assert_true (f.box.exists ("home/.local/state/orbylis-migrate/complete"));
    assert_true (f.box.exists ("state/signed-in"));
    assert_false (f.box.exists ("run/%u".printf (f.account.uid)));

    f.lines.remove_range (0, f.lines.length);
    assert_cmpint (f.person ().serve (), CompareOperator.EQ, 0);
    assert_cmpstr (joined (f.lines), CompareOperator.EQ, "skip");
}

void test_failure_is_noted () {
    var f = new Fixture ();
    f.own ();
    var person = f.person ();
    f.helper (person, "exit 1\n");
    assert_cmpint (person.serve (), CompareOperator.EQ, 1);
    assert_true ("failed " in f.lines[f.lines.length - 1]);
    assert_true (f.box.exists ("home/.local/state/orbylis-migrate/failed"));
    assert_false (f.box.exists ("home/.local/state/orbylis-migrate/complete"));
}

/* A login keyring holding one of our items under its old name, encrypted with secret */
void make_keyring (Fixture f, string secret) {
    f.own ();
    var script = """
set -e
export HOME="$1" XDG_RUNTIME_DIR="$2"
mkdir -p -m 700 "$XDG_RUNTIME_DIR"
printf %s "$3" | /usr/libexec/oo7-daemon --login &
daemon=$!
for i in $(seq 100); do busctl --user status org.freedesktop.secrets >/dev/null 2>&1 && break; sleep 0.1; done
printf hunter2 | timeout 30 secret-tool store --label=Passkey xdg:schema com.oculusdesktop.Passkey rp-id example.com
kill $daemon
""";
    run_in_home (f, { "dbus-run-session", "--", "sh", "-c", script, "sh", f.box.at ("home"), f.box.at ("home/run"),
                      secret });
}

string run_in_home (Fixture f, string[] argv) {
    try {
        var launcher = new SubprocessLauncher (SubprocessFlags.STDOUT_PIPE);
        launcher.set_environ ({ "HOME=" + f.box.at ("home"), "PATH=/usr/bin", "XDG_RUNTIME_DIR=" + f.box.at ("home/run") });
        if (Posix.getuid () == 0) {
            launcher.set_child_setup (() => {
                if (Posix.setgid (1000) != 0 || Posix.setuid (1000) != 0) {
                    Posix._exit (126);
                }
            });
        }
        var process = launcher.spawnv (argv);
        string output;
        process.communicate_utf8 (null, null, out output, null);
        assert_true (process.get_successful ());
        return output;
    } catch (Error e) {
        error ("%s", e.message);
    }
}

/* The schema the passkey is filed under now, asked of a keyring daemon opened with secret */
string schema_after (Fixture f, string secret) {
    return run_in_home (f, { "dbus-run-session", "--", "sh", "-c", """
printf %s "$1" | /usr/libexec/oo7-daemon --login >/dev/null 2>&1 &
daemon=$!
for i in $(seq 100); do busctl --user status org.freedesktop.secrets >/dev/null 2>&1 && break; sleep 0.1; done
timeout 30 secret-tool search --all rp-id example.com 2>&1
kill $daemon
""", "sh", secret });
}

bool can_try_the_keyring () {
    if (!FileUtils.test ("/usr/libexec/oo7-daemon", FileTest.IS_EXECUTABLE)
        || Environment.find_program_in_path ("secret-tool") == null) {
        Test.skip ("needs oo7-daemon and secret-tool");
        return false;
    }

    return true;
}

void test_keyring_with_the_password () {
    if (!can_try_the_keyring ()) {
        return;
    }
    var f = new Fixture ();
    make_keyring (f, "correct horse");
    var person = f.person ("correct horse");
    person.helper = f.user_copy ();
    assert_cmpint (person.serve (), CompareOperator.EQ, 0);
    assert_true ("org.orbylis.Passkey" in schema_after (f, "correct horse"));
}

void test_keyring_password_asked_for () {
    if (!can_try_the_keyring ()) {
        return;
    }
    var f = new Fixture ();
    make_keyring (f, "correct horse");
    Migrate.Person.Ask ask = () => {
        f.asked = "password";
        return "correct horse";
    };
    var person = f.person ("", ask);
    person.helper = f.user_copy ();
    assert_cmpint (person.serve (), CompareOperator.EQ, 0);
    assert_cmpstr (f.asked, CompareOperator.EQ, "password");
    assert_true ("org.orbylis.Passkey" in schema_after (f, "correct horse"));
}

void test_keyring_with_the_sealed_key () {
    if (!can_try_the_keyring ()) {
        return;
    }
    var f = new Fixture ();
    f.box.put ("home/.config/credstore.encrypted/oo7.keyring-encryption-password", "sealed");
    make_keyring (f, "0123456789abcdef");
    var person = f.person ("");
    // Stands in for the TPM
    person.systemd_creds = f.box.put ("creds", "#!/bin/sh\ncat >/dev/null\nprintf 0123456789abcdef\n", 0755);
    person.helper = f.user_copy ();
    assert_cmpint (person.serve (), CompareOperator.EQ, 0);
    assert_true ("org.orbylis.Passkey" in schema_after (f, "0123456789abcdef"));
}

public static int main (string[] args) {
    Test.init (ref args);
    user_tool = Environment.get_variable ("USER_TOOL");
    Test.add_func ("/person/cleanup-asked", test_cleanup_is_asked_for);
    Test.add_func ("/person/not-upgraded", test_not_an_upgraded_computer);
    Test.add_func ("/person/once", test_moves_once);
    Test.add_func ("/person/failure", test_failure_is_noted);
    Test.add_func ("/person/keyring-password", test_keyring_with_the_password);
    Test.add_func ("/person/keyring-asked", test_keyring_password_asked_for);
    Test.add_func ("/person/keyring-sealed", test_keyring_with_the_sealed_key);
    return Test.run ();
}
