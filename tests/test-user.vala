/* orbylis-keep-file
 *
 * Settings, permissions and the keyring are tried against a private bus: the real dconf and permission store, and a
 * stand-in for the secret service. */

class Fixture {
    public Sandbox box = new Sandbox ();
    public GenericArray<string> messages = new GenericArray<string> ();
    public string home;

    public Fixture () {
        box.folder ("home");
        box.put ("root/usr/bin/orbylis-dev");
        box.put ("root/usr/bin/orbylis-pairing-bridge");
        home = box.at ("home");
    }

    ~Fixture () {
        box.remove ();
    }

    public string put (string path, string text = "") {
        return box.put ("home/" + path, text);
    }

    public string read (string path) {
        return box.read ("home/" + path);
    }

    public bool exists (string path) {
        return box.exists ("home/" + path);
    }

    public Migrate.User person (Migrate.Runner? runner = null, DBusConnection? bus = null) {
        var user = new Migrate.User (home, box.at ("root"), runner, bus);
        user.logged.connect ((message) => messages.add (message));
        return user;
    }
}

void test_folders () {
    var f = new Fixture ();
    f.put (".config/oculus-pairing/apps.json", "{\"com.oculusdesktop.web\": 1}");
    f.put (".local/share/oculus-web/places.sqlite", "x");
    f.put (".var/app/com.oculusdesktop.stamp/data/oculus-stamp/mail", "m");
    f.put (".cache/oculus-web/c", "c");
    var person = f.person ();
    try {
        person.folders ();
        person.own_files ();
    } catch (Error e) {
        error ("%s", e.message);
    }
    assert_cmpstr (f.read (".config/orbylis-pairing/apps.json"), CompareOperator.EQ, "{\"org.orbylis.web\": 1}");
    assert_cmpstr (f.read (".local/share/orbylis-web/places.sqlite"), CompareOperator.EQ, "x");
    assert_cmpstr (f.read (".var/app/org.orbylis.stamp/data/orbylis-stamp/mail"), CompareOperator.EQ, "m");
    assert_true (Migrate.Files.is_link (f.box.at ("home/.var/app/com.oculusdesktop.stamp")));
    assert_false (f.exists (".cache/oculus-web"));
}

void test_launchers_and_keys () {
    var f = new Fixture ();
    f.put (".config/autostart/com.oculusdesktop.onboarding.desktop", "Exec=com.oculusdesktop.onboarding\n");
    f.put (".config/mimeapps.list", "text/html=com.oculusdesktop.web.desktop\n");
    f.put (".local/share/flatpak/overrides/com.oculusdesktop.stamp", "[Context]\n");
    f.put (".ssh/oculus-pair", "key");
    f.put (".ssh/authorized_keys", "command=\"oculus-pairing-bridge x\" ssh-ed25519 AAAA me@oculus-laptop\n");
    var person = f.person ();
    try {
        person.launchers ();
        person.ssh ();
    } catch (Error e) {
        error ("%s", e.message);
    }
    assert_cmpstr (f.read (".config/autostart/org.orbylis.onboarding.desktop"), CompareOperator.EQ,
                   "Exec=org.orbylis.onboarding\n");
    assert_cmpstr (f.read (".config/mimeapps.list"), CompareOperator.EQ, "text/html=org.orbylis.web.desktop\n");
    assert_true (f.exists (".local/share/flatpak/overrides/org.orbylis.stamp"));
    assert_cmpstr (f.read (".ssh/orbylis-pair"), CompareOperator.EQ, "key");
    assert_true ("command=\"orbylis-pairing-bridge x\" ssh-ed25519 AAAA me@oculus-laptop"
                 in f.read (".ssh/authorized_keys"));
}

/* A dbus-daemon of the test's own, with dconf and the permission store started on demand in the fixture's home */
class Bus {
    public string address;
    private Subprocess daemon;

    public Bus (Fixture f) {
        f.box.folder ("run");
        try {
            var launcher = new SubprocessLauncher (SubprocessFlags.STDOUT_PIPE);
            launcher.set_environ ({ "HOME=" + f.home, "XDG_RUNTIME_DIR=" + f.box.at ("run"), "PATH=/usr/bin" });
            daemon = launcher.spawnv ({ "dbus-daemon", "--session", "--nofork", "--print-address",
                                        "--address=unix:path=" + f.box.at ("run/bus") });
            address = new DataInputStream (daemon.get_stdout_pipe ()).read_line ();
        } catch (Error e) {
            error ("%s", e.message);
        }
    }

    public DBusConnection connect () {
        try {
            return new DBusConnection.for_address_sync (address, DBusConnectionFlags.AUTHENTICATION_CLIENT
                                                        | DBusConnectionFlags.MESSAGE_BUS_CONNECTION);
        } catch (Error e) {
            error ("%s", e.message);
        }
    }

    ~Bus () {
        daemon.force_exit ();
    }
}

/* Runs programs in the fixture's home, on its bus */
class HomeRunner : Migrate.Runner {
    private string[] environment;

    public HomeRunner (Fixture f, Bus bus) {
        environment = { "HOME=" + f.home, "XDG_RUNTIME_DIR=" + f.box.at ("run"), "PATH=/usr/bin",
                        "DBUS_SESSION_BUS_ADDRESS=" + bus.address };
    }

    public override Migrate.Result run (string[] argv, Bytes? input = null) {
        string[] wrapped = { "env", "-i" };
        foreach (unowned string value in environment) {
            wrapped += value;
        }
        foreach (unowned string value in argv) {
            wrapped += value;
        }
        return base.run (wrapped, input);
    }
}

void test_settings () {
    if (Environment.find_program_in_path ("dconf") == null) {
        Test.skip ("needs dconf");
        return;
    }

    var f = new Fixture ();
    var bus = new Bus (f);
    var runner = new HomeRunner (f, bus);
    string[,] settings = {
        { "/com/oculusdesktop/terminal/font", "'Mono 11'" },
        { "/com/oculusdesktop/web/homepage", "'old'" },
        { "/org/orbylis/web/homepage", "'already chosen'" },
        { "/io/elementary/desktop/quick-settings/show-a11y", "true" },
        { "/io/elementary/dock/launchers", "['com.oculusdesktop.web.desktop']" },
        { "/org/gnome/desktop/wm/custom-command", "'oculus-dev shell'" },
        { "/com/oculusdesktop/notifications/applications/a/bubbles", "false" },
        { "/io/elementary/notifications/applications/a/bubbles", "true" }
    };
    for (int i = 0; i < settings.length[0]; i++) {
        assert_cmpint (runner.run ({ "dconf", "write", settings[i, 0], settings[i, 1] }).status, CompareOperator.EQ, 0);
    }

    var person = f.person (runner);
    try {
        person.dconf ();
        person.dconf ();
    } catch (Error e) {
        error ("%s", e.message);
    }

    string[,] expected = {
        { "/org/orbylis/terminal/font", "'Mono 11'" },
        { "/com/oculusdesktop/terminal/font", "'Mono 11'" },
        { "/org/orbylis/web/homepage", "'already chosen'" },
        { "/org/orbylis/desktop/quick-settings/show-a11y", "true" },
        { "/org/orbylis/dock/launchers", "['org.orbylis.web.desktop']" },
        { "/org/gnome/desktop/wm/custom-command", "'orbylis-dev shell'" },
        { "/org/orbylis/notifications/applications/a/bubbles", "false" }
    };
    for (int i = 0; i < expected.length[0]; i++) {
        assert_cmpstr (runner.run ({ "dconf", "read", expected[i, 0] }).text ().strip (), CompareOperator.EQ,
                       expected[i, 1]);
    }
}

/* The dock follows GNOME Web to Web only when the upgrade replaces it: one installed from elsewhere stays */
void test_dock_follows_gnome_web () {
    if (Environment.find_program_in_path ("dconf") == null) {
        Test.skip ("needs dconf");
        return;
    }

    const string KEY = "/org/orbylis/dock/launchers";
    string[,] cases = {
        { "false", "['org.gnome.Epiphany.desktop']", "['org.gnome.Epiphany.desktop']" },
        { "true", "['org.gnome.Epiphany.desktop', 'a.desktop']", "['org.orbylis.web.desktop', 'a.desktop']" },
        { "true", "['org.orbylis.web.desktop', 'org.gnome.Epiphany.desktop']", "['org.orbylis.web.desktop']" }
    };
    for (int i = 0; i < cases.length[0]; i++) {
        var f = new Fixture ();
        var bus = new Bus (f);
        var runner = new HomeRunner (f, bus);
        if (cases[i, 0] == "true") {
            f.box.put ("root/var/lib/orbylis-migrate/apps.done",
                       "{\"old\" : [\"app/org.gnome.Epiphany/x86_64/stable\"]}");
        }
        runner.run ({ "dconf", "write", KEY, cases[i, 1] });
        try {
            f.person (runner).dconf ();
        } catch (Error e) {
            error ("%s", e.message);
        }
        assert_cmpstr (runner.run ({ "dconf", "read", KEY }).text ().strip (), CompareOperator.EQ, cases[i, 2]);
    }
}

void test_default_browser () {
    foreach (var replaced in new bool[] { false, true }) {
        var f = new Fixture ();
        if (replaced) {
            f.box.put ("root/var/lib/orbylis-migrate/apps.done",
                       "{\"old\" : [\"app/org.gnome.Epiphany/x86_64/stable\"]}");
        }
        f.put (".config/mimeapps.list", "[Default Applications]\ntext/html=org.gnome.Epiphany.desktop\n");
        try {
            f.person (new Migrate.Runner ()).launchers ();
        } catch (Error e) {
            error ("%s", e.message);
        }
        var wanted = replaced ? "text/html=org.orbylis.web.desktop" : "text/html=org.gnome.Epiphany.desktop";
        assert_true (wanted in f.read (".config/mimeapps.list"));
    }
}

void test_permissions () {
    if (!FileUtils.test ("/usr/libexec/xdg-permission-store", FileTest.IS_EXECUTABLE)) {
        Test.skip ("needs the permission store");
        return;
    }

    var f = new Fixture ();
    var bus = new Bus (f);
    var connection = bus.connect ();
    const string NAME = "org.freedesktop.impl.portal.PermissionStore";
    const string PATH = "/org/freedesktop/impl/portal/PermissionStore";
    f.box.folder ("home/.local/share/flatpak/db");
    try {
        string[] yes = { "yes" };
        connection.call_sync (NAME, PATH, NAME, "SetPermission",
                              new Variant ("(sbss^as)", "notifications", true, "notification",
                                           "com.oculusdesktop.web", yes), null, DBusCallFlags.NONE, 10000);
        for (int i = 0; i < 50 && !f.exists (".local/share/flatpak/db/notifications"); i++) {
            Thread.usleep (100000);
        }
        f.person (null, connection).permissions ();
        var found = connection.call_sync (NAME, PATH, NAME, "Lookup", new Variant ("(ss)", "notifications",
                                          "notification"), new VariantType ("(a{sas}v)"), DBusCallFlags.NONE, 10000);
        var granted = found.get_child_value (0).lookup_value ("org.orbylis.web", new VariantType ("as"));
        assert_nonnull (granted);
        assert_cmpstr (string.joinv (" ", granted.get_strv ()), CompareOperator.EQ, "yes");
    } catch (Error e) {
        error ("%s", e.message);
    }
}

[DBus (name = "org.freedesktop.Secret.Item")]
class SecretItem : Object {
    private HashTable<string, string> values = new HashTable<string, string> (str_hash, str_equal);

    public HashTable<string, string> attributes {
        owned get {
            var copy = new HashTable<string, string> (str_hash, str_equal);
            values.foreach ((key, value) => copy[key] = value);
            return copy;
        }
        set {
            values = value;
        }
    }

    public SecretItem (string[] pairs) {
        for (int i = 0; i < pairs.length; i += 2) {
            values[pairs[i]] = pairs[i + 1];
        }
    }

    [DBus (visible = false)]
    public string? attribute (string name) {
        return values[name];
    }
}

[DBus (name = "org.freedesktop.Secret.Service")]
class SecretService : Object {
    private HashTable<string, SecretItem> items;
    private bool locked;

    public SecretService (HashTable<string, SecretItem> items, bool locked) {
        this.items = items;
        this.locked = locked;
    }

    public void search_items (HashTable<string, string> wanted, out ObjectPath[] unlocked,
                              out ObjectPath[] shut) throws Error {
        ObjectPath[] found = {};
        items.foreach ((path, item) => {
            if (item.attribute ("xdg:schema") == wanted["xdg:schema"]) {
                found += new ObjectPath (path);
            }
        });
        unlocked = (owned) found;
        ObjectPath[] held = {};
        if (locked) {
            held += new ObjectPath ("/item/locked");
        }
        shut = (owned) held;
    }
}

/* A secret service with a passkey and a saved password, on a thread of its own so that sync calls are answered */
class FakeSecrets {
    public HashTable<string, SecretItem> items = new HashTable<string, SecretItem> (str_hash, str_equal);
    private MainLoop loop;
    private Thread<bool> thread;

    public FakeSecrets (Bus bus, bool locked = false) {
        items["/item/a"] = new SecretItem ({ "xdg:schema", "com.oculusdesktop.Passkey", "rp-id", "example.com" });
        items["/item/b"] = new SecretItem ({ "xdg:schema", "org.epiphany.FormPassword", "username_field",
                                             "org.gnome.Epiphany.HTTPAuthCredentials.Username" });
        var context = new MainContext ();
        loop = new MainLoop (context);
        var ready = new AsyncQueue<string> ();
        thread = new Thread<bool> ("secrets", () => {
            context.push_thread_default ();
            try {
                var connection = bus.connect ();
                connection.register_object ("/org/freedesktop/secrets", new SecretService (items, locked));
                items.foreach ((path, item) => {
                    try {
                        connection.register_object (path, item);
                    } catch (IOError e) {
                        error ("%s", e.message);
                    }
                });
                connection.call_sync ("org.freedesktop.DBus", "/org/freedesktop/DBus", "org.freedesktop.DBus",
                                      "RequestName", new Variant ("(su)", "org.freedesktop.secrets", 0), null,
                                      DBusCallFlags.NONE, -1);
                ready.push ("ready");
                loop.run ();
                connection.close_sync ();
            } catch (Error e) {
                error ("%s", e.message);
            }
            context.pop_thread_default ();
            return true;
        });
        ready.pop ();
    }

    public void stop () {
        loop.quit ();
        thread.join ();
    }
}

void test_keyring () {
    var f = new Fixture ();
    var bus = new Bus (f);
    var secrets = new FakeSecrets (bus);
    try {
        f.person (null, bus.connect ()).secrets ();
    } catch (Error e) {
        error ("%s", e.message);
    }
    secrets.stop ();
    assert_cmpstr (secrets.items["/item/a"].attribute ("xdg:schema"), CompareOperator.EQ, "org.orbylis.Passkey");
    assert_cmpstr (secrets.items["/item/b"].attribute ("username_field"), CompareOperator.EQ,
                   "org.orbylis.web.HTTPAuthCredentials.Username");
}

void test_locked_keyring () {
    var f = new Fixture ();
    var bus = new Bus (f);
    var secrets = new FakeSecrets (bus, true);
    foreach (unowned string step in new string[] { "folders", "launchers", "ssh", "own_files", "dconf",
                                                   "permissions" }) {
        f.put (".local/state/orbylis-migrate/%s.done".printf (step));
    }
    assert_cmpint (f.person (null, bus.connect ()).migrate (), CompareOperator.EQ, 1);
    secrets.stop ();
    assert_false (f.exists (".local/state/orbylis-migrate/secrets.done"));
}

public static int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/user/folders", test_folders);
    Test.add_func ("/user/launchers-and-keys", test_launchers_and_keys);
    Test.add_func ("/user/settings", test_settings);
    Test.add_func ("/user/dock-gnome-web", test_dock_follows_gnome_web);
    Test.add_func ("/user/default-browser", test_default_browser);
    Test.add_func ("/user/permissions", test_permissions);
    Test.add_func ("/user/keyring", test_keyring);
    Test.add_func ("/user/locked-keyring", test_locked_keyring);
    return Test.run ();
}
