gnome = import('gnome')

splash_resources = gnome.compile_resources('splash-resources', '../../data/splash/splash.gresource.xml',
                                           source_dir: '../../data/splash', c_name: 'splash')
splash_sources = files('helper.vala', 'networks.vala', 'page.vala', 'window.vala')
splash_dependencies = [
    dependency('glib-2.0'), dependency('gobject-2.0'), dependency('gio-2.0'),
    dependency('gtk4', version: '>=4.14'), dependency('granite-9'),
]

executable('org.orbylis.upgrade', 'application.vala', 'network-manager.vala', splash_sources, splash_resources,
           dependencies: splash_dependencies + dependency('libnm'), install: true)
