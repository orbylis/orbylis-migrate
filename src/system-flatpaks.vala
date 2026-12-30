/* orbylis-keep-file
 *
 * The real installation, through libflatpak. */

public class Migrate.SystemFlatpaks : Flatpaks {
    private Flatpak.Installation installation;
    private Runner runner;

    public SystemFlatpaks (Runner? runner = null) throws Error {
        this.runner = runner ?? new Runner ();
        installation = new Flatpak.Installation.system ();
    }

    public override string[] installed (string remote) throws Error {
        string[] refs = {};
        var list1 = installation.list_installed_refs ();
        foreach (unowned var installed_ref in list1.data) {
            if (installed_ref.get_origin () == remote) {
                refs += installed_ref.format_ref ();
            }
        }

        return refs;
    }

    private bool has_remote (string name) throws Error {
        var list2 = installation.list_remotes ();
        foreach (unowned var remote in list2.data) {
            if (remote.get_name () == name) {
                return true;
            }
        }

        return false;
    }

    private void flatpak (string[] argv) throws Error {
        var result = runner.run (argv);
        if (!result.ok) {
            throw new Failure.FAILED ("%s", result.errors.strip ());
        }
        // The command changed what the library has already read
        installation.drop_caches ();
    }

    public override void add_remote (string name, string flatpakrepo) throws Error {
        if (!has_remote (name)) {
            flatpak ({ "flatpak", "remote-add", "--system", "--if-not-exists", name, flatpakrepo });
        }
    }

    public override HashTable<string, RefSize> available (string remote) throws Error {
        installation.update_remote_sync (remote);
        var refs = new HashTable<string, RefSize> (str_hash, str_equal);
        var list3 = installation.list_remote_refs_sync (remote);
        foreach (unowned var remote_ref in list3.data) {
            refs[remote_ref.format_ref ()] = new RefSize (remote_ref.get_download_size (),
                                                          remote_ref.get_installed_size ());
        }

        return refs;
    }

    public override void disable_remote (string name) throws Error {
        if (has_remote (name)) {
            flatpak ({ "flatpak", "remote-modify", "--system", "--disable", name });
        }
    }

    public override void remove_remote (string name) throws Error {
        if (has_remote (name)) {
            installation.remove_remote (name);
        }
    }

    private void install (string[] refs, bool no_deploy, bool no_pull, Progress progress) throws Error {
        var transaction = new Flatpak.Transaction.for_installation (installation);
        transaction.set_no_interaction (true);
        transaction.set_no_deploy (no_deploy);
        transaction.set_no_pull (no_pull);
        // Flatpak holds an id from one remote: one that both have changes remote, which needs saying
        foreach (unowned string installed_ref in installed (Apps.OLD_REMOTE)) {
            if (installed_ref in refs) {
                transaction.set_reinstall (true);
                break;
            }
        }

        uint64 total = 0;
        uint64 done = 0;
        transaction.ready.connect (() => {
            foreach (unowned var operation in transaction.get_operations ()) {
                total += operation.get_download_size ();
            }
            return true;
        });
        transaction.new_operation.connect ((operation, watched) => {
            var size = operation.get_download_size ();
            watched.set_update_frequency (500);
            watched.changed.connect (() => progress (done + size * watched.get_progress () / 100, total));
        });
        transaction.operation_done.connect ((operation) => {
            done += operation.get_download_size ();
            progress (done, total);
        });

        var added = 0;
        foreach (unowned string wanted in refs) {
            try {
                transaction.add_install (Apps.NEW_REMOTE, wanted, null);
                added++;
            } catch (Flatpak.Error.ALREADY_INSTALLED e) {
                debug ("%s", e.message);
            }
        }
        if (added > 0) {
            transaction.run ();
        }
    }

    public override void download (string[] refs, Progress progress) throws Error {
        install (refs, true, false, progress);
    }

    public override void deploy (string[] refs, bool offline, Progress progress) throws Error {
        install (refs, false, offline, progress);
    }

    public override void uninstall (string[] refs) throws Error {
        foreach (var apps in new bool[] { true, false }) {
            foreach (unowned string installed_ref in refs) {
                if (installed_ref.has_prefix ("app/") != apps) {
                    continue;
                }
                try {
                    var transaction = new Flatpak.Transaction.for_installation (installation);
                    transaction.set_no_interaction (true);
                    transaction.add_uninstall (installed_ref);
                    transaction.run ();
                } catch (Error e) {
                    message ("kept %s: %s", installed_ref, e.message);
                }
            }
        }
    }
}
