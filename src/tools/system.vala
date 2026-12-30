/* orbylis-keep-file: /usr/libexec/orbylis-migrate-system [--root DIR] */
int main (string[] args) {
    var root = args.length == 3 && args[1] == "--root" ? args[2] : "/";
    var migration = new Migrate.System (root);
    migration.logged.connect ((message) => printerr ("orbylis-migrate: %s\n", message));
    return migration.migrate ();
}
