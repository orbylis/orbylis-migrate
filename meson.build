# orbylis-keep-file
project('orbylis-migrate', version: '27.0', license: 'GPL-3.0-or-later')

prefix = get_option('prefix')
install_subdir('orbylis_migrate', install_dir: prefix / 'lib/orbylis-migrate', exclude_directories: '__pycache__')
install_data('data/elementary.json', install_dir: prefix / 'lib/orbylis-migrate/orbylis_migrate')
install_data('orbylis-migrate-system', 'orbylis-migrate-user', install_dir: prefix / get_option('libexecdir'),
             install_mode: 'rwxr-xr-x')
install_data('data/orbylis-migrate-system.service', install_dir: prefix / 'lib/systemd/system')
install_data('data/orbylis-migrate-user.service', install_dir: prefix / 'lib/systemd/user')

# A PAM stack edited on this computer, or a paired computer not yet upgraded, still asks for the old names
foreach module : ['family', 'home_migrate', 'pin']
  install_symlink('pam_oculus_@0@.so'.format(module), pointing_to: 'pam_orbylis_@0@.so'.format(module),
                  install_dir: prefix / get_option('libdir') / 'security')
endforeach
install_symlink('oculus-pairing-bridge', pointing_to: 'orbylis-pairing-bridge', install_dir: prefix / get_option('bindir'))

python = find_program('python3')
test('migrate', python, args: ['-m', 'unittest', 'discover', '-s', 'tests', '-v'], workdir: meson.current_source_dir(),
     env: {'PYTHONDONTWRITEBYTECODE': '1'})
