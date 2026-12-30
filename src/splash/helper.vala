/* orbylis-keep-file
 *
 * The root half of the upgrade, run through polkit, and what it says while it works. */

public class Splash.Helper : Object {
    public signal void state (string name);
    public signal void progress (double fraction);
    /* code is "space", "encrypting", "download" or "failed" */
    public signal void failed (string code, string detail);
    public signal void done ();

    private string[] command;

    public Helper (string[] command = { "pkexec", "/usr/libexec/orbylis-upgrade-helper" }) {
        this.command = command;
    }

    public virtual async void run (string name) {
        var argv = new GenericArray<string?> ();
        foreach (unowned string part in command) {
            argv.add (part);
        }
        argv.add (name);
        argv.add (null);

        var finished = false;
        try {
            var process = new Subprocess.newv ((string[]) argv.data, SubprocessFlags.STDOUT_PIPE);
            var output = new DataInputStream (process.get_stdout_pipe ());
            string? line;
            while ((line = yield output.read_line_utf8_async ()) != null) {
                finished = said (line) || finished;
            }
            yield process.wait_async ();
        } catch (Error e) {
            warning ("orbylis-upgrade-helper %s: %s", name, e.message);
        }

        // It stopped without saying how it ended
        if (!finished) {
            failed ("failed", "");
        }
    }

    /* Whether this line ends the work */
    protected bool said (string line) {
        var words = line.split (" ", 3);
        switch (words[0]) {
            case "state":
                state (words[1]);
                break;
            case "progress":
                progress (int.parse (words[1]) / 100.0);
                break;
            case "error":
                failed (words[1], words.length > 2 ? words[2] : "");
                return true;
            case "done":
                done ();
                return true;
        }

        return false;
    }
}
