# orbylis-keep-file
import json
import os
import shutil
import subprocess
import tempfile
import time
import unittest

from orbylis_migrate import names, user

STORE_BINARY = "/usr/libexec/xdg-permission-store"


class Base(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.home = os.path.join(self.temporary.name, "home")
        self.root = os.path.join(self.temporary.name, "root")
        os.makedirs(self.home)
        for program in ("orbylis-dev", "orbylis-pairing-bridge"):
            self.put(os.path.join(self.root, "usr/bin", program))
        self.messages = []

    def tearDown(self):
        self.temporary.cleanup()

    def put(self, path, text=""):
        full = os.path.join(self.home, path)
        os.makedirs(os.path.dirname(full), exist_ok=True)
        with open(full, "w") as handle:
            handle.write(text)
        return full

    def read(self, path):
        with open(os.path.join(self.home, path)) as handle:
            return handle.read()

    def at(self, path):
        return os.path.join(self.home, path)

    def person(self, run=subprocess.run, **environ):
        return user.User(self.home, self.root, run=run, log=self.messages.append, environ=environ)


class Names(unittest.TestCase):
    def test_identifiers(self):
        self.assertEqual(names.identifiers("com.oculusdesktop.web.WebApp_1.desktop"), "org.orbylis.web.WebApp_1.desktop")
        self.assertEqual(names.identifiers("/com/oculusdesktop/terminal/"), "/org/orbylis/terminal/")
        self.assertEqual(names.identifiers("com.oculusdesktop.wingpanel"), "org.orbylis.panel")
        self.assertEqual(names.identifiers("/io/elementary/desktop/quick-settings/"), "/org/orbylis/desktop/quick-settings/")
        self.assertEqual(names.identifiers("io.elementary.appcenter.settings"), "org.orbylis.appcenter.settings")
        self.assertEqual(names.identifiers("io.elementary.stylesheet.mint"), "io.elementary.stylesheet.mint")

    def test_the_persons_own_words_stay(self):
        exists = names.Exists("/nonexistent")
        for text in ("my oculus-rift notes", "/home/ada/oculus-desktop/file", "'/usr/share/oculus-mine.png'"):
            self.assertEqual(names.references(text, exists), text)


class Files(Base):
    def test_folders_move_and_old_names_still_work(self):
        self.put(".config/oculus-pairing/apps.json", '{"com.oculusdesktop.web": 1}')
        self.put(".local/share/oculus-web/places.sqlite", "x")
        self.put(".var/app/com.oculusdesktop.stamp/data/oculus-stamp/mail", "m")
        self.put(".cache/oculus-web/c", "c")
        person = self.person()
        person.folders()
        person.own_files()
        self.assertEqual(self.read(".config/orbylis-pairing/apps.json"), '{"org.orbylis.web": 1}')
        self.assertEqual(self.read(".local/share/oculus-web/places.sqlite"), "x")
        self.assertEqual(self.read(".var/app/org.orbylis.stamp/data/orbylis-stamp/mail"), "m")
        self.assertTrue(os.path.islink(self.at(".var/app/com.oculusdesktop.stamp")))
        self.assertFalse(os.path.lexists(self.at(".cache/oculus-web")))

    def test_launchers_defaults_and_keys(self):
        self.put(".config/autostart/com.oculusdesktop.onboarding.desktop", "Exec=com.oculusdesktop.onboarding\n")
        self.put(".config/mimeapps.list", "text/html=com.oculusdesktop.web.desktop\n")
        self.put(".local/share/flatpak/overrides/com.oculusdesktop.stamp", "[Context]\n")
        self.put(".ssh/oculus-pair", "key")
        self.put(".ssh/authorized_keys", 'command="oculus-pairing-bridge x" ssh-ed25519 AAAA me@oculus-laptop\n')
        person = self.person()
        person.launchers()
        person.ssh()
        self.assertEqual(self.read(".config/autostart/org.orbylis.onboarding.desktop"), "Exec=org.orbylis.onboarding\n")
        self.assertEqual(self.read(".config/mimeapps.list"), "text/html=org.orbylis.web.desktop\n")
        self.assertTrue(os.path.exists(self.at(".local/share/flatpak/overrides/org.orbylis.stamp")))
        self.assertEqual(self.read(".ssh/orbylis-pair"), "key")
        self.assertIn('command="orbylis-pairing-bridge x" ssh-ed25519 AAAA me@oculus-laptop',
                      self.read(".ssh/authorized_keys"))


@unittest.skipUnless(shutil.which("dconf") and shutil.which("dbus-run-session"), "needs dconf")
class Settings(Base):
    def test_settings_are_copied_and_values_renamed(self):
        script = """
import subprocess, sys
from orbylis_migrate import user
def write(key, value): subprocess.run(["dconf", "write", key, value], check=True)
def read(key): return subprocess.run(["dconf", "read", key], capture_output=True, text=True).stdout.strip()
write("/com/oculusdesktop/terminal/font", "'Mono 11'")
write("/com/oculusdesktop/web/homepage", "'old'")
write("/org/orbylis/web/homepage", "'already chosen'")
write("/io/elementary/desktop/quick-settings/show-a11y", "true")
write("/io/elementary/dock/launchers", "['com.oculusdesktop.web.desktop']")
write("/org/gnome/desktop/wm/custom-command", "'oculus-dev shell'")
write("/com/oculusdesktop/notifications/applications/a/bubbles", "false")
write("/io/elementary/notifications/applications/a/bubbles", "true")
person = user.User(sys.argv[1], sys.argv[2], log=print)
person.dconf()
person.dconf()
assert read("/org/orbylis/terminal/font") == "'Mono 11'", read("/org/orbylis/terminal/font")
assert read("/com/oculusdesktop/terminal/font") == "'Mono 11'", "old value gone"
assert read("/org/orbylis/web/homepage") == "'already chosen'"
assert read("/org/orbylis/desktop/quick-settings/show-a11y") == "true"
assert read("/org/orbylis/dock/launchers") == "['org.orbylis.web.desktop']", read("/org/orbylis/dock/launchers")
assert read("/org/gnome/desktop/wm/custom-command") == "'orbylis-dev shell'"
assert read("/org/orbylis/notifications/applications/a/bubbles") == "false"
"""
        run = os.path.join(self.temporary.name, "run")
        os.mkdir(run, 0o700)
        environment = dict(os.environ, HOME=self.home, XDG_CONFIG_HOME=self.at(".config"), XDG_RUNTIME_DIR=run)
        environment.pop("DBUS_SESSION_BUS_ADDRESS", None)
        environment.pop("DCONF_PROFILE", None)
        result = subprocess.run(["dbus-run-session", "--", "python3", "-c", script, self.home, self.root],
                                env=environment, capture_output=True, text=True, timeout=60)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)


@unittest.skipUnless(os.path.exists(STORE_BINARY) and shutil.which("dbus-daemon") and shutil.which("busctl"),
                     "needs the permission store")
class Permissions(Base):
    def test_permissions_are_given_to_the_new_app_id(self):
        run = os.path.join(self.temporary.name, "run")
        os.mkdir(run, 0o700)
        environment = dict(os.environ, HOME=self.home, XDG_DATA_HOME=self.at(".local/share"), XDG_RUNTIME_DIR=run)
        bus = subprocess.Popen(["dbus-daemon", "--session", "--nofork", "--print-address",
                                "--address=unix:path=%s/bus" % run], stdout=subprocess.PIPE, env=environment, text=True)
        self.addCleanup(bus.wait)
        self.addCleanup(bus.stdout.close)
        self.addCleanup(bus.kill)
        environment["DBUS_SESSION_BUS_ADDRESS"] = bus.stdout.readline().strip()
        store = subprocess.Popen([STORE_BINARY], env=environment, stderr=subprocess.DEVNULL)
        self.addCleanup(store.wait)
        self.addCleanup(store.kill)
        time.sleep(1)

        def call(argv, **options):
            return subprocess.run(argv, env=environment, **options)

        person = self.person(run=call)
        self.assertIsNotNone(person.call("call", *user.STORE, "SetPermission", "sbssas", "notifications", "true",
                                         "notification", "com.oculusdesktop.web", "1", "yes"))
        for _ in range(50):
            if os.path.exists(self.at(".local/share/flatpak/db/notifications")):
                break
            time.sleep(0.1)
        person.permissions()
        found = person.call("call", *user.STORE, "Lookup", "ss", "notifications", "notification")
        self.assertEqual(found["data"][0]["org.orbylis.web"], ["yes"])


class Keyring(Base):
    def keyring(self, locked=()):
        items = {"/item/1": {"xdg:schema": "com.oculusdesktop.Passkey", "rp-id": "example.com"},
                 "/item/2": {"xdg:schema": "org.epiphany.FormPassword",
                             "username_field": "org.gnome.Epiphany.HTTPAuthCredentials.Username"}}
        self.written = {}

        def run(argv, **options):
            arguments = argv[3:]
            if "SearchItems" in arguments:
                schema = arguments[-1]
                found = [path for path, a in items.items() if a["xdg:schema"] == schema]
                answer = {"data": [found, list(locked)]}
            elif arguments[0] == "get-property":
                answer = {"data": items[arguments[2]]}
            else:
                pairs = arguments[arguments.index("a{ss}") + 2:]
                self.written[arguments[2]] = dict(zip(pairs[::2], pairs[1::2]))
                answer = {}
            return subprocess.CompletedProcess(argv, 0, json.dumps(answer) if answer else "", "")

        return run

    def test_items_are_relabelled(self):
        self.person(run=self.keyring()).secrets()
        self.assertEqual(self.written["/item/1"]["xdg:schema"], "org.orbylis.Passkey")
        self.assertEqual(self.written["/item/2"]["username_field"], "org.orbylis.web.HTTPAuthCredentials.Username")

    def test_a_locked_keyring_is_left_for_next_time(self):
        person = self.person(run=self.keyring(locked=["/item/9"]))
        for step in ("folders", "launchers", "ssh", "own_files", "dconf", "permissions"):
            self.put(".local/state/orbylis-migrate/%s.done" % step)
        self.assertEqual(person.migrate(), 1)
        self.assertFalse(os.path.exists(self.at(".local/state/orbylis-migrate/secrets.done")))


if __name__ == "__main__":
    unittest.main()
