/* orbylis-keep-file: /usr/libexec/orbylis-migrate-notice, started with the desktop */
int main (string[] args) {
    Intl.setlocale (LocaleCategory.ALL, "");
    Intl.textdomain ("orbylis-migrate");
    var state = Path.build_filename (Environment.get_user_state_dir (), "orbylis-migrate");
    var notice = new Migrate.Notice ("/var/lib/orbylis-migrate/kept",
                                    "/var/lib/orbylis-migrate/not-installed", state, (title, body) => {
        var bus = Bus.get_sync (BusType.SESSION);
        Migrate.wait_for_name (bus, "org.freedesktop.Notifications", 60);
        var hints = new VariantBuilder (new VariantType ("a{sv}"));
        hints.add ("{sv}", "desktop-entry", new Variant.string ("org.orbylis.appcenter"));
        bus.call_sync ("org.freedesktop.Notifications", "/org/freedesktop/Notifications",
                       "org.freedesktop.Notifications", "Notify",
                       new Variant ("(susss^as@a{sv}i)", "Orbylis Desktop", 0u, "system-software-install", title, body,
                                    new string[0], hints.end (), 0),
                       null, DBusCallFlags.NONE, -1);
    });
    try {
        notice.run ();
    } catch (Error e) {
        printerr ("orbylis-migrate-notice: %s\n", e.message);
        return 1;
    }

    return 0;
}
