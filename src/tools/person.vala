/* orbylis-keep-file: /usr/libexec/orbylis-migrate-person, one connection of orbylis-migrate.socket
 *
 * The socket is stdin and stdout: the user name and password come in, what the login screen is told goes out. */

// A byte at a time: nothing past the line may be taken from the socket
[CCode (cheader_filename = "sys/file.h", cname = "flock")]
extern int file_lock (int fd, int operation);
[CCode (cheader_filename = "sys/file.h", cname = "LOCK_EX")]
extern const int LOCK_EXCLUSIVE;

string read_line () {
    var line = new StringBuilder ();
    char c = 0;
    while (Posix.read (0, &c, 1) == 1 && c != '\n') {
        line.append_c (c);
    }

    return line.str;
}

void say (string line) {
    var text = line + "\n";
    // If the login screen went away this fails, and the work carries on
    Posix.write (1, text, text.length);
}

int main (string[] args) {
    Process.signal (ProcessSignal.PIPE, (s) => {});
    var name = read_line ();
    var password = read_line ();

    var account = Migrate.Person.Account.find (name);
    if (account == null) {
        say ("skip");
        return 0;
    }

    DirUtils.create_with_parents ("/run/orbylis-migrate", 0711);
    // A second sign-in of the same person waits for the first
    var lock_fd = Posix.open ("/run/orbylis-migrate/%u.lock".printf (account.uid), Posix.O_CREAT | Posix.O_RDWR, 0600);
    if (lock_fd >= 0) {
        file_lock (lock_fd, LOCK_EXCLUSIVE);
    }

    Migrate.Person.Ask ask = () => {
        say ("ask password");
        return read_line ();
    };
    var person = new Migrate.Person (account, password, "/run/orbylis-migrate", ask);
    person.said.connect (say);
    return person.serve ();
}
