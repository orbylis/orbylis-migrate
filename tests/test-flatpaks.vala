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

/* A local repository holding org.test.Shared, with text as its one file */
string repository (Sandbox files, string name, string text) {
    var repo = files.at (name);
    var build = name + "-build";
    files.put (build + "/metadata", "[Runtime]\nname=org.test.Shared\n");
    files.folder (build + "/files");
    files.folder (build + "/export");
    files.put (build + "/usr/origin", text);
    command ({ "ostree", "init", "--repo=" + repo, "--mode=archive" });
    command ({ "flatpak", "build-export", "--runtime", repo, files.at (build), "stable" });
    command ({ "flatpak", "build-update-repo", repo });
    return files.put (name + ".flatpakrepo", "[Flatpak Repo]\nUrl=file://%s\n".printf (repo));
}

/* An app with the same id in both sources moves over: nothing changes during the download, and the first start
 * installs it from what was downloaded, without the source */
void test_same_id_changes_source () {
    var files = new Sandbox ();
    var old_repo = repository (files, "old", "old");
    var new_repo = repository (files, "new", "new");

    try {
        var flatpaks = new Migrate.SystemFlatpaks ();
        flatpaks.add_remote (Migrate.Apps.OLD_REMOTE, old_repo);
        command ({ "flatpak", "install", "--system", "--noninteractive", Migrate.Apps.OLD_REMOTE,
                   "org.test.Shared//stable" });
        flatpaks = new Migrate.SystemFlatpaks ();
        flatpaks.add_remote (Migrate.Apps.NEW_REMOTE, new_repo);
        var refs = flatpaks.installed (Migrate.Apps.OLD_REMOTE);
        assert_cmpint (refs.length, CompareOperator.EQ, 1);

        flatpaks.download (refs, (done, total) => {});
        assert_cmpint (flatpaks.installed (Migrate.Apps.OLD_REMOTE).length, CompareOperator.EQ, 1);
        assert_cmpint (flatpaks.installed (Migrate.Apps.NEW_REMOTE).length, CompareOperator.EQ, 0);

        // The first start of the new system has no network yet
        FileUtils.rename (files.at ("new"), files.at ("new-unreachable"));
        flatpaks.deploy (refs, true, (done, total) => {});
        assert_cmpint (flatpaks.installed (Migrate.Apps.OLD_REMOTE).length, CompareOperator.EQ, 0);
        assert_cmpint (flatpaks.installed (Migrate.Apps.NEW_REMOTE).length, CompareOperator.EQ, 1);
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
    Test.add_func ("/flatpaks/same-id", test_same_id_changes_source);
    return Test.run ();
}
