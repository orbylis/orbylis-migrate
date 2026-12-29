# orbylis-keep-file
"""The part that runs as root early in the first Orbylis boot, before systemd-sysusers and systemd-tmpfiles:
otherwise those would make new, empty accounts and folders next to the old ones."""
import argparse
import os
import subprocess
import sys

from . import files, names

# Text files services keep that name apps by their id
STATE_SUFFIXES = (".json", ".ini", ".conf", ".keyfile", ".list", ".txt", ".policy", "")


class System:
    def __init__(self, root="/", run=subprocess.run, log=None):
        self.root = root
        self.run = run
        self.log = log or (lambda message: print("orbylis-migrate:", message, file=sys.stderr))
        self.exists = names.Exists(root)
        self.failed = False
        self.moved = []

    def move_failed(self, message):
        if message.startswith("could not move"):
            self.failed = True
        self.log(message)

    def path(self, *parts):
        return os.path.join(self.root, *parts)

    def command(self, argv):
        if self.run(argv).returncode != 0:
            self.failed = True
            self.log("failed: " + " ".join(argv))

    def accounts(self):
        """Renames our system users and groups in place, so they keep their numbers and therefore their files."""
        for database, tool, flag in (("etc/group", "groupmod", "-n"), ("etc/passwd", "usermod", "-l")):
            if not os.path.exists(self.path(database)):
                continue
            with open(self.path(database), encoding="utf-8") as handle:
                entries = [line.rstrip("\n").split(":") for line in handle]
            present = [entry[0] for entry in entries]
            homes = {e[0]: e[5] for e in entries if tool == "usermod" and len(e) > 5}
            for old in present:
                if not old.startswith("oculus-"):
                    continue
                new = "orbylis-" + old[len("oculus-"):]
                if new in present:
                    self.log("both accounts exist, left alone: %s and %s" % (old, new))
                    continue
                prefix = [] if self.root == "/" else ["--prefix", self.root]
                # The home folder is only renamed in the record here; folders() moves it
                home = homes.get(old, "")
                moved = ["-d", home.replace("/oculus", "/orbylis")] if "/oculus" in home else []
                self.command([tool] + prefix + [flag, new] + moved + [old])

    def folders(self):
        for base in ("var/lib", "var/cache", "var/log", "var/spool", "var/lib/waydroid", "etc"):
            self.moved += files.rename_children(self.path(base), True, self.move_failed)

    def configuration(self):
        """Settings files written on this computer, under /etc. A file the old image shipped and nobody touched is
        already gone from the new /etc."""
        entries = []
        for directory, folders, names_ in os.walk(self.path("etc")):
            relative = os.path.relpath(directory, self.path("etc"))
            if relative.startswith(("systemd", "authselect")):
                continue
            entries += [os.path.join(directory, n) for n in folders + names_ if "oculus" in n]
        # Deepest first, so a folder is renamed after what is in it
        for old in sorted(entries, key=len, reverse=True):
            new = os.path.join(os.path.dirname(old), os.path.basename(old).replace("com.oculusdesktop", "org.orbylis")
                               .replace("oculus", "orbylis"))
            if os.path.islink(old):
                continue
            if os.path.exists(new) and not os.path.isdir(new):
                self.log("the new image ships its own, left alone: " + old)
                continue
            if files.move(old, new, False, self.move_failed):
                self.moved.append(new)
        for base in self.moved:
            if base.startswith(self.path("etc") + os.sep):
                for path in ([base] if os.path.isfile(base) else files.walk_files(base)):
                    files.rewrite(path, lambda text: names.references(text, self.exists))

    def units(self):
        """Units the person enabled or masked, and their drop-ins."""
        for scope in ("system", "user"):
            top = self.path("etc/systemd", scope)
            if not os.path.isdir(top):
                continue
            entries = []
            for directory, folders, names_ in os.walk(top):
                entries += [os.path.join(directory, n) for n in folders + names_ if "oculus" in n]
            for old in sorted(entries, key=len, reverse=True):
                new = os.path.join(os.path.dirname(old), names.identifiers(os.path.basename(old)).replace("oculus", "orbylis"))
                if os.path.lexists(new):
                    continue
                if not os.path.islink(old):
                    os.rename(old, new)
                    continue
                target = os.readlink(old)
                if target == "/dev/null":
                    os.symlink(target, new)
                else:
                    unit = os.path.join("usr/lib/systemd", scope, os.path.basename(new))
                    if not self.exists.path(unit):
                        continue
                    os.symlink("/" + unit, new)
                os.unlink(old)

    def authselect(self):
        configured = self.path("etc/authselect/authselect.conf")
        if not os.path.exists(configured):
            return
        with open(configured, encoding="utf-8") as handle:
            lines = handle.read().split()
        if lines and lines[0] == "custom/oculus" and self.exists.path("etc/authselect/custom/orbylis"):
            self.command(["authselect", "select", "custom/orbylis", *lines[1:], "--force"])

    def account_records(self):
        folder = self.path("var/lib/AccountsService/users")
        for path in files.walk_files(folder):
            files.rewrite(path, lambda text: names.references(text, self.exists))

    def state(self):
        """App ids recorded by our services (grants, allow lists). Databases are reported, not edited."""
        base = self.path("var/lib")
        if not os.path.isdir(base):
            return
        for name in os.listdir(base):
            if not name.startswith("orbylis") or os.path.islink(os.path.join(base, name)):
                continue
            for path in files.walk_files(os.path.join(base, name)):
                new = os.path.join(os.path.dirname(path), names.identifiers(os.path.basename(path)))
                if new != path and files.move(path, new, False, self.log):
                    path = new
                if os.path.splitext(path)[1] in STATE_SUFFIXES:
                    files.rewrite(path, names.identifiers)
                elif os.path.isfile(path):
                    with open(path, "rb") as handle:
                        if b"com.oculusdesktop." in handle.read(files.LIMIT):
                            self.log("still names old app ids: " + path)

    def relabel(self):
        if self.moved and os.path.exists(self.path("usr/sbin/restorecon")):
            self.command(["restorecon", "-RF", *self.moved])

    def migrate(self):
        stamp = self.path("etc/orbylis-migrate/system.done")
        # The stamp is in /etc, which each deployment has its own copy of: after a rollback it runs again
        if os.path.exists(stamp):
            return 0
        for step in (self.accounts, self.folders, self.configuration, self.units, self.authselect,
                     self.account_records, self.state, self.relabel):
            try:
                step()
            except OSError as error:
                self.failed = True
                self.log("%s: %s" % (step.__name__, error))
        if self.failed:
            return 1
        os.makedirs(os.path.dirname(stamp), exist_ok=True)
        open(stamp, "w").close()
        return 0


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", default="/")
    return System(parser.parse_args(argv).root).migrate()
