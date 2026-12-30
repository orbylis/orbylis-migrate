/* orbylis-keep-file
 *
 * pam_orbylis_migrate in a real PAM stack, with the test as the service at the other end of its socket. */

string driver;
string module_path;
string token_path;

/* Serves one login: keeps what was sent and says the given lines, waiting for an answer after "ask password" */
class Service {
    public GenericArray<string> heard = new GenericArray<string> ();
    private Thread<bool> thread;

    public Service (string[] replies) {
        FileUtils.remove ("pam-test.sock");
        SocketListener listener = new SocketListener ();
        try {
            listener.add_address (new UnixSocketAddress ("pam-test.sock"), SocketType.STREAM, SocketProtocol.DEFAULT,
                                  null, null);
        } catch (Error e) {
            error ("%s", e.message);
        }
        var lines = replies;
        thread = new Thread<bool> ("service", () => {
            try {
                var connection = listener.accept ();
                var input = new DataInputStream (connection.input_stream);
                heard.add (input.read_line ());
                heard.add (input.read_line ());
                foreach (unowned string line in lines) {
                    connection.output_stream.write_all ((line + "\n").data, null);
                    if (line == "ask password") {
                        heard.add (input.read_line ());
                    }
                }
            } catch (Error e) {
                error ("%s", e.message);
            }
            return true;
        });
    }

    public void finish () {
        thread.join ();
        FileUtils.remove ("pam-test.sock");
    }
}

string sign_in (string password, string answer = "") {
    var box = new Sandbox ();
    box.put ("login-screen", """auth required %s
auth optional %s
account required pam_permit.so
account optional %s
""".printf (token_path, module_path, module_path));
    string output = "";
    try {
        var process = new Subprocess.newv ({ driver, box.root, password, answer }, SubprocessFlags.STDOUT_PIPE);
        process.communicate_utf8 (null, null, out output, null);
    } catch (Error e) {
        error ("%s", e.message);
    }
    box.remove ();
    return output;
}

void test_progress_reaches_the_screen () {
    var service = new Service ({ "state starting", "progress 3 7", "done" });
    var output = sign_in ("secret");
    service.finish ();
    assert_cmpstr (joined (service.heard), CompareOperator.EQ, "ada\nsecret");
    assert_cmpstr (output, CompareOperator.EQ,
                   "info orbylis-migrate:state starting\ninfo orbylis-migrate:progress 3 7\nresult 0\n");
}

void test_password_is_asked () {
    var service = new Service ({ "ask password", "failed No luck" });
    var output = sign_in ("", "typed later");
    service.finish ();
    assert_cmpstr (joined (service.heard), CompareOperator.EQ, "ada\n\ntyped later");
    // A move that failed keeps nobody out
    assert_cmpstr (output, CompareOperator.EQ, "ask orbylis-migrate?:password\nresult 0\n");
}

void test_without_the_service () {
    FileUtils.remove ("pam-test.sock");
    assert_cmpstr (sign_in ("secret"), CompareOperator.EQ, "result 0\n");
}

public static int main (string[] args) {
    Test.init (ref args);
    driver = Environment.get_variable ("PAM_DRIVER");
    module_path = Environment.get_variable ("PAM_MODULE");
    token_path = Environment.get_variable ("PAM_TOKEN");
    Test.add_func ("/pam/progress", test_progress_reaches_the_screen);
    Test.add_func ("/pam/password-asked", test_password_is_asked);
    Test.add_func ("/pam/no-service", test_without_the_service);
    return Test.run ();
}
