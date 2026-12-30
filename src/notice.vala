/* orbylis-keep-file
 *
 * What a person is told once after the move from Oculus Desktop: apps that have no new version, and settings of their
 * own that did not move. */

namespace Migrate {
    public delegate void Tell (string title, string body) throws Error;

    public class Notice {
        private string kept;
        private string state;
        private Tell tell;

        /* kept is the list of apps the upgrade left, state the person's ~/.local/state/orbylis-migrate */
        public Notice (string kept, string state, owned Tell tell) {
            this.kept = kept;
            this.state = state;
            this.tell = (owned) tell;
        }

        public void run () throws Error {
            apps ();
            settings ();
        }

        private void apps () throws Error {
            var told = state + "/told-kept";
            string list;
            if (FileUtils.test (told, FileTest.EXISTS)) {
                return;
            }
            try {
                FileUtils.get_contents (kept, out list);
            } catch (FileError.NOENT e) {
                return;
            }

            list = list.strip ();
            if (list != "") {
                tell (_("Some apps have no Orbylis version yet"),
                      _("These stay as they are and are not updated: %s").printf (list.replace ("\n", ", ")));
            }
            remember (told);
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
