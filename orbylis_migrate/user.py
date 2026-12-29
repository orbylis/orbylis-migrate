# orbylis-keep-file
"""The part that runs as each person when they first sign in, before their session's programs start."""
import argparse
import json
import os
import subprocess
import sys

from . import files, names

# Our keyring item types, and the browser's saved logins (whose field names changed)
SECRET_SCHEMAS = ("com.oculusdesktop.Passkey", "com.oculusdesktop.Models.ProviderKey",
                  "com.oculusdesktop.containers.Registry", "com.oculusdesktop.keyring", "org.epiphany.FormPassword")
SECRETS = "org.freedesktop.secrets"
STORE = ("org.freedesktop.impl.portal.PermissionStore", "/org/freedesktop/impl/portal/PermissionStore",
         "org.freedesktop.impl.portal.PermissionStore")


def attribute(value):
    value = value.replace("org.gnome.Epiphany.HTTPAuthCredentials.", "org.orbylis.web.HTTPAuthCredentials.")
    return names.identifiers(value)


class User:
    def __init__(self, home=None, root="/", run=subprocess.run, log=None, environ=os.environ):
        self.home = home or os.path.expanduser("~")
        self.run = run
        self.log = log or (lambda message: print("orbylis-migrate:", message, file=sys.stderr))
        self.exists = names.Exists(root)
        self.config = environ.get("XDG_CONFIG_HOME") or os.path.join(self.home, ".config")
        self.data = environ.get("XDG_DATA_HOME") or os.path.join(self.home, ".local/share")
        self.state = environ.get("XDG_STATE_HOME") or os.path.join(self.home, ".local/state")
        self.cache = environ.get("XDG_CACHE_HOME") or os.path.join(self.home, ".cache")

    def change(self, text):
        return names.references(text, self.exists)

    def call(self, *argv):
        """busctl's JSON answer, or None if the call failed."""
        result = self.run(["busctl", "--user", "--json=short", *argv], capture_output=True, text=True)
        if result.returncode != 0:
            return None
        return json.loads(result.stdout) if result.stdout.strip() else {}

    # Folders and files

    def folders(self):
        for base in (self.config, self.data, self.state):
            files.rename_children(base, True, self.log)
        files.rename_children(self.cache, False, self.log)
        sandboxes = os.path.join(self.home, ".var/app")
        files.rename_children(sandboxes, True, self.log)
        if os.path.isdir(sandboxes):
            for app in os.listdir(sandboxes):
                top = os.path.join(sandboxes, app)
                if not os.path.islink(top):
                    for inner in ("config", "data", ".local/state", "cache"):
                        files.rename_children(os.path.join(top, inner), inner != "cache", self.log)

    def launchers(self):
        """Files that name apps and programs: launchers, autostart, defaults, overrides, units, key setup."""
        folders = [os.path.join(self.config, n) for n in ("autostart", "systemd/user", "environment.d", "plank")]
        folders += [os.path.join(self.data, n) for n in
                    ("applications", "xdg-desktop-portal", "icons", "flatpak/overrides", "dbus-1/services")]
        for folder in folders:
            entries = []
            for directory, inside, names_ in os.walk(folder):
                entries += [os.path.join(directory, n) for n in inside + names_]
            for old in sorted(entries, key=len, reverse=True):
                new = os.path.join(os.path.dirname(old), names.filename(os.path.basename(old)))
                if new != old and not os.path.lexists(new):
                    if os.path.islink(old):
                        os.symlink(self.change(os.readlink(old)), new)
                        os.unlink(old)
                    else:
                        os.rename(old, new)
            for path in files.walk_files(folder):
                files.rewrite(path, self.change)
        for path in (os.path.join(self.config, "mimeapps.list"), os.path.join(self.data, "applications/mimeapps.list")):
            files.rewrite(path, self.change)

    def ssh(self):
        folder = os.path.join(self.home, ".ssh")
        files.rename_children(folder, True, self.log)
        for name in ("config", "authorized_keys"):
            files.rewrite(os.path.join(folder, name), self.change)

    def own_files(self):
        """App ids inside the settings files of our own folders."""
        for base in (self.config, self.data, self.state):
            if not os.path.isdir(base):
                continue
            for name in os.listdir(base):
                top = os.path.join(base, name)
                if name.startswith(("orbylis", "org.orbylis.")) and not os.path.islink(top):
                    for path in files.walk_files(top):
                        if path.endswith((".json", ".ini", ".conf", ".keyfile")):
                            files.rewrite(path, names.identifiers)

    # Settings

    def dconf(self):
        """Copies settings to their new places, without replacing any already made there. The old ones stay for a
        rolled-back system."""
        result = self.run(["dconf", "dump", "/"], capture_output=True, text=True)
        if result.returncode != 0:
            raise OSError("dconf dump failed")
        values, folder = {}, "/"
        for line in result.stdout.splitlines():
            if line.startswith("[") and line.endswith("]"):
                inner = line[1:-1]
                folder = "/" if inner == "/" else "/%s/" % inner
            elif "=" in line:
                key, value = line.split("=", 1)
                values[folder + key] = value
        # Where two old places became one, our own is the later choice, so it is written last
        for key, value in sorted(values.items(), key=lambda item: item[0].startswith("/com/oculusdesktop/")):
            new_key, new_value = names.identifiers(key), self.change(value)
            if new_key != key and new_key in values:
                continue
            if (new_key, new_value) != (key, value):
                if self.run(["dconf", "write", new_key, new_value]).returncode != 0:
                    raise OSError("dconf write failed: " + new_key)

    def permissions(self):
        """What the person allowed each app to do."""
        tables = os.path.join(self.data, "flatpak/db")
        for table in sorted(os.listdir(tables)) if os.path.isdir(tables) else []:
            listed = self.call("call", *STORE, "List", "s", table)
            if listed is None:
                raise OSError("could not read permissions: " + table)
            for item in listed["data"][0]:
                found = self.call("call", *STORE, "Lookup", "ss", table, item)
                if found is None:
                    raise OSError("could not read permissions: %s %s" % (table, item))
                new_item = names.identifiers(item)
                for app, granted in found["data"][0].items():
                    new_app = names.identifiers(app)
                    if (new_item, new_app) == (item, app):
                        continue
                    if self.call("call", *STORE, "SetPermission", "sbssas", table, "true", new_item, new_app,
                                 str(len(granted)), *granted) is None:
                        raise OSError("could not write permissions: %s %s" % (table, new_item))

    def secrets(self):
        """Relabels keyring items. A locked keyring leaves the step to the next sign-in."""
        for schema in SECRET_SCHEMAS:
            found = self.call("call", SECRETS, "/org/freedesktop/secrets", "org.freedesktop.Secret.Service",
                              "SearchItems", "a{ss}", "1", "xdg:schema", schema)
            if found is None:
                raise OSError("the keyring did not answer")
            unlocked, locked = found["data"]
            if locked:
                raise OSError("the keyring is locked")
            for item in unlocked:
                read = self.call("get-property", SECRETS, item, "org.freedesktop.Secret.Item", "Attributes")
                if read is None:
                    raise OSError("could not read " + item)
                old = read["data"]
                new = {key: attribute(value) for key, value in old.items()}
                if new != old:
                    pairs = [part for pair in new.items() for part in pair]
                    if self.call("set-property", SECRETS, item, "org.freedesktop.Secret.Item", "Attributes", "a{ss}",
                                 str(len(new)), *pairs) is None:
                        raise OSError("could not relabel " + item)

    def migrate(self):
        done = os.path.join(self.state, "orbylis-migrate")
        failed = False
        for step in (self.folders, self.launchers, self.ssh, self.own_files, self.dconf, self.permissions, self.secrets):
            stamp = os.path.join(done, step.__name__ + ".done")
            if os.path.exists(stamp):
                continue
            try:
                step()
            except (OSError, ValueError, KeyError) as error:
                failed = True
                self.log("%s: %s" % (step.__name__, error))
                continue
            os.makedirs(done, exist_ok=True)
            open(stamp, "w").close()
        return 1 if failed else 0


def main(argv=None):
    argparse.ArgumentParser(description=__doc__).parse_args(argv)
    return User().migrate()
