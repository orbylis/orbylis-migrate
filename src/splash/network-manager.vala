/* orbylis-keep-file */

public class Splash.NetworkManagerNetworks : Splash.Networks {
    private NM.Client client;
    private uint scan_id = 0;

    public override bool online {
        get {
            return client.state == NM.State.CONNECTED_GLOBAL;
        }
    }

    public NetworkManagerNetworks () throws Error {
        client = new NM.Client ();
        client.notify["state"].connect (() => changed ());
        scan ();
        scan_id = Timeout.add_seconds (10, () => {
            scan ();
            changed ();
            return Source.CONTINUE;
        });
    }

    ~NetworkManagerNetworks () {
        Source.remove (scan_id);
    }

    private NM.DeviceWifi? wifi () {
        foreach (unowned NM.Device device in client.get_devices ()) {
            if (device is NM.DeviceWifi) {
                return (NM.DeviceWifi) device;
            }
        }

        return null;
    }

    private void scan () {
        var device = wifi ();
        if (device == null) {
            return;
        }

        device.request_scan_async.begin (null, (obj, result) => {
            try {
                ((NM.DeviceWifi) obj).request_scan_async.end (result);
                changed ();
            } catch (Error e) {
                // Asked again too soon: the last results stand
                debug ("scan: %s", e.message);
            }
        });
    }

    private static string? name_of (NM.AccessPoint point) {
        unowned var ssid = point.get_ssid ();
        return ssid == null ? null : NM.Utils.ssid_to_utf8 (ssid.get_data ());
    }

    public override GenericArray<AccessPoint> nearby () {
        var found = new HashTable<string, AccessPoint> (str_hash, str_equal);
        var device = wifi ();
        if (device != null) {
            foreach (unowned NM.AccessPoint point in device.get_access_points ()) {
                var name = name_of (point);
                if (name == null || (name in found && found[name].strength >= point.strength)) {
                    continue;
                }
                var secure = point.wpa_flags != 0 || point.rsn_flags != 0;
                found[name] = new AccessPoint (name, point.strength, secure);
            }
        }

        var points = new GenericArray<AccessPoint> ();
        found.foreach ((name, point) => points.add (point));
        points.sort ((a, b) => b.strength - a.strength);
        return points;
    }

    public override async void join (AccessPoint point, string password) throws Error {
        var device = wifi ();
        if (device == null) {
            throw new IOError.NOT_FOUND ("No wireless device");
        }

        foreach (unowned NM.AccessPoint access_point in device.get_access_points ()) {
            if (name_of (access_point) != point.name) {
                continue;
            }

            // NetworkManager fills in the rest from the access point
            var connection = NM.SimpleConnection.new ();
            if (point.secure) {
                var security = new NM.SettingWirelessSecurity ();
                security.psk = password;
                connection.add_setting (security);
            }
            var active = yield client.add_and_activate_connection_async (connection, device,
                                                                          access_point.get_path (), null);
            yield wait_for (active);
            return;
        }

        throw new IOError.NOT_FOUND ("That network is no longer in range");
    }

    private async void wait_for (NM.ActiveConnection active) throws Error {
        Error? failure = null;
        var waiting = true;
        ulong id = 0;
        uint timeout = 0;
        SourceFunc resume = wait_for.callback;
        id = active.notify["state"].connect (() => {
            if (!waiting || (active.state != NM.ActiveConnectionState.ACTIVATED
                             && active.state != NM.ActiveConnectionState.DEACTIVATED)) {
                return;
            }
            waiting = false;
            if (active.state == NM.ActiveConnectionState.DEACTIVATED) {
                failure = new IOError.FAILED ("Could not connect");
            }
            Idle.add ((owned) resume);
        });
        timeout = Timeout.add_seconds (45, () => {
            timeout = 0;
            if (waiting) {
                waiting = false;
                failure = new IOError.TIMED_OUT ("Could not connect");
                Idle.add ((owned) resume);
            }
            return Source.REMOVE;
        });

        if (active.state != NM.ActiveConnectionState.ACTIVATED) {
            yield;
        }
        active.disconnect (id);
        if (timeout != 0) {
            Source.remove (timeout);
        }
        if (failure != null) {
            throw failure;
        }
    }
}
