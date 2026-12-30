/* orbylis-keep-file: /usr/libexec/orbylis-migrate-system [--accounts] [--root DIR] */
int main (string[] args) {
    var root = "/";
    var only_accounts = false;
    for (int i = 1; i < args.length; i++) {
        if (args[i] == "--accounts") {
            only_accounts = true;
        } else if (args[i] == "--root" && i + 1 < args.length) {
            root = args[++i];
        }
    }
    var migration = new Migrate.System (root);
    migration.logged.connect ((message) => printerr ("orbylis-migrate: %s\n", message));
    return only_accounts ? migration.migrate_accounts () : migration.migrate ();
}
