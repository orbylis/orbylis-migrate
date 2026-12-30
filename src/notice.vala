/* orbylis-keep-file
 *
 * What a person is told once after the move from Oculus Desktop: apps that have no new version, and settings of their
 * own that did not move. */

namespace Migrate {
    public delegate void Tell (string title, string body) throws Error;

    /* The notice starts with the desktop, which may be before the service that shows it */
    public bool wait_for_name (DBusConnection bus, string name, uint seconds) {
        var loop = new MainLoop ();
        var found = false;
        var watch = Bus.watch_name_on_connection (bus, name, BusNameWatcherFlags.NONE, () => {
            found = true;
            loop.quit ();
        });
        var limit = Timeout.add_seconds (seconds, () => {
            loop.quit ();
            return Source.CONTINUE;
        });
        loop.run ();
        Source.remove (limit);
        Bus.unwatch_name (watch);
        return found;
    }

    public class Notice {
        private string kept;
        private string not_installed;
        private string state;
        private Tell tell;

        /* kept is the list of apps the upgrade left, state the person's ~/.local/state/orbylis-migrate */
        public Notice (string kept, string not_installed, string state, owned Tell tell) {
            this.not_installed = not_installed;
            this.kept = kept;
            this.state = state;
            this.tell = (owned) tell;
        }

        public void run () throws Error {
            apps ();
            settings ();
        }

        private void apps () throws Error {
            tell_once (kept, "told-kept", _("Some apps have no Orbylis version yet"),
                       _("These stay as they are and are not updated: %s"));
            tell_once (not_installed, "told-not-installed", _("Some apps could not be installed"),
                       _("Install them again from Software: %s"));
        }

        /* Says `body` about the apps listed in `path`, once */
        private void tell_once (string path, string marker, string title, string body) throws Error {
            var told = state + "/" + marker;
            string list;
            if (FileUtils.test (told, FileTest.EXISTS)) {
                return;
            }
            try {
                FileUtils.get_contents (path, out list);
            } catch (FileError.NOENT e) {
                return;
            }

            list = list.strip ();
            if (list != "") {
                tell (title, body.printf (list.replace ("\n", ", ")));
                remember (told);
            }
        }

        private void settings () throws Error {
            var told = state + "/told-failed";
            if (!FileUtils.test (state + "/failed", FileTest.EXISTS)) {
                FileUtils.unlink (told);
            } else if (!FileUtils.test (told, FileTest.EXISTS)) {
                tell (_("Some of your settings did not move"),
                      _("Moving them is tried again the next time you sign in."));
                remember (told);
            }
        }

        private void remember (string path) throws Error {
            DirUtils.create_with_parents (state, 0700);
            FileUtils.set_contents (path, "");
        }
    }
}
