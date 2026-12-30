/* orbylis-keep-file */

const string[] OLD = {
    "app/com.oculusdesktop.web/x86_64/stable", "app/com.google.Chrome/x86_64/stable",
    "app/com.example.Gone/x86_64/stable", "runtime/com.oculusdesktop.Platform/x86_64/27.0",
    "runtime/com.oculusdesktop.Platform.Qt6/x86_64/27.0-6.9",
    "runtime/org.fedoraproject.Platform.GL.nvidia-620-85-02/x86_64/f45"
};

GenericSet<string> available () {
    var set = new GenericSet<string> (str_hash, str_equal);
    set.add ("app/org.orbylis.web/x86_64/stable");
    set.add ("app/com.google.Chrome/x86_64/stable");
    set.add ("runtime/org.orbylis.Platform/x86_64/27.0");
    set.add ("runtime/org.fedoraproject.Platform.GL.nvidia-630-1/x86_64/f45");
    return set;
}

void test_plan () {
    var plan = Migrate.Apps.plan (OLD, available (), {}, "630.1");
    assert_cmpint (plan.install.length, CompareOperator.EQ, 4);
    assert_true ("runtime/org.fedoraproject.Platform.GL.nvidia-630-1/x86_64/f45" in plan.install);
    assert_cmpstr (string.joinv (" ", plan.kept), CompareOperator.EQ, "com.example.Gone");
    for (int i = 0; i < plan.old_refs.length; i++) {
        assert_false ("Qt6" in plan.old_refs[i]);
    }
}

void test_already_installed () {
    var plan = Migrate.Apps.plan ({ OLD[0] }, available (), { "app/org.orbylis.web/x86_64/stable" });
    assert_cmpint (plan.install.length, CompareOperator.EQ, 0);
    assert_cmpint (plan.old_refs.length, CompareOperator.EQ, 1);
}

/* Web took GNOME Web's place on Oculus Desktop: a copy from the Oculus remote becomes it, not a second time */
void test_gnome_web () {
    const string EPIPHANY = "app/org.gnome.Epiphany/x86_64/stable";
    var plan = Migrate.Apps.plan ({ OLD[0], EPIPHANY }, available ());
    assert_cmpint (plan.install.length, CompareOperator.EQ, 1);
    assert_cmpint (plan.old_refs.length, CompareOperator.EQ, 2);
    assert_cmpstr (plan.new_refs[1], CompareOperator.EQ, "app/org.orbylis.web/x86_64/stable");
    assert_cmpint (plan.kept.length, CompareOperator.EQ, 0);

    var box = new Sandbox ();
    assert_false (Migrate.Apps.replaces_gnome_web (box.root));
    try {
        Migrate.Apps.write (box.at ("var/lib/orbylis-migrate/cleanup.done"), plan);
    } catch (Error e) {
        error ("%s", e.message);
    }
    assert_true (Migrate.Apps.replaces_gnome_web (box.root));
    box.remove ();
}

void test_plan_file () {
    var box = new Sandbox ();
    try {
        Migrate.Apps.write (box.at ("state/plan.json"), Migrate.Apps.plan (OLD, available ()));
    } catch (Error e) {
        error ("%s", e.message);
    }
    var read = Migrate.Apps.read (box.at ("state/plan.json"));
    assert_nonnull (read);
    assert_cmpstr (read.new_refs[0], CompareOperator.EQ, "app/com.google.Chrome/x86_64/stable");
    assert_null (Migrate.Apps.read (box.at ("missing")));
    box.remove ();
}

void test_overrides () {
    var box = new Sandbox ();
    box.put ("overrides/com.oculusdesktop.web", "[Context]\nfilesystems=xdg-download;\n");
    box.put ("overrides/global", "[Session Bus Policy]\ncom.oculusdesktop.Family1=talk\n");
    box.put ("overrides/com.google.Chrome", "[Context]\n");
    try {
        Migrate.Apps.carry_overrides (box.root);
    } catch (Error e) {
        error ("%s", e.message);
    }
    assert_true ("xdg-download" in box.read ("overrides/org.orbylis.web"));
    assert_true (box.exists ("overrides/com.oculusdesktop.web"));
    assert_true ("org.orbylis.Family1=talk" in box.read ("overrides/global"));
    box.remove ();
}

void test_patterns () {
    var runner = new FakeRunner ((argv) => new Migrate.Result (0, argv.length == 3
        ? "Masked patterns:\n  com.oculusdesktop.web\n  com.google.Chrome\n" : ""));
    try {
        Migrate.Apps.carry_patterns (runner);
    } catch (Error e) {
        error ("%s", e.message);
    }
    assert_true ("flatpak mask --system org.orbylis.web" in runner.all ());
    assert_true ("flatpak pin --system org.orbylis.web" in runner.all ());
    assert_cmpint (runner.commands.length, CompareOperator.EQ, 4);
}

void test_hidden () {
    var box = new Sandbox ();
    var launcher = box.put ("app/com.oculusdesktop.web/current/active/export/share/applications/w.desktop",
                            "[Desktop Entry]\nName=Web\nNoDisplay=false\n[Desktop Action New]\nName=New\n");
    assert_cmpint (Posix.link (launcher, box.at ("object")), CompareOperator.EQ, 0);
    string[] refs = { "app/com.oculusdesktop.web/x86_64/stable" };
    try {
        Migrate.Apps.hide (box.root, refs);
        var text = box.read ("app/com.oculusdesktop.web/current/active/export/share/applications/w.desktop");
        assert_cmpstr (text, CompareOperator.EQ,
                       "[Desktop Entry]\nNoDisplay=true\nName=Web\n[Desktop Action New]\nName=New\n");
        assert_true ("NoDisplay=false" in box.read ("object"));
        Migrate.Apps.hide (box.root, refs);
        assert_cmpstr (box.read ("app/com.oculusdesktop.web/current/active/export/share/applications/w.desktop"),
                       CompareOperator.EQ, text);
    } catch (Error e) {
        error ("%s", e.message);
    }
    box.remove ();
}

public static int main (string[] args) {
    Test.init (ref args);
    Test.add_func ("/apps/plan", test_plan);
    Test.add_func ("/apps/already-installed", test_already_installed);
    Test.add_func ("/apps/gnome-web", test_gnome_web);
    Test.add_func ("/apps/plan-file", test_plan_file);
    Test.add_func ("/apps/overrides", test_overrides);
    Test.add_func ("/apps/masks-and-pins", test_patterns);
    Test.add_func ("/apps/hidden", test_hidden);
    return Test.run ();
}
