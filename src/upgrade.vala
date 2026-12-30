/* orbylis-keep-file
 *
 * The work behind the upgrade screen, run as root (pkexec) by org.orbylis.upgrade.
 *
 *     check     can the computer be upgraded at all?
 *     run       on the splash image: download Orbylis and the replacement apps, ready for a restart
 *     finish    on the first Orbylis start: install the downloaded apps
 *     go-back   return to Oculus
 *     cleanup   after the first sign-in that worked: remove the old apps, their remote and the pin on Oculus
 *     restart
 *
 * Each line said is for the screen: "state NAME", "progress PERCENT", "error CODE DETAIL" or "done". */

namespace Migrate {
    public errordomain Refused {
        SPACE,
        ENCRYPTING,
        BOOT,
        DOWNLOAD,
        FAILED
    }
}

public class Migrate.Upgrade : Object {
    public const uint64 GIB = 1024 * 1024 * 1024;
    // The image unpacked is about this many times its download
    private const double EXPANSION = 2.8;
    private const uint64 MARGIN = 5 * GIB;
    public const string[] CONFIG = { "/usr/lib/orbylis-migrate/upgrade.conf", "/etc/orbylis-migrate/upgrade.conf" };

    public signal void said (string line);

    public string image = "ghcr.io/orbylis/os-image:27.0";
    public string flatpakrepo = "/usr/share/orbylis-migrate/orbylis.flatpakrepo";
    public string bootc = "bootc";
    /* Tests say how much room there is */
    public int64 free_for_test = -1;
    public int64 boot_free_for_test = -1;

    private Flatpaks? given;
    private Runner runner;
    private string root;
    private int percent = -1;

    public Upgrade (Flatpaks? flatpaks = null, Runner? runner = null, string root = "/") {
        given = flatpaks;
        this.runner = runner ?? new Runner ();
        this.root = root;
    }

    public void configure (string[] files = CONFIG) {
        var settings = new KeyFile ();
        foreach (unowned string file in files) {
            try {
                settings.load_from_file (file, KeyFileFlags.NONE);
                if (settings.has_key ("upgrade", "image")) {
                    image = settings.get_string ("upgrade", "image");
                }
                if (settings.has_key ("upgrade", "flatpakrepo")) {
                    flatpakrepo = settings.get_string ("upgrade", "flatpakrepo");
                }
            } catch (Error e) {
                if (!(e is FileError.NOENT)) {
                    warning ("%s: %s", file, e.message);
                }
            }
        }
    }

    private Flatpaks flatpaks () throws Error {
        if (given == null) {
            given = new SystemFlatpaks (runner);
        }

        return given;
    }

    private string path (string relative) {
        return Path.build_filename (root, relative);
    }

    private string state (string name) {
        return path ("var/lib/orbylis-migrate/" + name);
    }

    public void say (string line) {
        said (line);
    }

    private void progress (double fraction) {
        var now = (int) (fraction.clamp (0, 1) * 100);
        if (now != percent) {
            percent = now;
            say ("progress %d".printf (now));
        }
    }

    private string output (string[] argv) throws Refused {
        var result = runner.run (argv);
        if (!result.ok) {
            var errors = result.errors.strip ().replace ("\n", " ");
            throw new Refused.FAILED ("%s", errors != "" ? errors : argv[0]);
        }

        return result.text ();
    }

    private bool encrypting () throws Error {
        string cmdline;
        FileUtils.get_contents (path ("proc/cmdline"), out cmdline);
        foreach (unowned string word in cmdline.split_set (" \n")) {
            if (word.has_prefix ("oculus.encrypt=")) {
                return true;
            }
        }

        return FileUtils.test (path ("boot/oculus/encrypt.cred"), FileTest.EXISTS);
    }

    private uint64 free_space () {
        if (free_for_test >= 0) {
            return free_for_test;
        }

        Posix.statvfs stat;
        if (Posix.statvfs_exec (path ("var"), out stat) != 0) {
            return 0;
        }

        return (uint64) stat.f_bavail * (uint64) stat.f_frsize;
    }

    public void check (uint64 needed = 25 * GIB) throws Error {
        if (encrypting ()) {
            throw new Refused.ENCRYPTING ("");
        }
        var free = free_space ();
        if (needed > free) {
            throw new Refused.SPACE ("%s", (needed - free).to_string ());
        }
    }

    /* The image's download size and NVIDIA driver */
    private void inspect (out uint64 size, out string? nvidia) throws Error {
        var parser = new Json.Parser ();
        parser.load_from_data (output ({ "skopeo", "inspect", "--no-tags", "docker://" + image }));
        var info = parser.get_root ().get_object ();
        size = 0;
        if (info.has_member ("LayersData")) {
            foreach (var layer in info.get_array_member ("LayersData").get_elements ()) {
                size += layer.get_object ().get_int_member ("Size");
            }
        }
        nvidia = null;
        if (info.has_member ("Labels")) {
            var labels = info.get_object_member ("Labels");
            if (labels.has_member ("org.orbylis.nvidia.version")) {
                nvidia = labels.get_string_member ("org.orbylis.nvidia.version");
            }
        }
    }

    private Json.Array deployments () throws Error {
        var parser = new Json.Parser ();
        parser.load_from_data (output ({ "rpm-ostree", "status", "--json" }));
        return parser.get_root ().get_object ().get_array_member ("deployments");
    }

    /* Keeps the Oculus deployment through the upgrade's switches */
    private void pin () throws Error {
        var list = deployments ();
        for (uint index = 0; index < list.get_length (); index++) {
            var deployment = list.get_object_element (index);
            var origin = deployment.get_string_member_with_default ("container-image-reference", "");
            if (!deployment.get_boolean_member_with_default ("booted", false)
                && !deployment.get_boolean_member_with_default ("staged", false) && "oculus-desktop/" in origin) {
                if (!deployment.get_boolean_member_with_default ("pinned", false)) {
                    output ({ "ostree", "admin", "pin", index.to_string () });
                    DirUtils.create_with_parents (state (""), 0755);
                    FileUtils.set_contents (state ("pinned"),
                                            deployment.get_string_member_with_default ("checksum", ""));
                }
                return;
            }
        }
    }

    /* Releases the pin made here, not one a person made. /boot is too small to keep a third system, so a pin left
     * behind would stop every later update. */
    private void unpin () throws Error {
        string checksum;
        try {
            FileUtils.get_contents (state ("pinned"), out checksum);
        } catch (FileError e) {
            return;
        }

        var list = deployments ();
        for (uint index = 0; index < list.get_length (); index++) {
            var deployment = list.get_object_element (index);
            if (deployment.get_string_member_with_default ("checksum", "") == checksum
                && deployment.get_boolean_member_with_default ("pinned", false)) {
                output ({ "ostree", "admin", "pin", "--unpin", index.to_string () });
            }
        }
        FileUtils.unlink (state ("pinned"));
    }

    /* The folder on /boot of the kernel that is running, named by the ostree= word; "" when it cannot be told */
    private string booted_kernel () throws Error {
        string cmdline;
        FileUtils.get_contents (path ("proc/cmdline"), out cmdline);
        foreach (unowned string word in cmdline.split_set (" \n")) {
            // ostree=/ostree/boot.1/<stateroot>/<checksum>/0
            var parts = word.split ("/");
            if (word.has_prefix ("ostree=") && parts.length == 6) {
                return "%s-%s".printf (parts[3], parts[4]);
            }
        }

        return "";
    }

    /* Whether a person asked for a system other than the running one to be kept */
    private bool kept_by_hand () throws Error {
        var list = deployments ();
        for (uint index = 0; index < list.get_length (); index++) {
            var deployment = list.get_object_element (index);
            if (!deployment.get_boolean_member_with_default ("booted", false)
                && deployment.get_boolean_member_with_default ("pinned", false)) {
                return true;
            }
        }

        return false;
    }

    /* Room on /boot for one more kernel, going by the largest there: ostree only finds out at shutdown, when the
     * screen is gone and the computer would just come back to it. /boot holds two. A computer whose last Oculus Desktop
     * had another kernel than this image's has no room for a third, so that system has to go as Orbylis Desktop comes
     * (ostree removes its kernel first). Returns whether it can be kept, and refuses when even that is not enough. */
    private bool check_boot () throws Error {
        var needed = (uint64) 0;
        var others = (uint64) 0;
        var booted = booted_kernel ();
        var kernels = path ("boot/ostree");
        var list = Files.children (kernels);
        foreach (unowned string name in list.data) {
            var size = (uint64) 0;
            var files = Files.files_below (Path.build_filename (kernels, name));
            foreach (unowned string file in files.data) {
                Posix.Stat info;
                if (Posix.stat (file, out info) == 0) {
                    size += info.st_size;
                }
            }
            needed = uint64.max (needed, size);
            if (booted != "" && name != booted) {
                others += size;
            }
        }

        uint64 free = boot_free_for_test;
        if (boot_free_for_test < 0) {
            Posix.statvfs stat;
            if (Posix.statvfs_exec (path ("boot"), out stat) != 0) {
                return true;
            }
            free = (uint64) stat.f_bavail * (uint64) stat.f_frsize;
        }
        if (needed <= free) {
            return true;
        }
        if (kept_by_hand ()) {
            others = 0;
        }
        if (needed > free + others) {
            throw new Refused.BOOT ("%s", (needed - free - others).to_string ());
        }

        return false;
    }

    public void run () throws Error {
        say ("state checking");
        check ();
        // An earlier try's pin would hold room that may be needed now
        unpin ();
        if (check_boot ()) {
            pin ();
        }

        uint64 image_size;
        string? nvidia;
        HashTable<string, RefSize> remote;
        Apps.Plan plan;
        try {
            inspect (out image_size, out nvidia);
            flatpaks ().add_remote (Apps.NEW_REMOTE, flatpakrepo);
            remote = flatpaks ().available (Apps.NEW_REMOTE);
            var available = new GenericSet<string> (str_hash, str_equal);
            remote.foreach ((name, size) => available.add (name));
            plan = Apps.plan (flatpaks ().installed (Apps.OLD_REMOTE), available,
                              flatpaks ().installed (Apps.NEW_REMOTE), nvidia);
        } catch (Error e) {
            throw new Refused.DOWNLOAD ("%s", e.message);
        }

        uint64 downloads = 0;
        uint64 unpacked = 0;
        foreach (unowned string wanted in plan.install) {
            downloads += remote[wanted].download;
            unpacked += remote[wanted].installed;
        }
        check ((uint64) (image_size * EXPANSION) + downloads + unpacked + MARGIN);

        double total = image_size + downloads;
        say ("state apps");
        progress (0);
        try {
            flatpaks ().download (plan.install, (done, size) => {
                progress (size > 0 ? (double) done / size * downloads / total : 0);
            });
        } catch (Error e) {
            throw new Refused.DOWNLOAD ("%s", e.message);
        }
        Apps.write (state ("plan.json"), plan);

        say ("state system");
        switch_system ((fraction) => progress ((downloads + fraction * image_size) / total));
        progress (1);
        say ("done");
    }

    private delegate void Fraction (double fraction);

    /* How far a line of bootc's progress says the download is, or -1 */
    public static double switch_fraction (string line) {
        var parser = new Json.Parser ();
        try {
            parser.load_from_data (line);
        } catch (Error e) {
            return -1;
        }

        var root = parser.get_root ();
        if (root == null || root.get_node_type () != Json.NodeType.OBJECT) {
            return -1;
        }
        var event = root.get_object ();
        if (event.get_string_member_with_default ("type", "") != "ProgressBytes"
            || event.get_string_member_with_default ("task", "") != "pulling") {
            return -1;
        }
        var cached = event.get_int_member_with_default ("bytesCached", 0);
        var whole = event.get_int_member_with_default ("bytesTotal", 0) + cached;
        return whole > 0 ? (double) (event.get_int_member_with_default ("bytes", 0) + cached) / whole : -1;
    }

    /* bootc downloads and stages the new system, which the next restart starts */
    private void switch_system (Fraction fraction) throws Error {
        int ends[2];
        Unix.open_pipe (ends, Posix.FD_CLOEXEC);

        Subprocess process;
        {
            // Closed with the launcher, so that the end of the progress is seen when bootc ends
            var launcher = new SubprocessLauncher (SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_MERGE);
            launcher.take_fd (ends[1], 3);
            process = launcher.spawnv ({ bootc, "switch", "--enforce-container-sigpolicy", "--progress-fd", "3", image });
        }

        var printed = new DataInputStream (process.get_stdout_pipe ());
        var reader = new Thread<string> ("bootc", () => {
            var last = "";
            try {
                string? line;
                while ((line = printed.read_line_utf8 ()) != null) {
                    if (line.strip () != "") {
                        last = line.strip ();
                    }
                }
            } catch (Error e) {
                warning ("%s", e.message);
            }
            return last;
        });

        var events = new DataInputStream (new UnixInputStream (ends[0], true));
        string? line;
        while ((line = events.read_line_utf8 ()) != null) {
            var now = switch_fraction (line);
            if (now >= 0) {
                fraction (now);
            }
        }
        process.wait ();
        var last = reader.join ();
        if (!process.get_successful ()) {
            throw new Refused.DOWNLOAD ("%s", last);
        }
    }

    private string[] failed = {};
    private string problem = "";

    private void deploy (string[] refs, bool offline) throws Error {
        // Some add-ons unpack their download with the platform's tools, which Flatpak does not count as needing it:
        // without a network that fails unless the platform is in first
        string[] platform = {};
        string[] rest = {};
        foreach (unowned string wanted in refs) {
            if (wanted.has_prefix ("runtime/org.orbylis.Platform/")) {
                platform += wanted;
            } else {
                rest += wanted;
            }
        }
        var share = platform.length == 0 ? 0 : rest.length == 0 ? 1 : 0.3;
        deploy_together (platform, offline, 0, share);
        deploy_together (rest, offline, share, 1 - share);
    }

    /* Installs refs in one go, their progress being the part of the bar from `from`, `share` long. Flatpak gives up
     * on the lot when one is refused, so what is left then goes in one at a time and only the refused one stays out. */
    private void deploy_together (string[] refs, bool offline, double from, double share) throws Error {
        if (refs.length == 0) {
            return;
        }
        Progress report = (done, size) => progress (from + (size > 0 ? (double) done / size : 0) * share);
        try {
            deploy_now (refs, offline, report);
            return;
        } catch (Error e) {
            message ("installing together failed: %s", e.message);
        }
        for (int i = 0; i < refs.length; i++) {
            try {
                deploy_now ({ refs[i] }, offline, (done, size) => {});
            } catch (Error e) {
                message ("%s was not installed: %s", refs[i], e.message);
                failed += refs[i];
                problem = e.message;
            }
            progress (from + (i + 1.0) / refs.length * share);
        }
    }

    private void deploy_now (string[] refs, bool offline, Progress report) throws Error {
        keep_approvals (refs);
        try {
            flatpaks ().deploy (refs, offline, report);
        } catch (Error e) {
            if (!offline) {
                throw e;
            }
            // Something the download should have brought is not there: get it now
            message ("installing without a network failed: %s", e.message);
            keep_approvals (refs);
            flatpaks ().deploy (refs, false, report);
        }
    }

    /* The app services take an app that is missing, but whose version they have noted, for one the person removed,
     * and forget what was approved for it. Both an app reinstalled under its old id (the old copy goes first) and one
     * with a new id (the note was renamed with the rest) look like that while they go in. Without the note, they keep
     * the approval. */
    private void keep_approvals (string[] refs) {
        foreach (unowned string wanted in refs) {
            if (wanted.has_prefix ("app/")) {
                FileUtils.unlink (path ("var/lib/orbylis-services/settled/" + wanted.split ("/")[1]));
            }
        }
    }

    public void finish () throws Error {
        var plan = Apps.read (state ("plan.json"));
        var downloaded = plan != null;
        say ("state installing");
        progress (0);

        if (plan == null) {
            // Switched by hand, without the upgrade screen: nothing was downloaded
            var installed = flatpaks ().installed (Apps.OLD_REMOTE);
            plan = new Apps.Plan ();
            if (installed.length > 0) {
                var available = new GenericSet<string> (str_hash, str_equal);
                flatpaks ().available (Apps.NEW_REMOTE).foreach ((name, size) => available.add (name));
                plan = Apps.plan (installed, available, flatpaks ().installed (Apps.NEW_REMOTE));
            }
        }

        failed = {};
        if (plan.install.length > 0) {
            deploy (plan.install, downloaded);
        }
        // Nothing went in: something is wrong with all of it, so it is tried again at the next start
        if (failed.length > 0 && failed.length == plan.install.length) {
            throw new Refused.FAILED ("%s", problem);
        }
        Apps.carry_overrides (flatpaks ().path);
        Apps.carry_patterns (runner);
        // An app whose id stays the same has already changed remote: only those replaced under a new id are hidden
        string[] replaced = {};
        for (int i = 0; i < plan.old_refs.length; i++) {
            if (plan.old_refs[i] != plan.new_refs[i] && !(plan.new_refs[i] in failed)) {
                replaced += plan.old_refs[i];
            }
        }
        Apps.hide (flatpaks ().path, replaced);
        flatpaks ().disable_remote (Apps.OLD_REMOTE);
        // For the notice after sign-in
        var kept = string.joinv ("\n", plan.kept);
        DirUtils.create_with_parents (state (""), 0755);
        FileUtils.set_contents (state ("kept"), kept == "" ? "" : kept + "\n");
        string[] missed = {};
        foreach (unowned string wanted in failed) {
            if (wanted.has_prefix ("app/")) {
                missed += wanted.split ("/")[1];
            }
        }
        FileUtils.set_contents (state ("not-installed"),
                                missed.length == 0 ? "" : string.joinv ("\n", missed) + "\n");
        Apps.write (state ("apps.done"), plan);
        FileUtils.unlink (state ("plan.json"));
        progress (1);
        say ("done");
    }

    public void cleanup () throws Error {
        // Someone has signed in to Orbylis Desktop: the way back no longer needs keeping
        unpin ();
        var plan = Apps.read (state ("apps.done"));
        if (plan == null) {
            return;
        }

        var installed = flatpaks ().installed (Apps.OLD_REMOTE);
        var present = flatpaks ().installed (Apps.NEW_REMOTE);
        string[] gone = {};
        for (int i = 0; i < plan.old_refs.length; i++) {
            if (plan.old_refs[i] in installed && plan.new_refs[i] in present) {
                gone += plan.old_refs[i];
            }
        }
        flatpaks ().uninstall (gone);
        if (flatpaks ().installed (Apps.OLD_REMOTE).length == 0) {
            flatpaks ().remove_remote (Apps.OLD_REMOTE);
        }
        FileUtils.rename (state ("apps.done"), state ("cleanup.done"));
    }

    public void go_back () throws Error {
        say ("state going-back");
        unpin ();
        output ({ "bootc", "rollback" });
        restart ();
    }

    public void restart () throws Error {
        output ({ "systemctl", "reboot" });
    }

    /* One command, as the helper is run. Returns its exit status. */
    public int command (string name) {
        try {
            switch (name) {
                case "check":
                    check ();
                    say ("done");
                    break;
                case "run": run (); break;
                case "finish": finish (); break;
                case "go-back": go_back (); break;
                case "cleanup": cleanup (); break;
                case "restart": restart (); break;
                default:
                    printerr ("usage: orbylis-upgrade-helper check|run|finish|go-back|cleanup|restart\n");
                    return 2;
            }
        } catch (Refused e) {
            var code = (e is Refused.SPACE) ? "space" : (e is Refused.ENCRYPTING) ? "encrypting"
                       : (e is Refused.BOOT) ? "boot"
                       : (e is Refused.DOWNLOAD) ? "download" : "failed";
            say ("error %s %s".printf (code, e.message.replace ("\n", " ")));
            return 1;
        } catch (Error e) {
            // Whatever it is, the screen must say something
            say ("error failed %s".printf (e.message.replace ("\n", " ")));
            printerr ("orbylis-upgrade-helper: %s\n", e.message);
            return 1;
        }

        return 0;
    }
}
