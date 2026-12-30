/* orbylis-keep-file
 *
 * The apps installed from the Oculus remote, and what each becomes on the Orbylis remote (ADR 0059).
 *
 * The splash image downloads the replacements (Flatpak keeps them without installing), the first Orbylis boot installs
 * them from that, and the old ones go after the first sign-in that worked. */

namespace Migrate.Apps {
    public const string OLD_REMOTE = "oculus";
    public const string NEW_REMOTE = "orbylis";

    /* What to install, which old refs that replaces ("old new") and which apps have no replacement */
    public class Plan {
        public string[] install = {};
        public string[] old_refs = {};
        public string[] new_refs = {};
        public string[] kept = {};
    }

    /* Web took GNOME Web's place on Oculus Desktop (its ADR 0040), and imports its profile when first started */
    public const string GNOME_WEB = "org.gnome.Epiphany";
    public const string WEB = "org.orbylis.web";

    /* The ref on the Orbylis remote that takes the place of one. A driver extension follows the new image's driver. */
    public string replacement (string old_ref, string? nvidia = null) {
        var parts = old_ref.split ("/");
        var name = parts[0] == "app" && parts[1] == GNOME_WEB ? WEB : Names.identifiers (parts[1]);
        var at = name.index_of (".nvidia-");
        if (nvidia != null && at > 0 && (name.substring (0, at).has_suffix (".GL")
                                         || name.substring (0, at).has_suffix (".GL32"))) {
            name = name.substring (0, at) + ".nvidia-" + nvidia.replace (".", "-");
        }

        return string.join ("/", parts[0], name, parts[2], parts[3]);
    }

    /* installed: refs from the Oculus remote; available: refs on the Orbylis remote; present: refs already installed
     * from it */
    public Plan plan (string[] installed, GenericSet<string> available, string[] present = {}, string? nvidia = null) {
        string[] install = {};
        string[] old_refs = {};
        string[] new_refs = {};
        string[] kept = {};
        var sorted = new GenericArray<string> ();
        foreach (unowned string old_ref in installed) {
            sorted.add (old_ref);
        }
        sorted.sort (strcmp);

        foreach (unowned string old_ref in sorted.data) {
            var new_ref = replacement (old_ref, nvidia);
            var here = new_ref in present;
            if (here || available.contains (new_ref)) {
                if (!here && !(new_ref in install)) {
                    install += new_ref;
                }
                old_refs += old_ref;
                new_refs += new_ref;
            } else if (old_ref.has_prefix ("app/")) {
                kept += old_ref.split ("/")[1];
            }
        }

        var result = new Plan ();
        result.install = (owned) install;
        result.old_refs = (owned) old_refs;
        result.new_refs = (owned) new_refs;
        result.kept = (owned) kept;
        return result;
    }

    /* Whether the upgrade of the system at root replaces GNOME Web, going by the plan it left */
    public bool replaces_gnome_web (string root) {
        foreach (unowned string name in new string[] { "apps.done", "cleanup.done" }) {
            var plan = read (Path.build_filename (root, "var/lib/orbylis-migrate", name));
            if (plan == null) {
                continue;
            }
            foreach (unowned string old_ref in plan.old_refs) {
                if (old_ref.has_prefix ("app/%s/".printf (GNOME_WEB))) {
                    return true;
                }
            }
        }

        return false;
    }

    private Json.Array strings (string[] values) {
        var array = new Json.Array ();
        foreach (unowned string value in values) {
            array.add_string_element (value);
        }

        return array;
    }

    private string[] read_strings (Json.Object object, string member) {
        string[] values = {};
        if (object.has_member (member)) {
            foreach (var node in object.get_array_member (member).get_elements ()) {
                values += node.get_string ();
            }
        }

        return values;
    }

    public void write (string path, Plan plan) throws Error {
        var object = new Json.Object ();
        object.set_array_member ("install", strings (plan.install));
        object.set_array_member ("old", strings (plan.old_refs));
        object.set_array_member ("new", strings (plan.new_refs));
        object.set_array_member ("kept", strings (plan.kept));
        var root = new Json.Node (Json.NodeType.OBJECT);
        root.set_object (object);
        DirUtils.create_with_parents (Path.get_dirname (path), 0755);
        FileUtils.set_contents (path, Json.to_string (root, true));
        FileUtils.chmod (path, 0644);
    }

    /* null when there is no plan, or it cannot be read */
    public Plan? read (string path) {
        try {
            var parser = new Json.Parser ();
            parser.load_from_file (path);
            var object = parser.get_root ().get_object ();
            var plan = new Plan ();
            plan.install = read_strings (object, "install");
            plan.old_refs = read_strings (object, "old");
            plan.new_refs = read_strings (object, "new");
            plan.kept = read_strings (object, "kept");
            return plan;
        } catch (Error e) {
            return null;
        }
    }

    /* System-wide permissions given to an app follow it to its new id. The old file stays for a rolled-back system. */
    public void carry_overrides (string installation) throws Error {
        var folder = Path.build_filename (installation, "overrides");
        var list1 = Files.children (folder);
        foreach (unowned string name in list1.data) {
            var source = Path.build_filename (folder, name);
            var renamed = Names.identifiers (name);
            var text = Files.read_text (source);
            if (text == null) {
                continue;
            }
            if (renamed == name) {
                Files.rewrite (source, Names.identifiers);
            } else if (!Files.exists (Path.build_filename (folder, renamed))) {
                FileUtils.set_contents (Path.build_filename (folder, renamed), Names.identifiers (text));
            }
        }
    }

    /* Masks and pins naming old ids are added again under the new ones */
    public void carry_patterns (Runner runner) throws Error {
        foreach (unowned string command in new string[] { "mask", "pin" }) {
            var listed = runner.run ({ "flatpak", command, "--system" });
            if (!listed.ok) {
                throw new Failure.FAILED ("flatpak %s failed", command);
            }

            string[] patterns = {};
            foreach (unowned string line in listed.text ().split ("\n")) {
                if (line.has_prefix ("  ")) {
                    patterns += line.strip ();
                }
            }
            foreach (unowned string pattern in patterns) {
                var renamed = Names.identifiers (pattern);
                if (renamed != pattern && !(renamed in patterns)
                    && !runner.run ({ "flatpak", command, "--system", renamed }).ok) {
                    throw new Failure.FAILED ("flatpak %s %s failed", command, renamed);
                }
            }
        }
    }

    private string no_display (string text) {
        if ("\nNoDisplay=true\n" in text) {
            return text;
        }

        var lines = new StringBuilder ();
        foreach (unowned string line in text.split ("\n")) {
            if (line.has_prefix ("NoDisplay=")) {
                continue;
            }
            lines.append (line);
            lines.append_c ('\n');
            if (line == "[Desktop Entry]") {
                lines.append ("NoDisplay=true\n");
            }
        }
        lines.truncate (lines.len - 1);
        return lines.str;
    }

    /* Takes the old copies of replaced apps out of the app menu until they are removed. The launcher is written as a
     * new file: the installed one is a hard link into Flatpak's store, which must not change. */
    public void hide (string installation, string[] refs) throws Error {
        foreach (unowned string installed_ref in refs) {
            var parts = installed_ref.split ("/");
            if (parts[0] != "app") {
                continue;
            }
            var folder = Path.build_filename (installation, "app", parts[1], "current/active/export/share/applications");
            var list2 = Files.files_below (folder);
            foreach (unowned string file in list2.data) {
                if (file.has_suffix (".desktop")) {
                    Files.rewrite (file, no_display);
                }
            }
        }
    }
}
