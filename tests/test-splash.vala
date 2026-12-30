/* orbylis-keep-file
 *
 * The upgrade screen, with stand-ins for the root helper and the network. Run it in a compositor; with SPLASH_SHOTS
 * set to a folder it also keeps a picture of each screen there. */

Gtk.Application app;

class FakeHelper : Splash.Helper {
    public GenericArray<string> ran = new GenericArray<string> ();

    public override async void run (string name) {
        ran.add (name);
    }

    public void say (string line) {
        said (line);
    }
}

class FakeNetworks : Splash.Networks {
    public bool connected = false;
    public string password = "letmein123";
    public string joined_with = "";

    public override bool online { get { return connected; } }

    public override GenericArray<Splash.AccessPoint> nearby () {
        var points = new GenericArray<Splash.AccessPoint> ();
        points.add (new Splash.AccessPoint ("Home", 90, true));
        points.add (new Splash.AccessPoint ("Library Guest", 55, false));
        points.add (new Splash.AccessPoint ("Cafe upstairs", 20, true));
        return points;
    }

    public override async void join (Splash.AccessPoint point, string typed) throws Error {
        joined_with = point.name + " " + typed;
        if (point.secure && typed != password) {
            throw new IOError.FAILED ("Secrets were required");
        }
        connected = true;
        changed ();
    }
}

void run_for (uint milliseconds) {
    var deadline = get_monotonic_time () + milliseconds * 1000;
    while (get_monotonic_time () < deadline) {
        if (!MainContext.default ().iteration (false)) {
            Thread.usleep (2000);
        }
    }
}

delegate bool Matches (Gtk.Widget widget);

/* The first shown widget under root that matches */
Gtk.Widget? find (Gtk.Widget root, Matches matches) {
    if (!root.visible || !root.get_child_visible ()) {
        return null;
    }
    if (matches (root)) {
        return root;
    }
    for (var child = root.get_first_child (); child != null; child = child.get_next_sibling ()) {
        var found = find (child, matches);
        if (found != null) {
            return found;
        }
    }
    return null;
}

bool says (Gtk.Widget root, string part) {
    return find (root, (widget) => widget is Gtk.Label && part in ((Gtk.Label) widget).label) != null;
}

Gtk.Button? button (Gtk.Widget root, string label) {
    return (Gtk.Button?) find (root, (widget) => widget is Gtk.Button && ((Gtk.Button) widget).label == label);
}

void click (Gtk.Widget root, string label) {
    var found = button (root, label);
    assert_nonnull (found);
    found.clicked ();
    run_for (400);
}

void shot (Splash.Window window, string name) {
    var folder = Environment.get_variable ("SPLASH_SHOTS");
    if (folder == null) {
        return;
    }
    run_for (1200);
    var snapshot = new Gtk.Snapshot ();
    new Gtk.WidgetPaintable (window).snapshot (snapshot, window.get_width (), window.get_height ());
    var texture = window.get_native ().get_renderer ().render_texture (snapshot.free_to_node (), null);
    texture.save_to_png (Path.build_filename (folder, name + ".png"));
}

class Screen {
    public FakeHelper helper = new FakeHelper ();
    public FakeNetworks networks = new FakeNetworks ();
    public Splash.Window window;

    public Screen (Splash.Window.Mode mode = Splash.Window.Mode.UPGRADE, bool online = true) {
        networks.connected = online;
        window = new Splash.Window (mode, helper, networks);
        app.add_window (window);
        window.fullscreen ();
        window.present ();
        run_for (500);
    }

    ~Screen () {
        window.destroy ();
    }

    public string ran () {
        return joined (helper.ran);
    }
}

void test_welcome () {
    var screen = new Screen ();
    assert_true (says (screen.window, "Upgrade to Orbylis Desktop"));
    assert_cmpstr (screen.ran (), CompareOperator.EQ, "");
    var focused = screen.window.get_focus ();
    assert_true (focused is Gtk.Button);
    assert_cmpstr (((Gtk.Button) focused).label, CompareOperator.EQ, "Upgrade");
    shot (screen.window, "splash-welcome");
    click (screen.window, "Not Now");
    assert_cmpstr (screen.ran (), CompareOperator.EQ, "go-back");
    screen.helper.say ("state going-back");
    assert_true (says (screen.window, "Going Back to Oculus"));
}

void test_upgrade () {
    var screen = new Screen ();
    click (screen.window, "Upgrade");
    assert_cmpstr (screen.ran (), CompareOperator.EQ, "run");
    screen.helper.say ("state apps");
    assert_true (says (screen.window, "Downloading your apps"));
    screen.helper.say ("state system");
    screen.helper.say ("progress 62");
    var bar = (Gtk.ProgressBar) find (screen.window, (widget) => widget is Gtk.ProgressBar);
    assert_cmpfloat (bar.fraction, CompareOperator.EQ, 0.62);
    assert_true (says (screen.window, "Downloading Orbylis Desktop"));
    shot (screen.window, "splash-progress");
    screen.helper.say ("progress 100");
    screen.helper.say ("done");
    run_for (100);
    assert_cmpstr (screen.ran (), CompareOperator.EQ, "run\nrestart");
}

void test_network () {
    var screen = new Screen (Splash.Window.Mode.UPGRADE, false);
    click (screen.window, "Upgrade");
    assert_cmpstr (screen.ran (), CompareOperator.EQ, "");
    assert_true (says (screen.window, "Connect to a Network"));
    assert_false (button (screen.window, "Connect").sensitive);
    var list = (Gtk.ListBox) find (screen.window, (widget) => widget is Gtk.ListBox);
    list.select_row (list.get_row_at_index (0));
    var password = (Gtk.PasswordEntry) find (screen.window, (widget) => widget is Gtk.PasswordEntry);
    assert_nonnull (password);
    password.text = "wrong";
    click (screen.window, "Connect");
    assert_true (says (screen.window, "Check the password"));
    shot (screen.window, "splash-network");
    password.text = "letmein123";
    click (screen.window, "Connect");
    assert_cmpstr (screen.networks.joined_with, CompareOperator.EQ, "Home letmein123");
    assert_cmpstr (screen.ran (), CompareOperator.EQ, "run");
}

void test_no_room () {
    var screen = new Screen ();
    click (screen.window, "Upgrade");
    screen.helper.say ("error space 8589934592");
    run_for (300);
    assert_true (says (screen.window, "Free up %s more".printf (format_size (8589934592, FormatSizeFlags.IEC_UNITS))));
    assert_null (button (screen.window, "Try Again"));
    shot (screen.window, "splash-no-room");
    click (screen.window, "Go Back to Oculus");
    assert_cmpstr (screen.ran (), CompareOperator.EQ, "run\ngo-back");
}

void test_download_stopped () {
    var screen = new Screen ();
    click (screen.window, "Upgrade");
    screen.helper.say ("error download Could not resolve host");
    run_for (300);
    assert_true (says (screen.window, "Could not resolve host"));
    shot (screen.window, "splash-download-stopped");
    click (screen.window, "Try Again");
    assert_cmpstr (screen.ran (), CompareOperator.EQ, "run\nrun");
}

void test_first_boot () {
    var screen = new Screen (Splash.Window.Mode.FIRST_BOOT);
    assert_cmpstr (screen.ran (), CompareOperator.EQ, "finish");
    screen.helper.say ("state installing");
    screen.helper.say ("progress 40");
    assert_true (says (screen.window, "Finishing the Upgrade"));
    shot (screen.window, "splash-first-boot");
    screen.helper.say ("error failed No space left on device");
    run_for (300);
    assert_true (says (screen.window, "Orbylis Desktop works"));
    click (screen.window, "Try Again");
    assert_cmpstr (screen.ran (), CompareOperator.EQ, "finish\nfinish");
}

/* The real reading of what the helper prints */
void test_helper () {
    var box = new Sandbox ();
    var script = box.put ("helper", "printf 'state %s\\nprogress 50\\n' \"$1\"\n[ \"$1\" = finish ] || echo done\n");
    var helper = new Splash.Helper ({ "sh", script });
    var heard = new GenericArray<string> ();
    helper.state.connect ((name) => heard.add ("state " + name));
    helper.progress.connect ((fraction) => heard.add ("progress %.1f".printf (fraction)));
    helper.done.connect (() => heard.add ("done"));
    helper.failed.connect ((code, detail) => heard.add ("failed " + code));
    var loop = new MainLoop ();
    helper.run.begin ("run", () => loop.quit ());
    loop.run ();
    assert_cmpstr (joined (heard), CompareOperator.EQ, "state run\nprogress 0.5\ndone");

    heard.remove_range (0, heard.length);
    helper.run.begin ("finish", () => loop.quit ());
    loop.run ();
    // Ending without a word is a failure
    assert_cmpstr (joined (heard), CompareOperator.EQ, "state finish\nprogress 0.5\nfailed failed");
    box.remove ();
}

public static int main (string[] args) {
    Test.init (ref args);
    // Granite warns where there is no settings portal, as in the upgrade image
    Log.set_always_fatal (LogLevelFlags.LEVEL_ERROR | LogLevelFlags.LEVEL_CRITICAL);
    Gtk.init ();
    app = new Gtk.Application ("org.orbylis.upgrade.Test", ApplicationFlags.NON_UNIQUE);
    try {
        app.register ();
    } catch (Error e) {
        error ("%s", e.message);
    }
    Granite.init ();
    var settings = Gtk.Settings.get_default ();
    settings.gtk_theme_name = "io.elementary.stylesheet.blueberry";
    settings.gtk_icon_theme_name = "elementary";
    settings.gtk_font_name = "Inter 9";
    app.hold ();

    Test.add_func ("/splash/welcome", test_welcome);
    Test.add_func ("/splash/upgrade", test_upgrade);
    Test.add_func ("/splash/network", test_network);
    Test.add_func ("/splash/no-room", test_no_room);
    Test.add_func ("/splash/download-stopped", test_download_stopped);
    Test.add_func ("/splash/first-boot", test_first_boot);
    Test.add_func ("/splash/helper", test_helper);
    return Test.run ();
}
