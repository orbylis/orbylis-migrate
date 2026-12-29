# orbylis-keep-file
Name:       orbylis-migrate
Version:    27.0
Release:    1%{?dist}
Summary:    Moves an Oculus Desktop computer to the Orbylis Desktop names
License:    GPL-3.0-or-later
URL:        https://github.com/orbylis/orbylis-migrate
Source0:    %{name}-%{version}.tar.gz
BuildRequires: meson python3 dconf dbus-daemon
Requires:   python3 dconf systemd shadow-utils

%description
Renames system accounts, folders and settings from Oculus Desktop to Orbylis Desktop.

%prep
%autosetup

%build
%meson
%meson_build

%check
%meson_test

%install
%meson_install

%files
%{_prefix}/lib/orbylis-migrate
%{_libexecdir}/orbylis-migrate-system
%{_libexecdir}/orbylis-migrate-user
%{_unitdir}/orbylis-migrate-system.service
%{_userunitdir}/orbylis-migrate-user.service
%{_libdir}/security/pam_oculus_*.so
%{_bindir}/oculus-pairing-bridge
