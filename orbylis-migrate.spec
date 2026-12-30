# orbylis-keep-file
Name:       orbylis-migrate
Version:    27.0
Release:    %autorelease -b 1
Summary:    Moves an Oculus Desktop computer to Orbylis Desktop
License:    GPL-3.0-or-later
URL:        https://github.com/orbylis/orbylis-migrate
Source0:    %{name}-%{version}.tar.gz

BuildRequires: meson
BuildRequires: gcc
BuildRequires: vala
BuildRequires: systemd-rpm-macros
BuildRequires: pam-devel
BuildRequires: pkgconfig(flatpak)
BuildRequires: pkgconfig(gio-unix-2.0)
BuildRequires: pkgconfig(granite-9)
BuildRequires: pkgconfig(gtk4)
BuildRequires: pkgconfig(json-glib-1.0)
BuildRequires: pkgconfig(libnm)
# Tests
# For the tests of the real installation
BuildRequires: flatpak
BuildRequires: ostree
BuildRequires: dbus-daemon
BuildRequires: dconf
BuildRequires: libsecret
BuildRequires: mutter
BuildRequires: oo7-daemon
BuildRequires: shadow-utils
BuildRequires: xdg-desktop-portal

Requires:   dbus-daemon
Requires:   dconf
Requires:   flatpak
Requires:   oo7-daemon
Requires:   shadow-utils
Requires:   systemd

%description
Moves a computer and its accounts from Oculus Desktop to the Orbylis Desktop
names: system accounts and folders, the installed apps, and each person's
settings, files and saved passwords when they sign in.

%package -n orbylis-upgrade
Summary:    The screen an Oculus Desktop computer upgrades to Orbylis Desktop from
Requires:   %{name}%{?_isa} = %{version}-%{release}
Requires:   bootc
Requires:   mutter
Requires:   ostree
Requires:   polkit
Requires:   rpm-ostree
Requires:   skopeo

%description -n orbylis-upgrade
Downloads Orbylis Desktop and the apps a computer has, and restarts into it.
On the first start of Orbylis Desktop it finishes the move.

%prep
%autosetup

%build
%meson
%meson_build

%check
%meson_test

%install
%meson_install

%post
%systemd_post orbylis-migrate-system.service orbylis-migrate.socket orbylis-migrate-cleanup.service

%files
%license LICENSE
%{_libexecdir}/orbylis-migrate-system
%{_libexecdir}/orbylis-migrate-user
%{_libexecdir}/orbylis-migrate-person
%{_libexecdir}/orbylis-migrate-notice
%{_libexecdir}/orbylis-upgrade-helper
%{_libdir}/security/pam_orbylis_migrate.so
%{_libdir}/security/pam_oculus_*.so
%{_bindir}/oculus-pairing-bridge
%{_unitdir}/orbylis-migrate-accounts.service
%{_unitdir}/orbylis-migrate-system.service
%{_unitdir}/orbylis-migrate.socket
%{_unitdir}/orbylis-migrate@.service
%{_unitdir}/orbylis-migrate-cleanup.service
%{_datadir}/orbylis-migrate/
%config(noreplace) %{_sysconfdir}/xdg/autostart/orbylis-migrate-notice.desktop

%files -n orbylis-upgrade
%license LICENSE
%{_bindir}/org.orbylis.upgrade
%{_libexecdir}/orbylis-upgrade-session
%{_sysusersdir}/orbylis-upgrade.conf
%{_tmpfilesdir}/orbylis-upgrade.conf
%{_datadir}/polkit-1/rules.d/49-orbylis-upgrade.rules
%{_datadir}/orbylis-upgrade/
%changelog
%autochangelog
