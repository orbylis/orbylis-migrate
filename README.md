<!-- orbylis-keep-file -->
# orbylis-migrate

Moves an Oculus Desktop 27.0 computer and its accounts to the Orbylis Desktop names. It is safe to run again.

| Part | When | What |
|---|---|---|
| `orbylis-migrate-system` | early in the first boot, before `systemd-sysusers` and `systemd-tmpfiles` | system accounts, `/var` and `/etc` folders, locally written settings, enabled and masked units, the authselect profile, AccountsService records, app IDs in service state |
| `orbylis-migrate-user` | at each person's first sign-in | XDG and Flatpak app folders, autostart, default apps, overrides, SSH pairing files, dconf settings, portal permissions, keyring labels |

Old folder names stay as links and old settings stay in place, so `bootc rollback` still works. A keyring item that was
relabelled is not found by the old system.

## What the rest of the upgrade has to do
- os-image: install this package and enable both units in the system and user presets.
- The bridge image must not switch while a disk is being encrypted (`oculus.encrypt` on the kernel command line, or a
  file in the disk helper's pending folder): the new initramfs does not read the old argument.
- Online accounts signed in to the old service must sign in again.

## Not covered
- App IDs inside databases are reported in the journal, not rewritten.
- Tried only against made-up folders and private message buses; it still has to run on a real upgrade in a VM.
