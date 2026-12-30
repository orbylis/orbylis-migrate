<!-- orbylis-keep-file -->
# orbylis-migrate

Moves an Oculus Desktop 27.0 computer to Orbylis Desktop 27.0 (design: `docs/adr/0059-upgrade-splash-image.md`). Every
part is safe to run again.

| Part | When | What |
|---|---|---|
| `org.orbylis.upgrade` | in the upgrade image | network, free-space and encryption checks, one progress bar while Orbylis and the apps download, restart. "Not now" goes back |
| `orbylis-upgrade-helper` | the screen's root half, through polkit | `run`, `finish`, `go-back`, `cleanup`, `restart` |
| `org.orbylis.upgrade --first-boot` | first start of Orbylis, before the login screen | installs the downloaded apps, carries Flatpak permissions, hides the old apps |
| `orbylis-migrate-system` | early in the first boot | system accounts (on their own first, with `--accounts`, before `systemd-sysusers`), `/var` and `/etc` folders, settings, units, authselect, AccountsService, app IDs |
| `pam_orbylis_migrate` and `orbylis-migrate@` | a person's first sign-in, with the login screen showing progress | opens their keyring (TPM-sealed key or password), then `orbylis-migrate-user` |
| `orbylis-migrate-cleanup` | after the first sign-in | removes the replaced apps, the old remote and the pin on the Oculus system (`/boot` is 1 GiB: a pinned third system would stop later updates) |
| `orbylis-migrate-notice` | with the desktop | says once which apps have no new version, or that settings did not move |

An app from the Oculus remote becomes the one with the Orbylis id. GNOME Web becomes Web, which took its place on
Oculus Desktop: Web imports its profile when first started, and a dock icon follows.

Old folder names stay as links and old settings stay in place, so going back with `bootc rollback` still works. A
keyring item that was relabelled is not found by the old system.

## The image has to
- install this package and enable `orbylis-migrate-system.service`, `orbylis-migrate.socket` and
  `orbylis-migrate-cleanup.service`
- add `pam_orbylis_migrate.so` to greetd's `auth` and `account` stacks, after `system-auth`
- label `/run/orbylis-migrate.sock` so that the login screen may connect to it
- start `orbylis-upgrade-session --first-boot` while `/var/lib/orbylis-migrate/plan.json` exists, and hold back app
  installs until it is gone

## Testing
`meson test` runs everything, including the screens in a headless mutter and the sign-in service against a real
`oo7-daemon`. With `SPLASH_SHOTS=<folder>` the screen tests also save pictures. `/etc/orbylis-migrate/upgrade.conf`
(`[upgrade] image=`, `flatpakrepo=`) points an upgrade at other sources.

App IDs inside databases are reported in the journal, not rewritten. Online accounts signed in to the old service must
sign in again.
