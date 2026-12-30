/* orbylis-keep-file: /usr/libexec/orbylis-upgrade-helper, what the upgrade screen runs */
int main (string[] args) {
    // pkexec gives it no session bus, and Flatpak asks for one; GLib may not start one for a process whose security
    // domain has just changed. So it runs on a bus of its own.
    if (Environment.get_variable ("DBUS_SESSION_BUS_ADDRESS") == null) {
        string[] command = { "dbus-run-session", "--", "/proc/self/exe" };
        try {
            command[2] = FileUtils.read_link ("/proc/self/exe");
        } catch (FileError e) {
            warning ("%s", e.message);
        }
        foreach (unowned string word in args[1:args.length]) {
            command += word;
        }
        Posix.execvp (command[0], command);
        warning ("no bus of its own: %s", Posix.strerror (Posix.errno));
    }

    var upgrade = new Migrate.Upgrade ();
    upgrade.configure ();
    upgrade.said.connect ((line) => {
        stdout.printf ("%s\n", line);
        stdout.flush ();
    });
    return upgrade.command (args.length == 2 ? args[1] : "");
}
