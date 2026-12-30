/* orbylis-keep-file
 *
 * The system Flatpak installation, as the upgrade uses it; tests stand in for it. */

namespace Migrate {
    public delegate void Progress (uint64 done, uint64 total);

    public class RefSize {
        public uint64 download;
        public uint64 installed;

        public RefSize (uint64 download, uint64 installed) {
            this.download = download;
            this.installed = installed;
        }
    }

    public abstract class Flatpaks : Object {
        /* Where the installation is */
        public string path { get; protected set; default = "/var/lib/flatpak"; }

        public abstract string[] installed (string remote) throws Error;
        public abstract void add_remote (string name, string flatpakrepo) throws Error;
        public abstract HashTable<string, RefSize> available (string remote) throws Error;
        public abstract void disable_remote (string name) throws Error;
        public abstract void remove_remote (string name) throws Error;
        /* Fetches refs from the Orbylis remote and keeps them without installing */
        public abstract void download (string[] refs, Progress progress) throws Error;
        public abstract void deploy (string[] refs, bool offline, Progress progress) throws Error;
        /* Removes refs, apps first. One that another app still needs is left. */
        public abstract void uninstall (string[] refs) throws Error;
    }
}
