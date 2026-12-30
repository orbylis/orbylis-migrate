/* orbylis-keep-file */

const uint64 GIB = 1024 * 1024 * 1024;
const string WEB = "app/com.oculusdesktop.web/x86_64/stable";
const string GONE = "app/com.example.Gone/x86_64/stable";
const string NEW_WEB = "app/org.orbylis.web/x86_64/stable";
const string PAPERS = "app/org.gnome.Papers/x86_64/stable";

class FakeFlatpaks : Migrate.Flatpaks {
    public GenericArray<string> calls = new GenericArray<string> ();
    public string[] old_refs = { WEB, GONE };
    public string[] new_refs = {};
    public bool no_network = false;
    public bool cache_missing = false;
    public string? refused = null;

    public FakeFlatpaks (string where) {
        path = where;
    }

    public override string[] installed (string remote) throws Error {
        return remote == "oculus" ? old_refs : new_refs;
    }

    public override void add_remote (string name, string flatpakrepo) throws Error {
        calls.add ("add " + name);
    }

    public override HashTable<string, Migrate.RefSize> available (string remote) throws Error {
        if (no_network) {
            throw new IOError.FAILED ("Could not resolve host");
        }
        var refs = new HashTable<string, Migrate.RefSize> (str_hash, str_equal);
        refs[NEW_WEB] = new Migrate.RefSize (100, 400);
        refs[PAPERS] = new Migrate.RefSize (100, 400);
        return refs;
    }

    public override void disable_remote (string name) throws Error {
        calls.add ("disable " + name);
    }

    public override void remove_remote (string name) throws Error {
        calls.add ("remove " + name);
    }

    public override void download (string[] refs, Migrate.Progress progress) throws Error {
        calls.add ("download " + string.joinv (" ", refs));
        progress (100, 100);
    }

    public override void deploy (string[] refs, bool offline, Migrate.Progress progress) throws Error {
        calls.add ("deploy %s %s".printf (offline ? "offline" : "online", string.joinv (" ", refs)));
        if (offline && cache_missing) {
            throw new IOError.FAILED ("not in the cache");
        }
        // As Flatpak does it: one refusal and nothing of the lot goes in
        if (refused != null && refused in refs) {
            throw new IOError.FAILED ("asks for access that has not been approved");
        }
        foreach (unowned string installed_ref in refs) {
            new_refs += installed_ref;
        }
        progress (1, 1);
    }

    public override void uninstall (string[] refs) throws Error {
        calls.add ("uninstall " + string.joinv (" ", refs));
        string[] left = {};
        foreach (unowned string installed_ref in old_refs) {
            if (!(installed_ref in refs)) {
                left += installed_ref;
            }
        }
        old_refs = left;
    }
}

class Fixture {
    public Sandbox box = new Sandbox ();
    public FakeFlatpaks flatpaks;
    public FakeRunner runner;
    public GenericArray<string> lines = new GenericArray<string> ();
    public Migrate.Upgrade upgrade;
    public bool pinned = false;

    public Fixture (int switch_status = 0) {
        box.put ("proc/cmdline", "BOOT_IMAGE=/vmlinuz rw\n");
        flatpaks = new FakeFlatpaks (box.at ("var/lib/flatpak"));
        runner = new FakeRunner (answer);
        upgrade = new Migrate.Upgrade (flatpaks, runner, box.root);
        upgrade.free_for_test = (int64) (500 * GIB);
        upgrade.boot_free_for_test = (int64) GIB;
        upgrade.said.connect ((line) => lines.add (line));
        upgrade.bootc = box.put ("bootc", """#!/bin/sh
echo "$@" > "$(dirname "$0")/bootc.args"
echo '{"type":"Start","version":"0.1.0"}' >&3
echo '{"type":"ProgressBytes","task":"pulling","bytes":50,"bytesTotal":100,"bytesCached":0}' >&3
[ %d = 0 ] || echo 'error: signature refused'
exit %d
""".printf (switch_status, switch_status), 0755);
    }

    ~Fixture () {
        box.remove ();
    }

    private Migrate.Result answer (string[] argv) {
        const string IMAGE = "ostree-image-signed:docker://ghcr.io/oculus-desktop/os-image";
        if (argv[0] == "skopeo") {
            return new Migrate.Result (0, """{"LayersData": [{"Size": 900}],
                                             "Labels": {"org.orbylis.nvidia.version": "630.1"}}""");
        }
        if (argv[0] == "rpm-ostree") {
            return new Migrate.Result (0, """{"deployments": [
                {"booted": true, "container-image-reference": "%s"},
                {"booted": false, "pinned": %s, "checksum": "oculus1",
                 "container-image-reference": "%s"}]}""".printf (IMAGE, pinned.to_string (), IMAGE));
        }
        return new Migrate.Result ();
    }
}

void test_downloads () {
    var f = new Fixture ();
    assert_cmpint (f.upgrade.command ("run"), CompareOperator.EQ, 0);
    assert_true ("ostree admin pin 1" in f.runner.all ());
    assert_true ("download " + NEW_WEB in joined (f.flatpaks.calls));
    assert_cmpstr (f.box.read ("bootc.args"), CompareOperator.EQ,
                   "switch --enforce-container-sigpolicy --progress-fd 3 ghcr.io/orbylis/os-image:27.0\n");
    var plan = Migrate.Apps.read (f.box.at ("var/lib/orbylis-migrate/plan.json"));
    assert_cmpstr (string.joinv (" ", plan.kept), CompareOperator.EQ, "com.example.Gone");
    assert_cmpstr (joined (f.lines), CompareOperator.EQ,
                   "state checking\nstate apps\nprogress 0\nprogress 10\nstate system\nprogress 55\nprogress 100\ndone");
}

void test_encrypting () {
    var f = new Fixture ();
    f.box.put ("proc/cmdline", "rw oculus.encrypt=a:b\n");
    assert_cmpint (f.upgrade.command ("check"), CompareOperator.EQ, 1);
    f.box.put ("proc/cmdline", "rw\n");
    f.box.put ("boot/oculus/encrypt.cred", "x");
    assert_cmpint (f.upgrade.command ("run"), CompareOperator.EQ, 1);
    assert_cmpstr (f.lines[0], CompareOperator.EQ, "error encrypting ");
    assert_cmpint (f.runner.commands.length, CompareOperator.EQ, 0);
}

void test_no_room () {
    var f = new Fixture ();
    f.upgrade.free_for_test = (int64) (10 * GIB);
    assert_cmpint (f.upgrade.command ("run"), CompareOperator.EQ, 1);
    assert_cmpstr (f.lines[f.lines.length - 1], CompareOperator.EQ, "error space %s".printf ((15 * GIB).to_string ()));
    assert_cmpint (f.flatpaks.calls.length, CompareOperator.EQ, 0);
}

void test_no_network () {
    var f = new Fixture ();
    f.flatpaks.no_network = true;
    assert_cmpint (f.upgrade.command ("run"), CompareOperator.EQ, 1);
    assert_cmpstr (f.lines[f.lines.length - 1], CompareOperator.EQ, "error download Could not resolve host");
}

void test_refused_image () {
    var f = new Fixture (1);
    assert_cmpint (f.upgrade.command ("run"), CompareOperator.EQ, 1);
    assert_cmpstr (f.lines[f.lines.length - 1], CompareOperator.EQ, "error download error: signature refused");
}

void test_going_back () {
    var f = new Fixture ();
    assert_cmpint (f.upgrade.command ("go-back"), CompareOperator.EQ, 0);
    assert_cmpstr (f.runner.all (), CompareOperator.EQ, "bootc rollback\nsystemctl reboot");
}

void test_unknown_command () {
    assert_cmpint (new Fixture ().upgrade.command ("frobnicate"), CompareOperator.EQ, 2);
}

Fixture first_boot () {
    var f = new Fixture ();
    var available = new GenericSet<string> (str_hash, str_equal);
    available.add (NEW_WEB);
    try {
        Migrate.Apps.write (f.box.at ("var/lib/orbylis-migrate/plan.json"),
                            Migrate.Apps.plan ({ WEB, GONE }, available));
    } catch (Error e) {
        error ("%s", e.message);
    }
    return f;
}

void test_finish_and_cleanup () {
    var f = first_boot ();
    assert_cmpint (f.upgrade.command ("finish"), CompareOperator.EQ, 0);
    assert_true ("deploy offline " + NEW_WEB in joined (f.flatpaks.calls));
    assert_true ("disable oculus" in joined (f.flatpaks.calls));
    assert_false (f.box.exists ("var/lib/orbylis-migrate/plan.json"));
    assert_cmpstr (f.box.read ("var/lib/orbylis-migrate/kept"), CompareOperator.EQ, "com.example.Gone\n");

    assert_cmpint (f.upgrade.command ("cleanup"), CompareOperator.EQ, 0);
    assert_true ("uninstall " + WEB in joined (f.flatpaks.calls));
    // An app is left, so its remote is too
    assert_false ("remove oculus" in joined (f.flatpaks.calls));
    assert_true (f.box.exists ("var/lib/orbylis-migrate/cleanup.done"));
}

/* An app both remotes have under one id has changed remote: it must stay in the menu */
void test_same_id_stays_visible () {
    var f = first_boot ();
    f.flatpaks.old_refs = { WEB, PAPERS };
    var plan = Migrate.Apps.plan (f.flatpaks.old_refs, names (NEW_WEB, PAPERS));
    try {
        Migrate.Apps.write (f.box.at ("var/lib/orbylis-migrate/plan.json"), plan);
    } catch (Error e) {
        error ("%s", e.message);
    }
    const string ENTRY = "[Desktop Entry]\nName=App\n";
    var exports = "var/lib/flatpak/app/%s/current/active/export/share/applications/%s.desktop";
    var web = exports.printf ("com.oculusdesktop.web", "com.oculusdesktop.web");
    var papers = exports.printf ("org.gnome.Papers", "org.gnome.Papers");
    f.box.put (web, ENTRY);
    f.box.put (papers, ENTRY);

    assert_cmpint (f.upgrade.command ("finish"), CompareOperator.EQ, 0);
    assert_true ("NoDisplay=true" in f.box.read (web));
    assert_cmpstr (f.box.read (papers), CompareOperator.EQ, ENTRY);
}

GenericSet<string> names (string first, string second) {
    var set = new GenericSet<string> (str_hash, str_equal);
    set.add (first);
    set.add (second);
    return set;
}

/* The pin made for the upgrade goes after a sign-in that worked, and before going back */
void test_unpin () {
    foreach (unowned string command in new string[] { "cleanup", "go-back" }) {
        var f = new Fixture ();
        assert_cmpint (f.upgrade.command ("run"), CompareOperator.EQ, 0);
        assert_cmpstr (f.box.read ("var/lib/orbylis-migrate/pinned"), CompareOperator.EQ, "oculus1");
        f.pinned = true;
        assert_cmpint (f.upgrade.command (command), CompareOperator.EQ, 0);
        assert_true ("ostree admin pin --unpin 1" in f.runner.all ());
        assert_false (f.box.exists ("var/lib/orbylis-migrate/pinned"));
    }
}

/* /boot holds two kernels: when the old Oculus Desktop's is not this one, it is not kept */
Fixture two_kernels () {
    var f = new Fixture ();
    f.box.put ("proc/cmdline", "BOOT_IMAGE=/vmlinuz rw ostree=/ostree/boot.1/default/new/0 quiet\n");
    f.box.put ("boot/ostree/default-new/initramfs.img", string.nfill (2000, 'x'));
    f.box.put ("boot/ostree/default-old/initramfs.img", string.nfill (2000, 'x'));
    f.upgrade.boot_free_for_test = 1000;
    return f;
}

void test_boot_without_oculus () {
    var f = two_kernels ();
    f.box.put ("var/lib/orbylis-migrate/pinned", "oculus1");
    assert_cmpint (f.upgrade.command ("run"), CompareOperator.EQ, 0);
    assert_false ("ostree admin pin" in f.runner.all ());
    assert_false (f.box.exists ("var/lib/orbylis-migrate/pinned"));
}

void test_boot_kept_by_hand () {
    var f = two_kernels ();
    f.pinned = true;
    assert_cmpint (f.upgrade.command ("run"), CompareOperator.EQ, 1);
    assert_cmpstr (f.lines[f.lines.length - 1], CompareOperator.EQ, "error boot 1000");
}

void test_boot_too_small () {
    var f = two_kernels ();
    f.box.put ("boot/ostree/default-old/initramfs.img", "x");
    assert_cmpint (f.upgrade.command ("run"), CompareOperator.EQ, 1);
    assert_cmpstr (f.lines[f.lines.length - 1], CompareOperator.EQ, "error boot 999");
}

/* A pin a person made stays */
void test_own_pin_stays () {
    var f = new Fixture ();
    f.pinned = true;
    assert_cmpint (f.upgrade.command ("run"), CompareOperator.EQ, 0);
    assert_cmpint (f.upgrade.command ("cleanup"), CompareOperator.EQ, 0);
    assert_false ("ostree admin pin" in f.runner.all ());
}

void test_boot_full () {
    var f = new Fixture ();
    f.box.put ("boot/ostree/default-a/initramfs.img", string.nfill (2000, 'x'));
    f.upgrade.boot_free_for_test = 500;
    assert_cmpint (f.upgrade.command ("run"), CompareOperator.EQ, 1);
    assert_cmpstr (f.lines[f.lines.length - 1], CompareOperator.EQ, "error boot 1500");
    assert_false (f.box.exists ("bootc.args"));
}

/* The platform goes in before what may need it to unpack */
void test_platform_first () {
    var f = first_boot ();
    const string PLATFORM = "runtime/org.orbylis.Platform/x86_64/27.0";
    const string CODECS = "runtime/org.orbylis.extracodecs/x86_64/27.0";
    var plan = new Migrate.Apps.Plan ();
    plan.install = { CODECS, NEW_WEB, PLATFORM };
    try {
        Migrate.Apps.write (f.box.at ("var/lib/orbylis-migrate/plan.json"), plan);
    } catch (Error e) {
        error ("%s", e.message);
    }
    assert_cmpint (f.upgrade.command ("finish"), CompareOperator.EQ, 0);
    var calls = joined (f.flatpaks.calls);
    assert_true ("deploy offline %s\ndeploy offline %s %s".printf (PLATFORM, CODECS, NEW_WEB) in calls);
}

void test_remote_goes_with_last_app () {
    var f = first_boot ();
    f.flatpaks.old_refs = { WEB };
    f.upgrade.command ("finish");
    f.upgrade.command ("cleanup");
    assert_true ("remove oculus" in joined (f.flatpaks.calls));
}

void test_missing_from_download () {
    var f = first_boot ();
    f.flatpaks.cache_missing = true;
    assert_cmpint (f.upgrade.command ("finish"), CompareOperator.EQ, 0);
    assert_true ("deploy online " + NEW_WEB in joined (f.flatpaks.calls));
}

void test_switched_by_hand () {
    var f = new Fixture ();
    assert_cmpint (f.upgrade.command ("finish"), CompareOperator.EQ, 0);
    assert_true ("deploy online " + NEW_WEB in joined (f.flatpaks.calls));
}

void test_progress_lines () {
    assert_true (Migrate.Upgrade.switch_fraction (
        """{"type":"ProgressBytes","task":"pulling","bytes":25,"bytesTotal":75,"bytesCached":25}""") == 0.5);
    assert_true (Migrate.Upgrade.switch_fraction ("""{"type":"ProgressSteps"}""") == -1);
    assert_true (Migrate.Upgrade.switch_fraction ("Pulling") == -1);
}

void test_one_refused () {
    var f = first_boot ();
    var plan = new Migrate.Apps.Plan ();
    plan.install = { PAPERS, NEW_WEB };
    plan.old_refs = { PAPERS, WEB };
    plan.new_refs = { PAPERS, NEW_WEB };
    try {
        Migrate.Apps.write (f.box.at ("var/lib/orbylis-migrate/plan.json"), plan);
    } catch (Error e) {
        error ("%s", e.message);
    }
    f.flatpaks.refused = NEW_WEB;
    assert_cmpint (f.upgrade.command ("finish"), CompareOperator.EQ, 0);
    assert_true (PAPERS in f.flatpaks.new_refs);
    assert_false (NEW_WEB in f.flatpaks.new_refs);
    assert_cmpstr (f.box.read ("var/lib/orbylis-migrate/not-installed"), CompareOperator.EQ, "org.orbylis.web\n");
    assert_false (f.box.exists ("var/lib/orbylis-migrate/plan.json"));
}

void test_all_refused () {
    var f = first_boot ();
    f.flatpaks.refused = NEW_WEB;
    assert_cmpint (f.upgrade.command ("finish"), CompareOperator.EQ, 1);
    assert_true (f.box.exists ("var/lib/orbylis-migrate/plan.json"));
}

void test_approvals_kept () {
    var f = first_boot ();
    f.flatpaks.old_refs = { PAPERS };
    var plan = new Migrate.Apps.Plan ();
    plan.install = { PAPERS, NEW_WEB };
    f.box.put ("var/lib/orbylis-services/settled/org.gnome.Papers", "abc");
    f.box.put ("var/lib/orbylis-services/settled/org.orbylis.web", "abc");
    f.box.put ("var/lib/orbylis-services/settled/com.example.Other", "abc");
    try {
        Migrate.Apps.write (f.box.at ("var/lib/orbylis-migrate/plan.json"), plan);
    } catch (Error e) {
        error ("%s", e.message);
    }
    assert_cmpint (f.upgrade.command ("finish"), CompareOperator.EQ, 0);
    assert_false (f.box.exists ("var/lib/orbylis-services/settled/org.gnome.Papers"));
    assert_false (f.box.exists ("var/lib/orbylis-services/settled/org.orbylis.web"));
    assert_true (f.box.exists ("var/lib/orbylis-services/settled/com.example.Other"));
}

public static int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/upgrade/downloads", test_downloads);
    Test.add_func ("/upgrade/encrypting", test_encrypting);
    Test.add_func ("/upgrade/no-room", test_no_room);
    Test.add_func ("/upgrade/no-network", test_no_network);
    Test.add_func ("/upgrade/refused-image", test_refused_image);
    Test.add_func ("/upgrade/going-back", test_going_back);
    Test.add_func ("/upgrade/unknown-command", test_unknown_command);
    Test.add_func ("/upgrade/first-boot", test_finish_and_cleanup);
    Test.add_func ("/upgrade/same-id", test_same_id_stays_visible);
    Test.add_func ("/upgrade/unpin", test_unpin);
    Test.add_func ("/upgrade/own-pin", test_own_pin_stays);
    Test.add_func ("/upgrade/boot-without-oculus", test_boot_without_oculus);
    Test.add_func ("/upgrade/boot-kept-by-hand", test_boot_kept_by_hand);
    Test.add_func ("/upgrade/boot-too-small", test_boot_too_small);
    Test.add_func ("/upgrade/boot-full", test_boot_full);
    Test.add_func ("/upgrade/platform-first", test_platform_first);
    Test.add_func ("/upgrade/last-app", test_remote_goes_with_last_app);
    Test.add_func ("/upgrade/missing-from-download", test_missing_from_download);
    Test.add_func ("/upgrade/switched-by-hand", test_switched_by_hand);
    Test.add_func ("/upgrade/one-refused", test_one_refused);
    Test.add_func ("/upgrade/all-refused", test_all_refused);
    Test.add_func ("/upgrade/approvals-kept", test_approvals_kept);
    Test.add_func ("/upgrade/progress-lines", test_progress_lines);
    return Test.run ();
}
