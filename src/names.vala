/* orbylis-keep-file: this file is the old-to-new name map
 *
 * What each old name became. Identifiers are mapped by rule; a program, unit or system path only when its new name
 * really exists, so that a file of the person's own that happens to say "oculus" is left alone. */

namespace Migrate.Names {
    private class Rule {
        public Regex find;
        public string replace;

        public Rule (string find, string replace) {
            this.find = compile (find);
            this.replace = replace;
        }
    }

    private Regex compile (string pattern) {
        try {
            return new Regex (pattern);
        } catch (RegexError e) {
            error ("%s: %s", pattern, e.message);
        }
    }

    private string replace_all (Regex find, string text, string replacement) {
        try {
            return find.replace (text, -1, 0, replacement);
        } catch (RegexError e) {
            return text;
        }
    }

    private Rule[] rules () {
        return {
            // The panel took a new name of its own
            new Rule ("""com\.oculusdesktop\.wingpanel(?![.\w-])""", "org.orbylis.panel"),
            new Rule ("""(?<![\w-])com\.oculusdesktop\.""", "org.orbylis."),
            new Rule ("""(?<![\w-])com\.oculusdesktop(?![\w.-])""", "org.orbylis"),
            new Rule ("/com/oculusdesktop/", "/org/orbylis/"),
            new Rule ("""(?<![\w-])org\.oculus\.""", "org.orbylis."),
            new Rule ("X-Oculus-", "X-Orbylis-")
        };
    }

    /* The elementary names that only our forks use (data/elementary.json) */
    private HashTable<string, string>? swaps = null;
    private Regex? elementary = null;

    private void load_elementary () {
        if (swaps != null) {
            return;
        }

        swaps = new HashTable<string, string> (str_hash, str_equal);
        try {
            var parser = new Json.Parser ();
            var bytes = resources_lookup_data ("/org/orbylis/migrate/elementary.json", ResourceLookupFlags.NONE);
            parser.load_from_data ((string) bytes.get_data (), (ssize_t) bytes.get_size ());
            var root = parser.get_root ().get_object ();
            foreach (unowned string section in new string[] { "ids", "paths" }) {
                root.get_object_member (section).foreach_member ((object, name, node) => {
                    swaps[name] = node.get_string ();
                });
            }
        } catch (Error e) {
            error ("elementary.json: %s", e.message);
        }

        var keys = new GenericArray<string> ();
        swaps.foreach ((key, value) => keys.add (key));
        // The longest first, so that a name is not taken for a shorter one it starts with
        keys.sort ((a, b) => b.length - a.length);
        var choices = new string[keys.length];
        for (int i = 0; i < keys.length; i++) {
            var end = keys[i].has_suffix ("/") ? "" : "(?![A-Za-z0-9_-])";
            choices[i] = Regex.escape_string (keys[i]) + end;
        }
        elementary = compile (choices.length > 0 ? string.joinv ("|", choices) : "(?!)");
    }

    /* App ids, D-Bus names, schema ids and dconf paths */
    public string identifiers (string text) {
        var result = text;
        foreach (var rule in rules ()) {
            result = replace_all (rule.find, result, rule.replace);
        }

        load_elementary ();
        try {
            return elementary.replace_eval (result, -1, 0, 0, (match, builder) => {
                builder.append (swaps[match.fetch (0)]);
                return false;
            });
        } catch (RegexError e) {
            return result;
        }
    }

    /* The new name of a file or folder of ours, or the name unchanged */
    public string filename (string name) {
        var result = identifiers (name);
        if (result == "goa-oculus") {
            return "goa-orbylis";
        }

        return replace_all (compile ("""^(\.?)oculus(?=$|[-_.])"""), result, """\1orbylis""");
    }

    /* Whether the new program, unit or path is installed under the given root */
    public bool path_exists (string root, string path) {
        Posix.Stat info;
        return Posix.lstat (Path.build_filename (root, path), out info) == 0;
    }

    private bool program_exists (string root, string name) {
        foreach (unowned string place in new string[] { "usr/bin", "usr/libexec", "usr/lib/systemd/system",
                                                        "usr/lib/systemd/user" }) {
            if (path_exists (root, place + "/" + name) || path_exists (root, place + "/" + name + ".service")) {
                return true;
            }
        }

        return false;
    }

    /* identifiers (), plus the programs, units and system paths whose new names are installed */
    public string references (string text, string root) {
        var result = identifiers (text);
        try {
            result = compile ("""/(?:usr|etc|var)/[^\s'":;,\]\[()<>]*?oculus[^\s'":;,\]\[()<>]*""")
                .replace_eval (result, -1, 0, 0, (match, builder) => {
                    var path = match.fetch (0).replace ("oculus", "orbylis");
                    builder.append (path_exists (root, path) ? path : match.fetch (0));
                    return false;
                });
            result = compile ("""(?<![\w/.-])oculus-[a-z0-9]+(?:-[a-z0-9]+)*""")
                .replace_eval (result, -1, 0, 0, (match, builder) => {
                    var program = "orbylis" + match.fetch (0).substring ("oculus".length);
                    builder.append (program_exists (root, program) ? program : match.fetch (0));
                    return false;
                });
        } catch (RegexError e) {
            warning ("%s", e.message);
        }

        return result;
    }
}
