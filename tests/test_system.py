# orbylis-keep-file
import errno
import os
import subprocess
import tempfile
import unittest
from unittest import mock

from orbylis_migrate import system


class Base(unittest.TestCase):
    def setUp(self):
        self.temporary = tempfile.TemporaryDirectory()
        self.root = self.temporary.name
        self.commands, self.messages = [], []

    def tearDown(self):
        self.temporary.cleanup()

    def put(self, path, text=""):
        full = os.path.join(self.root, path)
        os.makedirs(os.path.dirname(full), exist_ok=True)
        with open(full, "w") as handle:
            handle.write(text)
        return full

    def read(self, path):
        with open(os.path.join(self.root, path)) as handle:
            return handle.read()

    def at(self, path):
        return os.path.join(self.root, path)

    def run_command(self, argv):
        self.commands.append(argv)
        return subprocess.CompletedProcess(argv, 0)

    def migration(self):
        return system.System(self.root, run=self.run_command, log=self.messages.append)


class SystemMigration(Base):
    def test_accounts_keep_their_numbers(self):
        self.put("etc/group", "root:x:0:\noculus-rgb:x:970:oculus-lighting\n")
        self.put("etc/passwd", "root:x:0:0::/root:/bin/sh\noculus-lighting:x:971:971::/var/lib/oculus-lighting:/bin/sh\n")
        self.migration().accounts()
        prefix = ["--prefix", self.root]
        self.assertEqual(self.commands, [["groupmod", *prefix, "-n", "orbylis-rgb", "oculus-rgb"],
                                         ["usermod", *prefix, "-l", "orbylis-lighting", "-d", "/var/lib/orbylis-lighting",
                                          "oculus-lighting"]])

    def test_an_account_already_there_is_left_alone(self):
        self.put("etc/group", "oculus-rgb:x:970:\norbylis-rgb:x:969:\n")
        self.migration().accounts()
        self.assertEqual(self.commands, [])
        self.assertIn("both accounts exist", self.messages[0])

    def test_state_folder_moves_and_the_old_name_still_works(self):
        self.put("var/lib/oculus-pairing/devices.json", "{}")
        os.makedirs(self.at("var/lib/orbylis-pairing"))  # tmpfiles made it, empty
        self.migration().folders()
        self.assertEqual(os.readlink(self.at("var/lib/oculus-pairing")), "orbylis-pairing")
        self.assertEqual(self.read("var/lib/oculus-pairing/devices.json"), "{}")

    def test_two_folders_with_content_are_both_kept(self):
        self.put("var/lib/oculus-family/a", "1")
        self.put("var/lib/orbylis-family/b", "2")
        self.migration().folders()
        self.assertEqual(self.read("var/lib/oculus-family/a"), "1")
        self.assertIn("both exist", self.messages[0])

    def test_runtime_written_configuration(self):
        self.put("usr/libexec/orbylis-pin")
        self.put("etc/polkit-1/rules.d/47-oculus-family.rules",
                 'action == "com.oculusdesktop.Family1.manage"; run("oculus-pin"); // oculus-mine')
        self.migration().configuration()
        self.assertEqual(self.read("etc/polkit-1/rules.d/47-orbylis-family.rules"),
                         'action == "org.orbylis.Family1.manage"; run("orbylis-pin"); // oculus-mine')

    def test_a_file_the_new_image_ships_wins(self):
        self.put("etc/flatpak/remotes.d/oculus.flatpakrepo", "old")
        self.put("etc/flatpak/remotes.d/orbylis.flatpakrepo", "new")
        self.migration().configuration()
        self.assertEqual(self.read("etc/flatpak/remotes.d/orbylis.flatpakrepo"), "new")

    def test_masked_and_enabled_units(self):
        self.put("usr/lib/systemd/system/orbylis-boot-menu.service")
        os.makedirs(self.at("etc/systemd/system/multi-user.target.wants"))
        os.symlink("/dev/null", self.at("etc/systemd/system/oculus-home-space.timer"))
        os.symlink("/usr/lib/systemd/system/oculus-boot-menu.service",
                   self.at("etc/systemd/system/multi-user.target.wants/oculus-boot-menu.service"))
        self.put("etc/systemd/system/oculus-boot-good.service.d/mine.conf", "[Service]")
        self.migration().units()
        self.assertEqual(os.readlink(self.at("etc/systemd/system/orbylis-home-space.timer")), "/dev/null")
        self.assertEqual(os.readlink(self.at("etc/systemd/system/multi-user.target.wants/orbylis-boot-menu.service")),
                         "/usr/lib/systemd/system/orbylis-boot-menu.service")
        self.assertEqual(self.read("etc/systemd/system/orbylis-boot-good.service.d/mine.conf"), "[Service]")
        self.assertFalse(os.path.lexists(self.at("etc/systemd/system/oculus-home-space.timer")))

    def test_sign_in_profile_keeps_its_features(self):
        self.put("etc/authselect/authselect.conf", "custom/oculus\nwith-fingerprint\n")
        os.makedirs(self.at("etc/authselect/custom/orbylis"))
        self.migration().authselect()
        self.assertEqual(self.commands, [["authselect", "select", "custom/orbylis", "with-fingerprint", "--force"]])

    def test_account_pictures_and_service_records(self):
        self.put("var/lib/AccountsService/users/ada", "[io.elementary.pantheon.AccountsService]\nPrefersColorScheme=1\n")
        self.put("var/lib/orbylis-services/grants/com.oculusdesktop.web.json", '{"app": "com.oculusdesktop.web"}')
        self.put("var/lib/orbylis-services/activity.db", "\0com.oculusdesktop.web")
        migration = self.migration()
        migration.account_records()
        migration.state()
        self.assertIn("[org.orbylis.pantheon.AccountsService]", self.read("var/lib/AccountsService/users/ada"))
        self.assertEqual(self.read("var/lib/orbylis-services/grants/org.orbylis.web.json"), '{"app": "org.orbylis.web"}')
        self.assertIn("activity.db", self.messages[0])

    def test_a_whole_run_is_stamped_and_not_repeated(self):
        self.put("etc/group", "oculus-rgb:x:970:\n")
        self.put("var/lib/oculus/x", "1")
        self.assertEqual(self.migration().migrate(), 0)
        self.assertTrue(os.path.exists(self.at("etc/orbylis-migrate/system.done")))
        self.commands.clear()
        self.assertEqual(self.migration().migrate(), 0)
        self.assertEqual(self.commands, [])

    def test_a_folder_the_kernel_will_not_rename_is_copied(self):
        self.put("etc/oculus/a.conf", "1")

        def refuse(old, new):
            raise OSError(errno.EXDEV, "cross-device")

        with mock.patch("os.rename", refuse):
            self.migration().folders()
        self.assertEqual(self.read("etc/orbylis/a.conf"), "1")
        self.assertEqual(os.readlink(self.at("etc/oculus")), "orbylis")

    def test_a_failed_command_is_tried_again_next_boot(self):
        self.put("etc/group", "oculus-rgb:x:970:\n")
        migration = system.System(self.root, run=lambda argv: subprocess.CompletedProcess(argv, 1),
                                  log=self.messages.append)
        self.assertEqual(migration.migrate(), 1)
        self.assertFalse(os.path.exists(self.at("etc/orbylis-migrate/system.done")))


if __name__ == "__main__":
    unittest.main()
