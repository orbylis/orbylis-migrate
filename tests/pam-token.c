/* orbylis-keep-file: asks for a password and accepts it, as the modules before ours would */
#include <security/pam_ext.h>
#include <security/pam_modules.h>
#include <string.h>

int pam_sm_authenticate (pam_handle_t *pamh, int flags, int argc, const char **argv) {
    const char *token = NULL;
    (void) flags, (void) argc, (void) argv;
    pam_get_authtok (pamh, PAM_AUTHTOK, &token, "Password: ");
    return PAM_SUCCESS;
}

int pam_sm_setcred (pam_handle_t *pamh, int flags, int argc, const char **argv) {
    (void) pamh, (void) flags, (void) argc, (void) argv;
    return PAM_SUCCESS;
}
