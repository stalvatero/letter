# The Identity catalog now reaches into IdentityOAuth (Graph scopes, token
# refresh) and Utils, so the spike links the same sources as the app.
executable(
  'letter-identity-spike',
  mail_sources + files('main.vala'),
  mail_resources,
  dependencies: mail_deps,
  include_directories: config_h_dir,
  vala_args: [
    '--gresourcesdir', meson.project_build_root() / 'src',
  ],
  install: false,
)
