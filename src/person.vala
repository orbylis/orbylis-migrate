/* orbylis-keep-file
 *
 * Moves one person's settings and files while the login screen waits, before their desktop starts (ADR 0059).
 *
 * pam_orbylis_migrate hands over the user name and, when one was typed, the password. What the login screen is told:
 * "skip", "state NAME", "progress N TOTAL", "ask password", "done" or "failed MESSAGE". The work runs as the person,
 * on a message bus of its own, with their keyring opened. */

[CCode (cheader_filename = "grp.h")]
extern int initgroups (string user, Posix.gid_t group);

public class Migrate.Person : Object {
    private const string CREDENTIAL = "oo7.keyring-encryption-password";

    public class Account {
        public string name;
        public uint uid;
        public uint gid;
        public string home;

        public Account (string name, uint uid, uint gid, string home) {
            this.name = name;
            this.uid = uid;
            this.gid = gid;
            this.home = home;
        }

        public static Account? find (string name) {
            unowned var entry = Posix.getpwnam (name);
            return entry == null ? null : new Account (name, (uint) entry.pw_uid, (uint) entry.pw_gid, entry.pw_dir);
        }
    }

    public signal void said (string line);
    /* Asked when the keyring needs a password that was not typed; null or "" goes on without the keyring */
    public delegate string? Ask ();

    public string state = "/var/lib/orbylis-migrate";
    public string helper = "/usr/libexec/orbylis-migrate-user";
    public string keyring_daemon = "/usr/libexec/oo7-daemon";
    public string systemd_creds = "systemd-creds";
    public string systemctl = "systemctl";

    private Account account;
    private string password;
    private string runtime;
    private unowned Ask? ask;

    public Person (Account account, string password, string runtime = "/run/orbylis-migrate", Ask? ask = null) {
        this.account = account;
        this.password = password;
        this.runtime = Path.build_filename (runtime, account.uid.to_string ());
        this.ask = ask;
    }

    private void say (string line) {
        said (line);
    }

    private string[] environment (string[] extra = {}) {
        string[] values = {
            "HOME=" + account.home, "USER=" + account.name, "LOGNAME=" + account.name, "PATH=/usr/bin:/bin",
            "LANG=" + (Environment.get_variable ("LANG") ?? "C.UTF-8"), "XDG_RUNTIME_DIR=" + runtime
        };
        foreach (unowned string value in extra) {
            values += value;
        }

        return values;
    }

    /* A program that runs as the person, with only the environment above */
    private Subprocess as_person (string[] argv, SubprocessFlags flags, string[] extra = {}) throws Error {
        var launcher = new SubprocessLauncher (flags);
        launcher.set_environ (environment (extra));
        launcher.set_cwd ("/");
        if (Posix.geteuid () == 0) {
            var name = account.name;
            var uid = (Posix.uid_t) account.uid;
            var gid = (Posix.gid_t) account.gid;
            launcher.set_child_setup (() => {
                if (initgroups (name, gid) != 0 || Posix.setgid (gid) != 0 || Posix.setuid (uid) != 0) {
                    Posix._exit (126);
                }
            });
        }

        return launcher.spawnv (argv);
    }

    private bool succeeds (string[] argv, string[] extra = {}) {
        try {
            var process = as_person (argv, SubprocessFlags.STDOUT_SILENCE | SubprocessFlags.STDERR_SILENCE, extra);
            process.wait ();
            return process.get_successful ();
        } catch (Error e) {
            warning ("%s: %s", argv[0], e.message);
            return false;
        }
    }

    private string home (string relative) {
        return Path.build_filename (account.home, relative);
    }

    /* Only a computer that was upgraded has anything to move, and each person is moved once */
    public bool needed () {
        if (account.uid < 1000 || account.uid == 65534 || !FileUtils.test (account.home, FileTest.IS_DIR)
            || !FileUtils.test (Path.build_filename (state, "from-oculus"), FileTest.EXISTS)) {
            return false;
        }

        return !succeeds ({ "test", "-e", home (".local/state/orbylis-migrate/complete") });
    }

    /* What opens the login keyring: the key sealed to the TPM (from_tpm), else the password. null without a keyring. */
    public Bytes? secret (out bool from_tpm) throws Error {
        from_tpm = false;
        if (!succeeds ({ "test", "-e", home (".local/share/keyrings/v1/login.keyring") })
            && !succeeds ({ "test", "-e", home (".local/share/keyrings/login.keyring") })) {
            return null;
        }

        var reading = as_person ({ "cat", home (".config/credstore.encrypted/" + CREDENTIAL) },
                                 SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_SILENCE);
        Bytes? sealed;
        reading.communicate (null, null, out sealed, null);
        if (reading.get_successful () && sealed != null && sealed.get_size () > 0) {
            var opening = new Subprocess.newv (
                { systemd_creds, "decrypt", "--uid=" + account.name, "--name=" + CREDENTIAL, "-", "-" },
                SubprocessFlags.STDIN_PIPE | SubprocessFlags.STDOUT_PIPE);
            Bytes? key;
            opening.communicate (sealed, null, out key, null);
            if (opening.get_successful () && key != null) {
                from_tpm = true;
                return key;
            }
        }

        if (password == "" && ask != null) {
            password = ask () ?? "";
        }

        return password == "" ? null : new Bytes (password.data);
    }

    private void give (string path) throws Error {
        if (Posix.geteuid () == 0 && Posix.chown (path, account.uid, account.gid) != 0) {
            throw new Failure.FAILED ("could not give %s to %s", path, account.name);
        }
    }

    private void remove_tree (string path) {
        if (Files.is_folder (path)) {
            var list1 = Files.children (path);
            foreach (unowned string name in list1.data) {
                remove_tree (Path.build_filename (path, name));
            }
        }
        FileUtils.remove (path);
    }

    private void make_runtime () throws Error {
        remove_tree (runtime);
        var parent = Path.get_dirname (runtime);
        DirUtils.create_with_parents (parent, 0711);
        FileUtils.chmod (parent, 0711);
        if (DirUtils.create (runtime, 0700) != 0) {
            throw new Failure.FAILED ("%s: %s", runtime, strerror (errno));
        }
        give (runtime);
    }

    private Subprocess start_bus (string address) throws Error {
        var bus = as_person ({ "dbus-daemon", "--session", "--nofork", "--nopidfile", "--address=" + address,
                               "--print-address" }, SubprocessFlags.STDOUT_PIPE);
        var printed = new DataInputStream (bus.get_stdout_pipe ());
        if (printed.read_line () == null) {
            throw new Failure.FAILED ("the message bus did not start");
        }

        return bus;
    }

    private Subprocess start_keyring (string address, Bytes secret, bool from_tpm) throws Error {
        string[] extra = { "DBUS_SESSION_BUS_ADDRESS=" + address };
        string[] argv = { keyring_daemon };
        if (from_tpm) {
            var folder = Path.build_filename (runtime, "credentials");
            DirUtils.create (folder, 0700);
            var file = Path.build_filename (folder, CREDENTIAL);
            FileUtils.set_data (file, secret.get_data ());
            FileUtils.chmod (file, 0600);
            give (folder);
            give (file);
            extra += "CREDENTIALS_DIRECTORY=" + folder;
        } else {
            argv += "--login";
        }

        var daemon = as_person (argv, from_tpm ? SubprocessFlags.NONE : SubprocessFlags.STDIN_PIPE, extra);
        if (!from_tpm) {
            var input = daemon.get_stdin_pipe ();
            input.write_all (secret.get_data (), null);
            input.close ();
        }
        for (int i = 0; i < 200; i++) {
            if (succeeds ({ "busctl", "--user", "status", "org.freedesktop.secrets" }, extra)
                || daemon.get_identifier () == null) {
                break;
            }
            Thread.usleep (100000);
        }

        return daemon;
    }

    private void stop (Subprocess process) {
        process.send_signal (Posix.Signal.TERM);
        var waiting = new Cancellable ();
        var context = new MainContext ();
        context.push_thread_default ();
        var loop = new MainLoop (context);
        var timeout = new TimeoutSource.seconds (20);
        timeout.set_callback (() => {
            waiting.cancel ();
            return Source.REMOVE;
        });
        timeout.attach (context);
        process.wait_async.begin (waiting, (object, result) => {
            try {
                process.wait_async.end (result);
            } catch (Error e) {
                process.force_exit ();
            }
            loop.quit ();
        });
        loop.run ();
        timeout.destroy ();
        context.pop_thread_default ();
    }

    /* Runs the steps as the person, passing on how far they are. Returns whether all of them worked. */
    private bool move () throws Error {
        Subprocess? bus = null;
        Subprocess? daemon = null;
        try {
            make_runtime ();
            var address = "unix:path=" + Path.build_filename (runtime, "bus");
            bus = start_bus (address);
            bool from_tpm;
            var key = secret (out from_tpm);
            if (key != null) {
                daemon = start_keyring (address, key, from_tpm);
            }

            var moving = as_person ({ helper }, SubprocessFlags.STDOUT_PIPE, { "DBUS_SESSION_BUS_ADDRESS=" + address });
            var printed = new DataInputStream (moving.get_stdout_pipe ());
            string? line;
            while ((line = printed.read_line ()) != null) {
                if (line.has_prefix ("progress ")) {
                    say (line);
                }
            }
            moving.wait ();
            return moving.get_successful ();
        } finally {
            // What the bus started on demand goes with it
            if (daemon != null) {
                stop (daemon);
            }
            if (bus != null) {
                stop (bus);
            }
            remove_tree (runtime);
        }
    }

    private void note (string name, bool present) {
        var stamp = home (".local/state/orbylis-migrate/" + name);
        if (present) {
            succeeds ({ "sh", "-c", """mkdir -p "$(dirname "$1")" && : > "$1" """, "sh", stamp });
        } else {
            succeeds ({ "rm", "-f", stamp });
        }
    }

    public int serve () {
        if (!needed ()) {
            say ("skip");
            return 0;
        }
        say ("state starting");
        var moved = false;
        try {
            moved = move ();
        } catch (Error e) {
            printerr ("orbylis-migrate-person: %s\n", e.message);
        }

        // The notice after sign-in reads this; the steps not yet done run again next time
        note ("failed", !moved);
        if (!moved) {
            say ("failed Some of your settings could not be moved");
            return 1;
        }
        note ("complete", true);
        try {
            FileUtils.set_contents (Path.build_filename (state, "signed-in"), "");
            var start = new Subprocess.newv ({ systemctl, "start", "--no-block", "orbylis-migrate-cleanup.service" },
                                             SubprocessFlags.NONE);
            // Waited for: when this service ends, whatever it started and left running is killed with it
            start.wait_check ();
        } catch (Error e) {
            warning ("%s", e.message);
        }
        say ("done");
        return 0;
    }
}
