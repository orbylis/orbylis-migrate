/* orbylis-keep-file
 *
 * The whole of what a computer shows while it moves from Oculus Desktop: in the download image, and again on the first
 * start of Orbylis Desktop. */

public class Splash.Window : Gtk.ApplicationWindow {
    public enum Mode {
        UPGRADE,
        FIRST_BOOT
    }

    private Mode mode;
    private Helper helper;
    private Networks? networks;

    private Gtk.Stack stack;
    private Page welcome;
    private Page network;
    private Page progress;
    private Page problem;

    private Gtk.ListBox network_list;
    private Gtk.PasswordEntry password;
    private Gtk.Button join_button;
    private Gtk.Label network_error;
    private Gtk.Label status;
    private Gtk.ProgressBar bar;
    private Gtk.Label problem_detail;
    private uint pulse_id = 0;
    private ulong network_watch = 0;

    public Window (Mode mode, Helper helper, Networks? networks) {
        Object (title: _("Upgrade to Orbylis"), deletable: false, default_width: 850, default_height: 600);
        this.mode = mode;
        this.helper = helper;
        this.networks = networks;
        build ();

        helper.state.connect (show_state);
        helper.progress.connect (show_fraction);
        helper.failed.connect (show_problem);
        helper.done.connect (on_done);

        if (mode == Mode.FIRST_BOOT) {
            start.begin ("finish");
        } else {
            stack.visible_child = welcome;
        }
    }

    private void build () {
        stack = new Gtk.Stack () {
            transition_type = Gtk.StackTransitionType.CROSSFADE
        };
        build_welcome ();
        build_network ();
        build_progress ();
        build_problem ();

        var clamp = new Gtk.Box (Gtk.Orientation.VERTICAL, 0) {
            halign = Gtk.Align.CENTER,
            valign = Gtk.Align.CENTER,
            width_request = 850,
            height_request = 600
        };
        stack.vexpand = true;
        clamp.append (stack);
        child = clamp;
        titlebar = new Gtk.Label ("") { visible = false };
    }

    private Page new_page () {
        var page = new Page ();
        stack.add_child (page);
        return page;
    }

    private Gtk.Picture lockup () {
        var dark = Gtk.Settings.get_default ().gtk_application_prefer_dark_theme;
        var picture = new Gtk.Picture.for_resource (
            "/org/orbylis/upgrade/%s.svg".printf (dark ? "lockup-dark" : "lockup")) {
            can_shrink = true,
            content_fit = Gtk.ContentFit.CONTAIN,
            height_request = 110,
            alternative_text = "Orbylis Desktop"
        };
        return picture;
    }

    private void build_welcome () {
        welcome = new_page ();
        welcome.title_area.remove (welcome.title_area.get_first_child ());
        welcome.title_area.prepend (lockup ());
        welcome.show_title (_("Upgrade to Orbylis Desktop"), "");

        welcome.content_area.append (Page.text (
            _("Oculus Desktop is now Orbylis Desktop. This computer downloads it and restarts into it.")));
        welcome.content_area.append (Page.row (
            _("Your files, apps and settings come with you."), "user-home-symbolic"));
        welcome.content_area.append (Page.row (
            _("The download is several gigabytes. Keep this computer plugged in and connected."),
            "network-receive-symbolic"));
        welcome.content_area.append (Page.row (
            _("Not ready? Go back to Oculus Desktop and upgrade another time."), "edit-undo-symbolic"));

        welcome.action (_("Not Now")).clicked.connect (() => go_back.begin ());
        welcome.action (_("Upgrade"), true).clicked.connect (upgrade);
    }

    private void build_network () {
        network = new_page ();
        network.show_title (_("Connect to a Network"), "preferences-system-network");

        network.content_area.append (Page.text (_("Choose a wireless network, or connect a network cable.")));
        network_list = new Gtk.ListBox () {
            selection_mode = Gtk.SelectionMode.SINGLE
        };
        network_list.add_css_class ("rich-list");
        network_list.set_placeholder (new Gtk.Label (_("Looking for networks…")) { margin_top = margin_bottom = 24 });
        var scroller = new Gtk.ScrolledWindow () {
            child = network_list,
            height_request = 240,
            hscrollbar_policy = Gtk.PolicyType.NEVER,
            has_frame = true
        };
        network.content_area.append (scroller);

        password = new Gtk.PasswordEntry () {
            placeholder_text = _("Password"),
            show_peek_icon = true,
            visible = false
        };
        network_error = Page.text ("", "body");
        network_error.add_css_class ("error");
        network_error.visible = false;
        network.content_area.append (password);
        network.content_area.append (network_error);

        network.action (_("Go Back to Oculus")).clicked.connect (() => go_back.begin ());
        join_button = network.action (_("Connect"), true);
        join_button.sensitive = false;

        network_list.row_selected.connect ((row) => {
            var point = selected ();
            password.visible = point != null && point.secure;
            join_button.sensitive = point != null;
            network_error.visible = false;
            if (password.visible) {
                password.grab_focus ();
            }
        });
        password.activate.connect (() => join.begin ());
        join_button.clicked.connect (() => join.begin ());
    }

    private void build_progress () {
        progress = new_page ();
        progress.show_title (mode == Mode.FIRST_BOOT ? _("Finishing the Upgrade") : _("Upgrading to Orbylis"),
                             "system-software-install");

        status = Page.text (_("Getting ready…"));
        bar = new Gtk.ProgressBar () {
            show_text = false
        };
        bar.update_property (Gtk.AccessibleProperty.LABEL, _("Upgrade progress"), -1);
        progress.content_area.append (status);
        progress.content_area.append (bar);
        progress.content_area.append (Page.text (_("Keep this computer plugged in and turned on."), "body"));
    }

    private void build_problem () {
        problem = new_page ();
        problem_detail = Page.text ("");
        problem.content_area.append (problem_detail);
    }

    private AccessPoint? selected () {
        var row = network_list.get_selected_row ();
        return row == null ? null : row.get_data<AccessPoint> ("point");
    }

    private void list_networks () {
        var chosen = selected ();
        network_list.remove_all ();
        var points = networks.nearby ();
        for (uint i = 0; i < points.length; i++) {
            var point = points[i];
            var signal_name = point.strength > 66 ? "excellent" : point.strength > 33 ? "good" : "weak";
            var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 12);
            box.append (new Gtk.Image.from_icon_name ("network-wireless-signal-%s-symbolic".printf (signal_name)));
            box.append (new Gtk.Label (point.name) {
                hexpand = true,
                xalign = 0,
                ellipsize = Pango.EllipsizeMode.END
            });
            if (point.secure) {
                box.append (new Gtk.Image.from_icon_name ("channel-secure-symbolic"));
            }
            var row = new Gtk.ListBoxRow () { child = box };
            row.set_data<AccessPoint> ("point", point);
            network_list.append (row);
            if (chosen != null && chosen.name == point.name) {
                // Keeps what has been typed
                var typed = password.text;
                network_list.select_row (row);
                password.text = typed;
            }
        }
    }

    private void network_changed () {
        if (networks.online) {
            networks.disconnect (network_watch);
            network_watch = 0;
            start.begin ("run");
        } else {
            list_networks ();
        }
    }

    private async void join () {
        var point = selected ();
        if (point == null || !join_button.sensitive) {
            return;
        }

        join_button.sensitive = false;
        network_error.visible = false;
        try {
            yield networks.join (point, password.text);
        } catch (Error e) {
            network_error.label = point.secure ? _("Could not connect. Check the password.") : _("Could not connect.");
            network_error.visible = true;
            warning ("%s: %s", point.name, e.message);
        }
        join_button.sensitive = true;
    }

    private void upgrade () {
        if (networks == null || networks.online) {
            start.begin ("run");
            return;
        }

        stack.visible_child = network;
        list_networks ();
        if (network_watch == 0) {
            network_watch = networks.changed.connect (network_changed);
        }
    }

    private async void start (string command) {
        status.label = _("Getting ready…");
        pulse (true);
        stack.visible_child = progress;
        yield helper.run (command);
    }

    private async void go_back () {
        yield start ("go-back");
    }

    private void pulse (bool on) {
        if (on && pulse_id == 0) {
            pulse_id = Timeout.add (100, () => {
                bar.pulse ();
                return Source.CONTINUE;
            });
        } else if (!on && pulse_id != 0) {
            Source.remove (pulse_id);
            pulse_id = 0;
        }
    }

    private void show_state (string name) {
        switch (name) {
            case "checking": status.label = _("Checking this computer…"); break;
            case "apps": status.label = _("Downloading your apps…"); break;
            case "system": status.label = _("Downloading Orbylis Desktop…"); break;
            case "installing": status.label = _("Setting up your apps…"); break;
            case "going-back":
                progress.show_title (_("Going Back to Oculus"), "system-reboot");
                status.label = _("Restarting…");
                break;
        }
    }

    private void show_fraction (double fraction) {
        pulse (false);
        bar.fraction = fraction;
        bar.show_text = true;
    }

    private void on_done () {
        if (mode == Mode.FIRST_BOOT) {
            application.quit ();
        } else if (bar.fraction >= 1) {
            status.label = _("Restarting…");
            pulse (true);
            helper.run.begin ("restart");
        }
    }

    private void show_problem (string code, string detail) {
        pulse (false);
        problem.clear_actions ();

        if (mode == Mode.FIRST_BOOT) {
            problem.show_title (_("The Upgrade Did Not Finish"), "dialog-warning");
            problem_detail.label = _("Orbylis Desktop works, but some of your apps may be missing. It tries again the next time this computer starts.");
            problem.action (_("Try Again")).clicked.connect (() => start.begin ("finish"));
            problem.action (_("Continue"), true).clicked.connect (() => application.quit ());
            stack.visible_child = problem;
            return;
        }

        var retry = true;
        switch (code) {
            case "space":
                problem.show_title (_("Not Enough Free Space"), "drive-harddisk");
                problem_detail.label = _("Free up %s more in Oculus Desktop, then upgrade again.").printf (
                    format_size (uint64.parse (detail), FormatSizeFlags.IEC_UNITS));
                retry = false;
                break;
            case "boot":
                problem.show_title (_("Not Enough Room to Start Up"), "drive-harddisk");
                problem_detail.label = _("This computer’s startup partition is too full for Orbylis Desktop. Go back to Oculus Desktop and report this with Feedback.");
                retry = false;
                break;
            case "encrypting":
                problem.show_title (_("Encryption Is Not Finished"), "changes-prevent");
                problem_detail.label = _("This computer’s disk is still being encrypted. Go back to Oculus Desktop, let it finish, then upgrade.");
                retry = false;
                break;
            case "download":
                problem.show_title (_("The Download Stopped"), "network-error");
                problem_detail.label = _("Nothing on this computer has changed. Check your connection and try again.")
                                       + "\n\n" + detail;
                break;
            default:
                problem.show_title (_("Something Went Wrong"), "dialog-warning");
                problem_detail.label = detail == "" ? _("Nothing on this computer has changed.") : detail;
                break;
        }

        problem.action (_("Go Back to Oculus"), !retry).clicked.connect (() => go_back.begin ());
        if (retry) {
            problem.action (_("Try Again"), true).clicked.connect (upgrade);
        }
        stack.visible_child = problem;
    }
}
