/* orbylis-keep-file
 *
 * A screen laid out as initial setup lays its own out: what it is about on the left, its content on the right and the
 * buttons underneath. */

public class Splash.Page : Gtk.Box {
    public Gtk.Box title_area;
    public Gtk.Box content_area;
    public Gtk.Box action_area;
    protected Gtk.Label title_label;
    private Gtk.Image image;

    public Page () {
        Object (orientation: Gtk.Orientation.VERTICAL, spacing: 24);
    }

    construct {
        margin_top = margin_bottom = margin_start = margin_end = 12;

        image = new Gtk.Image () {
            pixel_size = 128,
            valign = Gtk.Align.END
        };
        title_label = new Gtk.Label ("") {
            wrap = true,
            justify = Gtk.Justification.CENTER,
            max_width_chars = 1
        };
        title_label.add_css_class ("title-2");

        title_area = new Gtk.Box (Gtk.Orientation.VERTICAL, 12) {
            valign = Gtk.Align.CENTER
        };
        title_area.append (image);
        title_area.append (title_label);

        content_area = new Gtk.Box (Gtk.Orientation.VERTICAL, 24) {
            valign = Gtk.Align.CENTER
        };

        var columns = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 12) {
            homogeneous = true,
            hexpand = true,
            vexpand = true
        };
        columns.append (title_area);
        columns.append (content_area);

        action_area = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6) {
            halign = Gtk.Align.END,
            homogeneous = true
        };

        append (columns);
        append (action_area);
    }

    public void show_title (string title, string icon_name) {
        title_label.label = title;
        image.icon_name = icon_name;
    }

    public static Gtk.Label text (string words, string css_class = "title-3") {
        var label = new Gtk.Label (words) {
            hexpand = true,
            max_width_chars = 1,
            wrap = true,
            xalign = 0
        };
        label.add_css_class (css_class);
        return label;
    }

    public static Gtk.Box row (string words, string icon_name) {
        var icon = new Gtk.Image.from_icon_name (icon_name) {
            icon_size = Gtk.IconSize.LARGE,
            valign = Gtk.Align.START
        };
        icon.add_css_class ("accent");
        var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 12);
        box.append (icon);
        box.append (text (words, "body"));
        return box;
    }

    public Gtk.Button action (string label, bool suggested = false) {
        var button = new Gtk.Button.with_label (label) {
            width_request = 86
        };
        if (suggested) {
            button.add_css_class ("suggested-action");
            // What Enter does: otherwise the first button, which goes back, has the focus
            button.map.connect (() => button.grab_focus ());
        }
        action_area.append (button);
        return button;
    }

    public void clear_actions () {
        Gtk.Widget? child;
        while ((child = action_area.get_first_child ()) != null) {
            action_area.remove (child);
        }
    }
}
