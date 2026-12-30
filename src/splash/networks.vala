/* orbylis-keep-file
 *
 * What the upgrade screen needs to know about the network. */

public class Splash.AccessPoint : Object {
    public string name { get; construct; }
    public int strength { get; construct; }
    public bool secure { get; construct; }

    public AccessPoint (string name, int strength, bool secure) {
        Object (name: name, strength: strength, secure: secure);
    }
}

public abstract class Splash.Networks : Object {
    public signal void changed ();

    public abstract bool online { get; }
    /* Nearby wireless networks, strongest first */
    public abstract GenericArray<AccessPoint> nearby ();
    public abstract async void join (AccessPoint point, string password) throws Error;
}
