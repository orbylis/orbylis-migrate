/* orbylis-keep-file: signs in through a PAM stack in the given folder and prints what the module says.
 * pam-driver CONFDIR PASSWORD ANSWER */
#include <security/pam_appl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

static const char *password, *answer;

static int converse (int count, const struct pam_message **messages, struct pam_response **responses, void *data) {
    (void) data;
    struct pam_response *replies = calloc (count, sizeof *replies);
    for (int i = 0; i < count; i++) {
        const char *text = messages[i]->msg;
        if (messages[i]->msg_style == PAM_TEXT_INFO) {
            printf ("info %s\n", text);
        } else if (messages[i]->msg_style == PAM_PROMPT_ECHO_OFF) {
            int ours = strncmp (text, "orbylis-migrate?:", 17) == 0;
            if (ours) {
                printf ("ask %s\n", text);
            }
            replies[i].resp = strdup (ours ? answer : password);
        }
    }
    *responses = replies;
    return PAM_SUCCESS;
}

int main (int argc, char **argv) {
    if (argc != 4) {
        return 2;
    }
    password = argv[2];
    answer = argv[3];
    struct pam_conv conversation = { converse, NULL };
    pam_handle_t *handle = NULL;
    int result = pam_start_confdir ("login-screen", "ada", &conversation, argv[1], &handle);
    if (result == PAM_SUCCESS) {
        result = pam_authenticate (handle, 0);
    }
    if (result == PAM_SUCCESS) {
        result = pam_acct_mgmt (handle, 0);
    }
    printf ("result %d\n", result);
    pam_end (handle, result);
    return result == PAM_SUCCESS ? 0 : 1;
}
