/* orbylis-keep-file: /usr/libexec/orbylis-migrate-user, run as the person by orbylis-migrate-person */
int main (string[] args) {
    var person = new Migrate.User ();
    person.logged.connect ((message) => printerr ("orbylis-migrate: %s\n", message));
    person.progressed.connect ((done, total) => {
        stdout.printf ("progress %d %d\n", done, total);
        stdout.flush ();
    });
    return person.migrate ();
}
