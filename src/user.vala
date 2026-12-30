/* orbylis-keep-file
 *
 * The part that runs as each person while the login screen waits, before their desktop starts (see person.vala). */

public class Migrate.User : Object {
    // Our keyring item types, and the browser's saved logins (whose field names changed)
    private const string[] SECRET_SCHEMAS = {
        "com.oculusdesktop.Passkey", "com.oculusdesktop.Models.ProviderKey", "com.oculusdesktop.containers.Registry",
        "com.oculusdesktop.keyring", "org.epiphany.FormPassword"
    };
    private const string SECRETS = "org.freedesktop.secrets";
    private const string STORE = "org.freedesktop.impl.portal.PermissionStore";
    private const string STORE_PATH = "/org/freedesktop/impl/portal/PermissionStore";

    public signal void logged (string message);
    public signal void progressed (int done, int total);

    private string home;
    private string root;
    private Runner runner;
    private DBusConnection? bus;
    private string config;
    private string data;
    private string state;
    private string cache;

    public User (string? home = null, string root = "/", Runner? runner = null, DBusConnection? bus = null) {
        this.home = home ?? Environment.get_home_dir ();
        this.root = root;
        this.runner = runner ?? new Runner ();
        this.bus = bus;
        // Only our own environment names other folders; a given home is taken as it is
        config = folder (home, "XDG_CONFIG_HOME", ".config");
        data = folder (home, "XDG_DATA_HOME", ".local/share");
        state = folder (home, "XDG_STATE_HOME", ".local/state");
        cache = folder (home, "XDG_CACHE_HOME", ".cache");
    }

    private string folder (string? given, string variable, string usual) {
        unowned string? value = Environment.get_variable (variable);
        return given == null && value != null && value != "" ? value : Path.build_filename (home, usual);
    }

    private void log (string message) {
        logged (message);
    }

    private string change (string text) {
        return Names.references (text, root);
    }

    private DBusConnection session_bus () throws Error {
        if (bus == null) {
            bus = Bus.get_sync (BusType.SESSION);
        }

        return bus;
    }

    private Variant call (string name, string path, string iface, string method, Variant? parameters,
                          string reply) throws Error {
        return session_bus ().call_sync (name, path, iface, method, parameters, new VariantType (reply),
                                         DBusCallFlags.NONE, 30000);
    }

    /* Folders and files */

    public void folders () throws Error {
        foreach (unowned string top in new string[] { config, data, state }) {
            Files.rename_children (top, true, log);
        }
        Files.rename_children (cache, false, log);

        var sandboxes = Path.build_filename (home, ".var/app");
        Files.rename_children (sandboxes, true, log);
        var list1 = Files.children (sandboxes);
        foreach (unowned string app in list1.data) {
            var top = Path.build_filename (sandboxes, app);
            if (!Files.is_link (top)) {
                foreach (unowned string inner in new string[] { "config", "data", ".local/state", "cache" }) {
                    Files.rename_children (Path.build_filename (top, inner), inner != "cache", log);
                }
            }
        }
    }

    /* Files that name apps and programs: launchers, autostart, defaults, overrides, units, key setup */
    public void launchers () throws Error {
        string[] folders = {};
        foreach (unowned string name in new string[] { "autostart", "systemd/user", "environment.d", "plank" }) {
            folders += Path.build_filename (config, name);
        }
        foreach (unowned string name in new string[] { "applications", "xdg-desktop-portal", "icons",
                                                       "flatpak/overrides", "dbus-1/services" }) {
            folders += Path.build_filename (data, name);
        }

        foreach (unowned string top in folders) {
            var list2 = Files.entries_below (top);
            foreach (unowned string old_path in list2.data) {
                var target = Path.build_filename (Path.get_dirname (old_path),
                                                  Names.filename (Path.get_basename (old_path)));
                if (target == old_path || Files.exists (target)) {
                    continue;
                }
                if (Files.is_link (old_path)) {
                    if (FileUtils.symlink (change (FileUtils.read_link (old_path)), target) == 0) {
                        FileUtils.unlink (old_path);
                    }
                } else {
                    FileUtils.rename (old_path, target);
                }
            }
            var list3 = Files.files_below (top);
            foreach (unowned string file in list3.data) {
                Files.rewrite (file, change);
            }
        }

        // Defaults naming GNOME Web follow it to Web: nothing else moves them, its login script no longer runs
        var gnome_web = Apps.replaces_gnome_web (root);
        foreach (unowned string file in new string[] { Path.build_filename (config, "mimeapps.list"),
                                                       Path.build_filename (config, "pantheon-mimeapps.list"),
                                                       Path.build_filename (data, "applications/mimeapps.list") }) {
            Files.rewrite (file, (text) => {
                var changed = change (text);
                return gnome_web ? changed.replace (Apps.GNOME_WEB + ".desktop", Apps.WEB + ".desktop") : changed;
            });
        }
    }

    public void ssh () throws Error {
        var folder = Path.build_filename (home, ".ssh");
        Files.rename_children (folder, true, log);
        Files.rewrite (Path.build_filename (folder, "config"), change);
        Files.rewrite (Path.build_filename (folder, "authorized_keys"), change);
    }

    /* App ids inside the settings files of our own folders */
    public void own_files () throws Error {
        foreach (unowned string top in new string[] { config, data, state }) {
            var list4 = Files.children (top);
            foreach (unowned string name in list4.data) {
                var own = Path.build_filename (top, name);
                if (!(name.has_prefix ("orbylis") || name.has_prefix ("org.orbylis.")) || Files.is_link (own)) {
                    continue;
                }
                var list5 = Files.files_below (own);
                foreach (unowned string file in list5.data) {
                    if (file.has_suffix (".json") || file.has_suffix (".ini") || file.has_suffix (".conf")
                        || file.has_suffix (".keyfile")) {
                        Files.rewrite (file, Names.identifiers);
                    }
                }
            }
        }
    }

    /* Settings */

    /* A dock or favourites list that had GNOME Web has Web in its place, once */
    private static string web_launcher (string value) {
        var old = "'%s.desktop'".printf (Apps.GNOME_WEB);
        var web = "'%s.desktop'".printf (Apps.WEB);
        if (!(web in value)) {
            return value.replace (old, web);
        }

        return value.replace (old + ", ", "").replace (", " + old, "");
    }

    /* Copies settings to their new places, without replacing any already made there. The old ones stay for a
     * rolled-back system. */
    public void dconf () throws Error {
        var dumped = runner.run ({ "dconf", "dump", "/" });
        if (!dumped.ok) {
            throw new Failure.FAILED ("dconf dump failed");
        }

        var values = new HashTable<string, string> (str_hash, str_equal);
        var keys = new GenericArray<string> ();
        var folder = "/";
        foreach (unowned string line in dumped.text ().split ("\n")) {
            if (line.has_prefix ("[") && line.has_suffix ("]")) {
                var inner = line.substring (1, line.length - 2);
                folder = inner == "/" ? "/" : "/%s/".printf (inner);
            } else if ("=" in line) {
                var pair = line.split ("=", 2);
                keys.add (folder + pair[0]);
                values[folder + pair[0]] = pair[1];
            }
        }

        // Where two old places became one, our own is the later choice, so it is written last
        keys.sort ((a, b) => {
            var first = (int) a.has_prefix ("/com/oculusdesktop/");
            var second = (int) b.has_prefix ("/com/oculusdesktop/");
            return first != second ? first - second : strcmp (a, b);
        });

        var gnome_web = Apps.replaces_gnome_web (root);
        foreach (unowned string key in keys.data) {
            var new_key = Names.identifiers (key);
            var new_value = change (values[key]);
            if (gnome_web && key.has_suffix ("/launchers")) {
                new_value = web_launcher (new_value);
            }
            if (new_key != key && values.contains (new_key)) {
                continue;
            }
            if ((new_key != key || new_value != values[key]) && !runner.run ({ "dconf", "write", new_key, new_value }).ok) {
                throw new Failure.FAILED ("dconf write failed: %s", new_key);
            }
        }
    }

    /* What the person allowed each app to do */
    public void permissions () throws Error {
        var tables = Path.build_filename (data, "flatpak/db");
        var list6 = Files.children (tables);
        foreach (unowned string table in list6.data) {
            var listed = call (STORE, STORE_PATH, STORE, "List", new Variant ("(s)", table), "(as)");
            foreach (unowned string item in listed.get_child_value (0).get_strv ()) {
                var found = call (STORE, STORE_PATH, STORE, "Lookup", new Variant ("(ss)", table, item), "(a{sas}v)");
                var new_item = Names.identifiers (item);
                var apps = found.get_child_value (0).iterator ();
                string app;
                Variant granted;
                while (apps.next ("{s@as}", out app, out granted)) {
                    var new_app = Names.identifiers (app);
                    if (new_item == item && new_app == app) {
                        continue;
                    }
                    var parameters = new Variant.tuple ({
                        new Variant.string (table), new Variant.boolean (true), new Variant.string (new_item),
                        new Variant.string (new_app), granted
                    });
                    call (STORE, STORE_PATH, STORE, "SetPermission", parameters, "()");
                }
            }
        }
    }

    private static string attribute (string value) {
        return Names.identifiers (value.replace ("org.gnome.Epiphany.HTTPAuthCredentials.",
                                                 "org.orbylis.web.HTTPAuthCredentials."));
    }

    /* Relabels keyring items. A locked keyring leaves the step to the next sign-in. */
    public void secrets () throws Error {
        foreach (unowned string schema in SECRET_SCHEMAS) {
            var wanted = new VariantBuilder (new VariantType ("a{ss}"));
            wanted.add ("{ss}", "xdg:schema", schema);
            var found = call (SECRETS, "/org/freedesktop/secrets", "org.freedesktop.Secret.Service", "SearchItems",
                              new Variant.tuple ({ wanted.end () }), "(aoao)");
            if (found.get_child_value (1).n_children () > 0) {
                throw new Failure.FAILED ("the keyring is locked");
            }

            var items = found.get_child_value (0).iterator ();
            string item;
            while (items.next ("o", out item)) {
                var read = call (SECRETS, item, "org.freedesktop.DBus.Properties", "Get",
                                 new Variant ("(ss)", "org.freedesktop.Secret.Item", "Attributes"), "(v)");
                var attributes = new VariantBuilder (new VariantType ("a{ss}"));
                var changed = false;
                var old = read.get_child_value (0).get_variant ().iterator ();
                string key, value;
                while (old.next ("{ss}", out key, out value)) {
                    var renamed = attribute (value);
                    changed = changed || renamed != value;
                    attributes.add ("{ss}", key, renamed);
                }
                if (changed) {
                    call (SECRETS, item, "org.freedesktop.DBus.Properties", "Set",
                          new Variant ("(ssv)", "org.freedesktop.Secret.Item", "Attributes", attributes.end ()), "()");
                }
            }
        }
    }

    /* Each step is marked done, so an interrupted move continues */
    public int migrate () {
        var done = Path.build_filename (state, "orbylis-migrate");
        var failed = false;
        string[] steps = { "folders", "launchers", "ssh", "own_files", "dconf", "permissions", "secrets" };
        for (int number = 0; number < steps.length; number++) {
            unowned string step = steps[number];
            progressed (number, steps.length);
            var stamp = Path.build_filename (done, step + ".done");
            if (FileUtils.test (stamp, FileTest.EXISTS)) {
                continue;
            }

            try {
                switch (step) {
                    case "folders": folders (); break;
                    case "launchers": launchers (); break;
                    case "ssh": ssh (); break;
                    case "own_files": own_files (); break;
                    case "dconf": dconf (); break;
                    case "permissions": permissions (); break;
                    case "secrets": secrets (); break;
                }
                DirUtils.create_with_parents (done, 0700);
                FileUtils.set_contents (stamp, "");
            } catch (Error e) {
                failed = true;
                log ("%s: %s".printf (step, e.message));
            }
        }

        progressed (steps.length, steps.length);
        return failed ? 1 : 0;
    }
}
