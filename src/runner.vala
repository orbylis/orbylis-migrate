/* orbylis-keep-file
 *
 * Running programs, in one place so that tests can stand in for them. */

namespace Migrate {
    public class Result {
        public int status;
        public Bytes output;
        public string errors;

        public Result (int status = 0, string output = "", string errors = "") {
            this.status = status;
            this.output = new Bytes (output.data);
            this.errors = errors;
        }

        public bool ok {
            get {
                return status == 0;
            }
        }

        public string text () {
            var data = output.get_data ();
            return data == null ? "" : ((string) data).substring (0, data.length);
        }
    }

    public class Runner : Object {
        /* Runs argv to its end. A program that cannot be started is a failed result, not an error. */
        public virtual Result run (string[] argv, Bytes? input = null) {
            var result = new Result (127);
            try {
                var flags = SubprocessFlags.STDOUT_PIPE | SubprocessFlags.STDERR_PIPE;
                if (input != null) {
                    flags |= SubprocessFlags.STDIN_PIPE;
                }
                var process = new Subprocess.newv (argv, flags);
                Bytes? output;
                Bytes? errors;
                process.communicate (input, null, out output, out errors);
                if (output != null) {
                    result.output = output;
                }
                if (errors != null && errors.get_data () != null) {
                    result.errors = ((string) errors.get_data ()).substring (0, errors.get_data ().length);
                }
                result.status = process.get_if_exited () ? process.get_exit_status () : 128;
            } catch (Error e) {
                result.errors = e.message;
            }

            return result;
        }
    }
}
