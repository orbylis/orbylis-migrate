/* orbylis-keep-file: /usr/libexec/orbylis-upgrade-helper, what the upgrade screen runs */
int main (string[] args) {
    var upgrade = new Migrate.Upgrade ();
    upgrade.configure ();
    upgrade.said.connect ((line) => {
        stdout.printf ("%s\n", line);
        stdout.flush ();
    });
    return upgrade.command (args.length == 2 ? args[1] : "");
}
