/* orbylis-keep-file
 *
 * The real installation, pointed at a folder of the test's own (FLATPAK_SYSTEM_DIR). */

void command (string[] argv) {
    var result = new Migrate.Runner ().run (argv);
    if (!result.ok) {
        error ("%s: %s", string.joinv (" ", argv), result.errors);
    }
}

/* A remote added by the flatpak command is there for the library at once */
void test_added_remote_is_found () {
    var files = new Sandbox ();
    var repo = files.at ("repo");
    command ({ "ostree", "init", "--repo=" + repo, "--mode=archive" });
    command ({ "flatpak", "build-update-repo", repo });
    var flatpakrepo = files.put ("orbylis.flatpakrepo", "[Flatpak Repo]\nUrl=file://%s\n".printf (repo));

    try {
        var flatpaks = new Migrate.SystemFlatpaks ();
        // The library has read the installation before the remote exists
        assert_cmpint (flatpaks.installed ("testing").length, CompareOperator.EQ, 0);
        flatpaks.add_remote ("testing", flatpakrepo);
        assert_cmpuint (flatpaks.available ("testing").size (), CompareOperator.EQ, 0);
    } catch (Error e) {
        error ("%s", e.message);
    }
}

int main (string[] args) {
    Test.init (ref args);
    // Before GLib reads the environment for anything else
    var installation = new Sandbox ();
    Environment.set_variable ("FLATPAK_SYSTEM_DIR", installation.root, true);
    FileUtils.chmod (installation.root, 0755);
    Test.add_func ("/flatpaks/added-remote", test_added_remote_is_found);
    return Test.run ();
}
