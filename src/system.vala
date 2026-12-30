/* orbylis-keep-file
 *
 * The part that runs as root early in the first Orbylis boot, before systemd-sysusers and systemd-tmpfiles: otherwise
 * those would make new, empty accounts and folders next to the old ones. */

public class Migrate.System : Object {
    // Text files services keep that name apps by their id
    private const string[] STATE_SUFFIXES = { ".json", ".ini", ".conf", ".keyfile", ".list", ".txt", ".policy" };

    public signal void logged (string message);

    private string root;
    private Runner runner;
    private bool failed = false;
    private GenericArray<string> moved = new GenericArray<string> ();

    public System (string root = "/", Runner? runner = null) {
        this.root = root;
        this.runner = runner ?? new Runner ();
    }

    private string path (string relative) {
        return Path.build_filename (root, relative);
    }

    private void log (string message) {
        logged (message);
    }

    private void move_failed (string message) {
        if (message.has_prefix ("could not move")) {
            failed = true;
        }
        log (message);
    }

    private void command (string[] argv) {
        if (!runner.run (argv).ok) {
            failed = true;
            log ("failed: " + string.joinv (" ", argv));
        }
    }

    /* Renames our system users and groups in place, so they keep their numbers and therefore their files */
    public void accounts () throws Error {
        rename_accounts ("etc/group", "groupmod", "-n", false);
        rename_accounts ("etc/passwd", "usermod", "-l", true);
    }

    private void rename_accounts (string database, string tool, string flag, bool has_home) throws Error {
        if (!FileUtils.test (path (database), FileTest.EXISTS)) {
            return;
        }

        string content;
        FileUtils.get_contents (path (database), out content);
        var present = new GenericSet<string> (str_hash, str_equal);
        var entries = new GenericArray<string> ();
        foreach (unowned string line in content.split ("\n")) {
            if (line != "") {
                present.add (line.split (":", 2)[0]);
                entries.add (line);
            }
        }

        foreach (unowned string line in entries.data) {
            var fields = line.split (":");
            unowned string old_name = fields[0];
            if (!old_name.has_prefix ("oculus-")) {
                continue;
            }
            var new_name = "orbylis-" + old_name.substring ("oculus-".length);
            if (present.contains (new_name)) {
                log ("both accounts exist, left alone: %s and %s".printf (old_name, new_name));
                continue;
            }

            string[] argv = { tool };
            if (root != "/") {
                argv += "--prefix";
                argv += root;
            }
            argv += flag;
            argv += new_name;
            // The home folder is only renamed in the record here; folders () moves it
            if (has_home && fields.length > 5 && "/oculus" in fields[5]) {
                argv += "-d";
                argv += fields[5].replace ("/oculus", "/orbylis");
            }
            argv += old_name;
            command (argv);
        }
    }

    public void folders () throws Error {
        foreach (unowned string folder in new string[] { "var/lib", "var/cache", "var/log", "var/spool",
                                                         "var/lib/waydroid", "etc" }) {
            var list1 = Files.rename_children (path (folder), true, move_failed);
            foreach (unowned string target in list1.data) {
                moved.add (target);
            }
        }
    }

    /* Settings files written on this computer, under /etc. A file the old image shipped and nobody touched is already
     * gone from the new /etc. */
    public void configuration () throws Error {
        var etc = path ("etc");
        var list2 = Files.entries_below (etc);
        foreach (unowned string old_path in list2.data) {
            var relative = old_path.substring (etc.length + 1);
            var name = Path.get_basename (old_path);
            if (relative.has_prefix ("systemd") || relative.has_prefix ("authselect") || !("oculus" in name)
                || Files.is_link (old_path)) {
                continue;
            }

            var target = Path.build_filename (Path.get_dirname (old_path),
                                              name.replace ("com.oculusdesktop", "org.orbylis").replace ("oculus", "orbylis"));
            if (FileUtils.test (target, FileTest.EXISTS) && !FileUtils.test (target, FileTest.IS_DIR)) {
                log ("the new image ships its own, left alone: " + old_path);
                continue;
            }
            if (Files.move (old_path, target, false, move_failed)) {
                moved.add (target);
            }
        }

        foreach (unowned string top in moved.data) {
            if (!top.has_prefix (etc + "/")) {
                continue;
            }
            if (FileUtils.test (top, FileTest.IS_DIR)) {
                var list3 = Files.files_below (top);
                foreach (unowned string file in list3.data) {
                    Files.rewrite (file, (text) => Names.references (text, root));
                }
            } else {
                Files.rewrite (top, (text) => Names.references (text, root));
            }
        }
    }

    /* Units the person enabled or masked, and their drop-ins */
    public void units () throws Error {
        foreach (unowned string scope in new string[] { "system", "user" }) {
            var list4 = Files.entries_below (path ("etc/systemd/" + scope));
            foreach (unowned string old_path in list4.data) {
                var name = Path.get_basename (old_path);
                if (!("oculus" in name)) {
                    continue;
                }
                var renamed = Names.identifiers (name).replace ("oculus", "orbylis");
                var target = Path.build_filename (Path.get_dirname (old_path), renamed);
                if (Files.exists (target)) {
                    continue;
                }
                if (!Files.is_link (old_path)) {
                    FileUtils.rename (old_path, target);
                    continue;
                }

                var link = FileUtils.read_link (old_path);
                if (link != "/dev/null") {
                    var unit = "usr/lib/systemd/%s/%s".printf (scope, renamed);
                    if (!Names.path_exists (root, unit)) {
                        continue;
                    }
                    link = "/" + unit;
                }
                if (FileUtils.symlink (link, target) == 0) {
                    FileUtils.unlink (old_path);
                }
            }
        }
    }

    public void authselect () throws Error {
        var configured = path ("etc/authselect/authselect.conf");
        if (!FileUtils.test (configured, FileTest.EXISTS)) {
            return;
        }

        string content;
        FileUtils.get_contents (configured, out content);
        string[] words = {};
        foreach (unowned string word in content.split_set (" \t\n")) {
            if (word != "") {
                words += word;
            }
        }

        if (words.length > 0 && words[0] == "custom/oculus" && Names.path_exists (root, "etc/authselect/custom/orbylis")) {
            string[] argv = { "authselect", "select", "custom/orbylis" };
            for (int i = 1; i < words.length; i++) {
                argv += words[i];
            }
            argv += "--force";
            command (argv);
        }
    }

    public void account_records () throws Error {
        var list5 = Files.files_below (path ("var/lib/AccountsService/users"));
        foreach (unowned string file in list5.data) {
            Files.rewrite (file, (text) => Names.references (text, root));
        }
    }

    /* App ids recorded by our services (grants, allow lists). Databases are reported, not edited. */
    public void state () throws Error {
        var folder = path ("var/lib");
        var list6 = Files.children (folder);
        foreach (unowned string name in list6.data) {
            var top = Path.build_filename (folder, name);
            // Not our own: the upgrade's app plan names the old ids on purpose
            if (!name.has_prefix ("orbylis") || name == "orbylis-migrate" || Files.is_link (top)) {
                continue;
            }

            var list7 = Files.files_below (top);
            foreach (unowned string found in list7.data) {
                var file = found;
                var target = Path.build_filename (Path.get_dirname (file), Names.identifiers (Path.get_basename (file)));
                if (target != file && Files.move (file, target, false, log)) {
                    file = target;
                }

                var base_name = Path.get_basename (file);
                var text = !("." in base_name);
                foreach (unowned string suffix in STATE_SUFFIXES) {
                    text = text || base_name.has_suffix (suffix);
                }
                if (text) {
                    Files.rewrite (file, Names.identifiers);
                } else if (contains_old_id (file)) {
                    log ("still names old app ids: " + file);
                }
            }
        }
    }

    private bool contains_old_id (string file) {
        Posix.Stat info;
        if (Posix.lstat (file, out info) != 0 || !Posix.S_ISREG (info.st_mode) || info.st_size > Files.LIMIT) {
            return false;
        }

        try {
            uint8[] data;
            FileUtils.get_data (file, out data);
            unowned uint8[] needle = "com.oculusdesktop.".data;
            for (int i = 0; i + needle.length <= data.length; i++) {
                if (Posix.memcmp (&data[i], needle, needle.length) == 0) {
                    return true;
                }
            }
        } catch (FileError e) {
            log (e.message);
        }

        return false;
    }

    public void relabel () throws Error {
        if (moved.length > 0 && Names.path_exists (root, "usr/sbin/restorecon")) {
            string[] argv = { "restorecon", "-RF" };
            foreach (unowned string target in moved.data) {
                argv += target;
            }
            command (argv);
        }
    }

    /* An upgraded computer, not a new installation: there are people's settings to move */
    private bool from_oculus () {
        return Files.is_folder (path ("var/lib/oculus")) || Files.is_folder (path ("var/lib/oculus-services"))
               || Files.exists (path ("var/lib/flatpak/repo/oculus.trustedkeys.gpg"));
    }

    /* The renaming of the accounts alone: it has to happen before systemd-sysusers, which runs before any disk is
     * mounted, and needs only /etc. migrate () does the rest once the disks are there. */
    public int migrate_accounts () {
        try {
            if (!FileUtils.test (path ("etc/orbylis-migrate/system.done"), FileTest.EXISTS)) {
                accounts ();
            }
        } catch (Error e) {
            failed = true;
            log ("accounts: " + e.message);
        }

        return failed ? 1 : 0;
    }

    public int migrate () {
        var stamp = path ("etc/orbylis-migrate/system.done");
        // The stamp is in /etc, which each deployment has its own copy of: after a rollback it runs again
        if (FileUtils.test (stamp, FileTest.EXISTS)) {
            return 0;
        }

        try {
            if (from_oculus ()) {
                DirUtils.create_with_parents (path ("var/lib/orbylis-migrate"), 0755);
                FileUtils.set_contents (path ("var/lib/orbylis-migrate/from-oculus"), "");
            }
        } catch (Error e) {
            failed = true;
            log (e.message);
        }

        string[] steps = { "accounts", "folders", "configuration", "units", "authselect", "account records", "state",
                           "relabel" };
        foreach (unowned string step in steps) {
            try {
                switch (step) {
                    case "accounts": accounts (); break;
                    case "folders": folders (); break;
                    case "configuration": configuration (); break;
                    case "units": units (); break;
                    case "authselect": authselect (); break;
                    case "account records": account_records (); break;
                    case "state": state (); break;
                    case "relabel": relabel (); break;
                }
            } catch (Error e) {
                failed = true;
                log ("%s: %s".printf (step, e.message));
            }
        }

        if (failed) {
            return 1;
        }

        try {
            DirUtils.create_with_parents (Path.get_dirname (stamp), 0755);
            FileUtils.set_contents (stamp, "");
        } catch (Error e) {
            log (e.message);
            return 1;
        }

        return 0;
    }
}
