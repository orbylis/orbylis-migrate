# orbylis-keep-file
project('orbylis-migrate', 'vala', 'c', version: '27.0', license: 'GPL-3.0-or-later', meson_version: '>= 0.64')

prefix = get_option('prefix')
libexecdir = prefix / get_option('libexecdir')
libdir = prefix / get_option('libdir')

add_project_arguments('-D_GNU_SOURCE', '-DGETTEXT_PACKAGE="orbylis-migrate"', language: 'c')
add_project_arguments('--vapidir', meson.current_build_dir(), language: 'vala')

gnome = import('gnome')
valac = meson.get_compiler('vala')
glib = [
    dependency('glib-2.0', version: '>= 2.80'),
    dependency('gobject-2.0'),
    dependency('gio-2.0'),
    dependency('gio-unix-2.0'),
    dependency('json-glib-1.0'),
    valac.find_library('posix'),
]

resources = gnome.compile_resources('resources', 'data/migrate.gresource.xml', source_dir: 'data')

# libflatpak ships no Vala bindings: make them from its introspection data
flatpak = dependency('flatpak', version: '>= 1.16')
vapigen = find_program('vapigen')
gir = flatpak.get_variable(pkgconfig: 'prefix') / 'share' / 'gir-1.0' / 'Flatpak-1.0.gir'
flatpak_vapi = custom_target('flatpak-vapi', output: 'flatpak.vapi',
    command: [vapigen, '--library', 'flatpak', '--pkg', 'gio-2.0', '--metadatadir', meson.project_source_root() / 'vapi',
              '--directory', '@OUTDIR@', gir])
flatpak_dep = [flatpak, meson.get_compiler('vala').find_library('flatpak', dirs: [meson.current_build_dir()], required: false)]

core = static_library('migrate-core',
    'src/names.vala', 'src/files.vala', 'src/runner.vala', 'src/system.vala', 'src/user.vala', 'src/flatpaks.vala',
    'src/system-flatpaks.vala', 'src/apps.vala', 'src/upgrade.vala', 'src/person.vala', 'src/notice.vala', resources, flatpak_vapi,
    dependencies: [glib, flatpak_dep],
    vala_args: ['--gresources', meson.project_source_root() / 'data' / 'migrate.gresource.xml',
                '--vapidir', meson.current_build_dir()],
    vala_header: 'migrate-core.h', vala_vapi: 'migrate-core.vapi')
core_dep = declare_dependency(link_whole: core, dependencies: [glib, flatpak],
                              include_directories: include_directories('.'))

foreach tool : [['orbylis-migrate-system', 'system'], ['orbylis-migrate-user', 'user'],
                ['orbylis-migrate-person', 'person'], ['orbylis-upgrade-helper', 'helper'],
                ['orbylis-migrate-notice', 'notice']]
    built = executable(tool[0], 'src/tools/@0@.vala'.format(tool[1]), dependencies: core_dep, install: true,
                       install_dir: libexecdir)
    if tool[1] == 'user'
        user_tool = built
    endif
endforeach

shared_module('pam_orbylis_migrate', 'pam/pam_orbylis_migrate.c', name_prefix: '',
              dependencies: meson.get_compiler('c').find_library('pam'), link_args: ['-Wl,-z,relro,-z,now'],
              install: true, install_dir: libdir / 'security')

unitdir = prefix / 'lib/systemd/system'
install_data('data/orbylis-migrate-accounts.service', 'data/orbylis-migrate-system.service', 'data/orbylis-migrate.socket', 'data/orbylis-migrate@.service',
             'data/orbylis-migrate-cleanup.service', install_dir: unitdir)

datadir = prefix / get_option('datadir')
install_data('data/orbylis-migrate-notice.desktop', install_dir: get_option('sysconfdir') / 'xdg' / 'autostart')
install_data('data/orbylis.flatpakrepo', install_dir: datadir / 'orbylis-migrate')
install_data('data/orbylis-upgrade.sysusers', install_dir: prefix / 'lib/sysusers.d', rename: 'orbylis-upgrade.conf')
install_data('data/orbylis-upgrade.tmpfiles', install_dir: prefix / 'lib/tmpfiles.d', rename: 'orbylis-upgrade.conf')
install_data('data/orbylis-upgrade.cil', install_dir: datadir / 'orbylis-upgrade')
install_data('data/49-orbylis-upgrade.rules', install_dir: datadir / 'polkit-1/rules.d')
install_data('data/orbylis-upgrade-session', install_dir: libexecdir, install_mode: 'rwxr-xr-x')

# A PAM stack edited on this computer, or a paired computer not yet upgraded, still asks for the old names
foreach module : ['family', 'home_migrate', 'pin']
    install_symlink('pam_oculus_@0@.so'.format(module), pointing_to: 'pam_orbylis_@0@.so'.format(module),
                    install_dir: libdir / 'security')
endforeach
install_symlink('oculus-pairing-bridge', pointing_to: 'orbylis-pairing-bridge', install_dir: prefix / get_option('bindir'))

subdir('src/splash')
subdir('tests')
