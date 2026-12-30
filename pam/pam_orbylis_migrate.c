/* SPDX-License-Identifier: GPL-3.0-or-later
 * SPDX-FileCopyrightText: 2026 Orbylis Desktop Project
 *
 * Holds the login screen while a person's Oculus Desktop settings and files are moved (ADR 0059). Only for greetd:
 *
 *     auth     optional pam_orbylis_migrate.so    (after system-auth: keeps the password)
 *     account  optional pam_orbylis_migrate.so    (after system-auth: the home folder is open by then)
 *
 * The service's progress reaches the login screen as info messages "orbylis-migrate:LINE". Its one question, the
 * password after a fingerprint sign-in on a computer without a TPM, is the hidden prompt "orbylis-migrate?:password".
 * The module only ever returns PAM_IGNORE: a move that fails must not keep anyone out. */
#define _GNU_SOURCE
#include <security/pam_ext.h>
#include <security/pam_modules.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <sys/un.h>
#include <syslog.h>
#include <unistd.h>

#ifndef SOCKET_PATH
#define SOCKET_PATH "/run/orbylis-migrate.sock"
#endif
#define DATA "pam_orbylis_migrate_password"
/* How long the service may be silent before the login goes ahead without it */
#define SILENCE_SECONDS 180

static void forget (pam_handle_t *pamh, void *data, int status) {
    (void) pamh;
    (void) status;
    if (data) {
        explicit_bzero (data, strlen (data));
        free (data);
    }
}

int pam_sm_authenticate (pam_handle_t *pamh, int flags, int argc, const char **argv) {
    const void *password = NULL;
    (void) flags, (void) argc, (void) argv;
    if (pam_get_item (pamh, PAM_AUTHTOK, &password) == PAM_SUCCESS && password && !strchr (password, '\n')) {
        char *copy = strdup (password);
        if (copy && pam_set_data (pamh, DATA, copy, forget) != PAM_SUCCESS) {
            forget (pamh, copy, 0);
        }
    }
    return PAM_IGNORE;
}

static int send_line (int fd, const char *text) {
    size_t length = strlen (text);
    return send (fd, text, length, MSG_NOSIGNAL) == (ssize_t) length && send (fd, "\n", 1, MSG_NOSIGNAL) == 1;
}

int pam_sm_acct_mgmt (pam_handle_t *pamh, int flags, int argc, const char **argv) {
    const char *user = NULL;
    const void *password = NULL;
    (void) flags, (void) argc, (void) argv;
    if (pam_get_user (pamh, &user, NULL) != PAM_SUCCESS || !user || strchr (user, '\n')) {
        return PAM_IGNORE;
    }
    if (pam_get_data (pamh, DATA, &password) != PAM_SUCCESS || !password) {
        password = "";
    }

    struct sockaddr_un address = { .sun_family = AF_UNIX, .sun_path = SOCKET_PATH };
    struct timeval silence = { .tv_sec = SILENCE_SECONDS };
    int fd = socket (AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
    if (fd < 0 || connect (fd, (struct sockaddr *) &address, sizeof address) != 0) {
        pam_syslog (pamh, LOG_WARNING, "cannot reach orbylis-migrate: %m");
        if (fd >= 0) {
            close (fd);
        }
        return PAM_IGNORE;
    }
    setsockopt (fd, SOL_SOCKET, SO_RCVTIMEO, &silence, sizeof silence);

    FILE *replies = fdopen (fd, "r");
    if (!replies) {
        close (fd);
        return PAM_IGNORE;
    }
    char line[512];
    if (send_line (fd, user) && send_line (fd, password)) {
        while (fgets (line, sizeof line, replies)) {
            line[strcspn (line, "\n")] = '\0';
            if (strncmp (line, "state ", 6) == 0 || strncmp (line, "progress ", 9) == 0) {
                pam_info (pamh, "orbylis-migrate:%s", line);
            } else if (strcmp (line, "ask password") == 0) {
                char *answer = NULL;
                /* An empty answer goes on without the keyring */
                if (pam_prompt (pamh, PAM_PROMPT_ECHO_OFF, &answer, "orbylis-migrate?:password") != PAM_SUCCESS) {
                    answer = NULL;
                }
                int sent = send_line (fd, answer ? answer : "");
                if (answer) {
                    explicit_bzero (answer, strlen (answer));
                    free (answer);
                }
                if (!sent) {
                    break;
                }
            } else {
                break;  /* "skip", "done" or "failed ..." */
            }
        }
    }
    fclose (replies);
    return PAM_IGNORE;
}

int pam_sm_setcred (pam_handle_t *pamh, int flags, int argc, const char **argv) {
    (void) pamh, (void) flags, (void) argc, (void) argv;
    return PAM_IGNORE;
}
