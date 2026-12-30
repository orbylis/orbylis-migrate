# orbylis-keep-file
foreach name : ['names', 'system', 'apps', 'upgrade', 'user', 'notice', 'flatpaks']
    test(name, executable('test-' + name, 'test-@0@.vala'.format(name), 'helpers.vala', dependencies: core_dep),
         protocol: 'tap', args: ['--tap'], env: {'UNITS': meson.project_source_root() / 'data'})
endforeach

test('person', executable('test-person', 'test-person.vala', 'helpers.vala', dependencies: core_dep),
     protocol: 'tap', args: ['--tap'], env: {'USER_TOOL': user_tool.full_path()}, depends: user_tool,
     timeout: 180)

# The module again, looking for its socket where the test is
pam = meson.get_compiler('c').find_library('pam')
pam_module = shared_module('pam_under_test', '../pam/pam_orbylis_migrate.c', name_prefix: '', dependencies: pam,
                           c_args: ['-DSOCKET_PATH="pam-test.sock"'])
pam_token = shared_module('pam_token', 'pam-token.c', name_prefix: '', dependencies: pam)
pam_driver = executable('pam-driver', 'pam-driver.c', dependencies: pam)
test('pam', executable('test-pam', 'test-pam.vala', 'helpers.vala', dependencies: core_dep),
     protocol: 'tap', args: ['--tap'], workdir: meson.current_build_dir(),
     env: {'PAM_DRIVER': pam_driver.full_path(), 'PAM_MODULE': pam_module.full_path(),
           'PAM_TOKEN': pam_token.full_path()},
     depends: [pam_driver, pam_module, pam_token])

mutter = find_program('mutter', required: false)
if mutter.found()
    splash_test = executable('test-splash', 'test-splash.vala', 'helpers.vala', splash_sources, splash_resources,
                             dependencies: splash_dependencies + core_dep)
    test('splash', find_program('in-compositor.sh'), args: [splash_test.full_path(), '--tap'], protocol: 'tap',
         depends: splash_test, timeout: 180)
endif
