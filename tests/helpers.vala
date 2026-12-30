/* orbylis-keep-file */

/* A folder of the test's own, removed afterwards */
public class Sandbox : Object {
    public string root;

    public Sandbox () {
        try {
            root = DirUtils.make_tmp ("orbylis-migrate-XXXXXX");
        } catch (FileError e) {
            error ("%s", e.message);
        }
    }

    public string at (string path) {
        return Path.build_filename (root, path);
    }

    public string put (string path, string text = "", int mode = 0644) {
        var full = at (path);
        try {
            DirUtils.create_with_parents (Path.get_dirname (full), 0700);
            FileUtils.set_contents (full, text);
        } catch (FileError e) {
            error ("%s", e.message);
        }
        FileUtils.chmod (full, mode);
        return full;
    }

    public void folder (string path) {
        DirUtils.create_with_parents (at (path), 0700);
    }

    public string read (string path) {
        try {
            string text;
            FileUtils.get_contents (at (path), out text);
            return text;
        } catch (FileError e) {
            error ("%s", e.message);
        }
    }

    public bool exists (string path) {
        return Migrate.Files.exists (at (path));
    }

    public string link (string path) {
        try {
            return FileUtils.read_link (at (path));
        } catch (FileError e) {
            error ("%s", e.message);
        }
    }

    public void remove () {
        try {
            new Subprocess.newv ({ "rm", "-rf", "--", root }, SubprocessFlags.NONE).wait_check ();
        } catch (Error e) {
            warning ("%s", e.message);
        }
    }
}

/* Records what it is asked to run, and answers as told */
public class FakeRunner : Migrate.Runner {
    public delegate Migrate.Result Answer (string[] argv);

    public GenericArray<string> commands = new GenericArray<string> ();
    private Answer? answer;

    public FakeRunner (owned Answer? answer = null) {
        this.answer = (owned) answer;
    }

    public override Migrate.Result run (string[] argv, Bytes? input = null) {
        commands.add (string.joinv (" ", argv));
        return answer != null ? answer (argv) : new Migrate.Result ();
    }

    public string all () {
        return string.joinv ("\n", commands.data);
    }
}

public string joined (GenericArray<string> lines) {
    return string.joinv ("\n", lines.data);
}
