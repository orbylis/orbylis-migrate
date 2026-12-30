/* orbylis-keep-file
 *
 * Moving and rewriting files, the same way for the system and for a home folder. */

namespace Migrate {
    public delegate string Change (string text);
    public delegate void Log (string message);

    public errordomain Failure {
        FAILED
    }
}

namespace Migrate.Files {
    public const int64 LIMIT = 4 * 1024 * 1024;

    /* Tests stand in for the kernel refusing to rename a folder */
    public delegate int RenameFunc (string old_path, string new_path);
    public unowned RenameFunc? rename_for_test = null;

    public bool exists (string path) {
        Posix.Stat info;
        return Posix.lstat (path, out info) == 0;
    }

    public bool is_link (string path) {
        return FileUtils.test (path, FileTest.IS_SYMLINK);
    }

    public bool is_folder (string path) {
        return !is_link (path) && FileUtils.test (path, FileTest.IS_DIR);
    }

    /* The names in a folder, sorted; none when it cannot be read */
    public GenericArray<string> children (string folder) {
        var names = new GenericArray<string> ();
        try {
            var dir = Dir.open (folder);
            unowned string? name;
            while ((name = dir.read_name ()) != null) {
                names.add (name);
            }
        } catch (FileError e) {
            if (!(e is FileError.NOENT)) {
                warning ("%s", e.message);
            }
        }

        names.sort (strcmp);
        return names;
    }

    private void walk (string folder, bool folders_too, GenericArray<string> found) {
        var list1 = children (folder);
        foreach (unowned string name in list1.data) {
            var path = Path.build_filename (folder, name);
            if (is_folder (path)) {
                if (folders_too) {
                    found.add (path);
                }
                walk (path, folders_too, found);
            } else {
                found.add (path);
            }
        }
    }

    /* Every file below folder, not following links to folders */
    public GenericArray<string> files_below (string folder) {
        var found = new GenericArray<string> ();
        walk (folder, false, found);
        return found;
    }

    /* Every file and folder below folder, the deepest first, so that a folder is renamed after what is in it */
    public GenericArray<string> entries_below (string folder) {
        var found = new GenericArray<string> ();
        walk (folder, true, found);
        found.sort ((a, b) => b.length - a.length);
        return found;
    }

    /* The text of a small regular file, or null for anything else */
    public string? read_text (string path) {
        Posix.Stat info;
        if (Posix.lstat (path, out info) != 0 || !Posix.S_ISREG (info.st_mode) || info.st_size > LIMIT) {
            return null;
        }

        try {
            uint8[] data;
            FileUtils.get_data (path, out data);
            if (Posix.memchr (data, 0, data.length) != null) {
                return null;
            }

            var text = ((string) data).substring (0, data.length);
            return text.validate () ? text : null;
        } catch (FileError e) {
            return null;
        }
    }

    /* Replaces the file in one step, keeping its owner and mode */
    public void write_text (string path, string text) throws Error {
        Posix.Stat info;
        var known = Posix.stat (path, out info) == 0;
        var temporary = path + ".orbylis-new";
        FileUtils.set_contents (temporary, text);
        if (known) {
            FileUtils.chmod (temporary, (int) (info.st_mode & 07777));
            if (Posix.geteuid () == 0 && Posix.chown (temporary, info.st_uid, info.st_gid) != 0) {
                throw new Failure.FAILED ("could not give %s to its owner", path);
            }
        }

        if (FileUtils.rename (temporary, path) != 0) {
            throw new Failure.FAILED ("could not replace %s: %s", path, strerror (errno));
        }
    }

    public bool rewrite (string path, Change change) throws Error {
        var text = read_text (path);
        if (text != null) {
            var result = change (text);
            if (result != text) {
                write_text (path, result);
                return true;
            }
        }

        return false;
    }

    /* rename (), falling back to a copy for a folder the kernel will not rename (one still in a lower layer) */
    private void rename (string old_path, string new_path) throws Error {
        var code = rename_for_test != null ? rename_for_test (old_path, new_path) : FileUtils.rename (old_path, new_path);
        if (code == 0) {
            return;
        }

        if (errno != Posix.EXDEV) {
            throw new Failure.FAILED ("%s", strerror (errno));
        }

        // cp keeps owners, links and security labels
        run_checked ({ "cp", "-a", "--", old_path, new_path });
        run_checked ({ "rm", "-rf", "--", old_path });
    }

    private void run_checked (string[] argv) throws Error {
        new Subprocess.newv (argv, SubprocessFlags.NONE).wait_check ();
    }

    /* Renames old_path to new_path, leaving a link behind so a rolled-back system still finds it. Returns whether it
     * moved; a move that failed is logged with a message starting "could not move". */
    public bool move (string old_path, string new_path, bool link, Log log) {
        if (is_link (old_path) || !FileUtils.test (old_path, FileTest.EXISTS) || old_path == new_path) {
            return false;
        }

        if (exists (new_path)) {
            if (is_folder (new_path) && children (new_path).length == 0) {
                DirUtils.remove (new_path);
            } else {
                log ("both exist, left alone: %s and %s".printf (old_path, new_path));
                return false;
            }
        }

        try {
            rename (old_path, new_path);
        } catch (Error e) {
            log ("could not move %s: %s".printf (old_path, e.message));
            return false;
        }

        if (link && FileUtils.symlink (Path.get_basename (new_path), old_path) != 0) {
            log ("could not link %s".printf (old_path));
        }

        return true;
    }

    /* Renames each entry of folder that carries an old name. Returns the new paths. */
    public GenericArray<string> rename_children (string folder, bool link, Log log) {
        var moved = new GenericArray<string> ();
        if (FileUtils.test (folder, FileTest.IS_DIR)) {
            var list2 = children (folder);
            foreach (unowned string name in list2.data) {
                var renamed = Names.filename (name);
                var target = Path.build_filename (folder, renamed);
                if (renamed != name && move (Path.build_filename (folder, name), target, link, log)) {
                    moved.add (target);
                }
            }
        }

        return moved;
    }
}
