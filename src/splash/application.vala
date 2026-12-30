/* orbylis-keep-file: org.orbylis.upgrade, with --first-boot on the first start of Orbylis Desktop */

public class Splash.Application : Gtk.Application {
    private bool first_boot = false;

    public Application () {
        Object (application_id: "org.orbylis.upgrade", flags: ApplicationFlags.HANDLES_COMMAND_LINE);
    }

    public override void startup () {
        base.startup ();
        Granite.init ();
    }

    public override int command_line (ApplicationCommandLine line) {
        first_boot = "--first-boot" in line.get_arguments ();
        activate ();
        return 0;
    }

    public override void activate () {
        Networks? networks = null;
        if (!first_boot) {
            try {
                networks = new NetworkManagerNetworks ();
            } catch (Error e) {
                warning ("NetworkManager: %s", e.message);
            }
        }

        var window = new Window (first_boot ? Window.Mode.FIRST_BOOT : Window.Mode.UPGRADE, new Helper (), networks);
        add_window (window);
        window.fullscreen ();
        window.present ();
    }
}

int main (string[] args) {
    Intl.setlocale (LocaleCategory.ALL, "");
    return new Splash.Application ().run (args);
}
