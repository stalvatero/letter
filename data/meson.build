desktop_conf = configuration_data()
desktop_conf.set('app_id', app_id)
desktop_conf.set('app_name', app_name)
desktop_conf.set('icon', app_id)
desktop_conf.set('bindir', prefix / get_option('bindir'))

desktop_file = i18n.merge_file(
  input: configure_file(
    input: 'io.github.stalvatero.Letter.desktop.in.in',
    output: app_id + '.desktop.in',
    configuration: desktop_conf,
  ),
  output: app_id + '.desktop',
  type: 'desktop',
  po_dir: meson.project_source_root() / 'po',
  install: true,
  install_dir: datadir / 'applications',
)

desktop_utils = find_program('desktop-file-validate', required: false)
if desktop_utils.found()
  test('validate-desktop', desktop_utils, args: [desktop_file])
endif

metainfo_conf = configuration_data()
metainfo_conf.set('app_id', app_id)
metainfo_conf.set('app_name', app_name)
metainfo_conf.set('version', meson.project_version())

metainfo_file = i18n.merge_file(
  input: configure_file(
    input: 'io.github.stalvatero.Letter.metainfo.xml.in.in',
    output: app_id + '.metainfo.xml.in',
    configuration: metainfo_conf,
  ),
  output: app_id + '.metainfo.xml',
  po_dir: meson.project_source_root() / 'po',
  data_dirs: [meson.project_source_root() / 'po'],
  install: true,
  install_dir: datadir / 'metainfo',
)

appstreamcli = find_program('appstreamcli', required: false)
if appstreamcli.found()
  test(
    'validate-metainfo',
    appstreamcli,
    args: ['validate', '--no-net', '--explain', metainfo_file],
  )
endif

gschema_conf = configuration_data()
gschema_conf.set('app_id', app_id)
gschema_conf.set('gettext_package', meson.project_name())

gschema_file = configure_file(
  input: 'io.github.stalvatero.Letter.gschema.xml.in',
  output: app_id + '.gschema.xml',
  configuration: gschema_conf,
  install: true,
  install_dir: datadir / 'glib-2.0' / 'schemas',
)

mail_app_id = get_option('profile') == 'development' ? 'io.github.stalvatero.Mail.Devel' : 'io.github.stalvatero.Mail'

gschema_conf_mail = configuration_data()
gschema_conf_mail.set('app_id', mail_app_id)
gschema_conf_mail.set('gettext_package', meson.project_name())

mail_gschema_file = configure_file(
  input: 'io.github.stalvatero.Mail.gschema.xml.in',
  output: mail_app_id + '.gschema.xml',
  configuration: gschema_conf_mail,
  install: true,
  install_dir: datadir / 'glib-2.0' / 'schemas',
)

custom_target(
  'gschemas-compiled',
  input: [gschema_file, mail_gschema_file],
  output: 'gschemas.compiled',
  command: [
    find_program('glib-compile-schemas'),
    meson.current_build_dir(),
  ],
  build_by_default: true,
)

install_data(
  'icons/hicolor/scalable/apps/io.github.stalvatero.Letter.svg',
  rename: app_id + '.svg',
  install_dir: datadir / 'icons' / 'hicolor' / 'scalable' / 'apps',
)

install_data(
  'icons/hicolor/symbolic/apps/io.github.stalvatero.Letter-symbolic.svg',
  rename: app_id + '-symbolic.svg',
  install_dir: datadir / 'icons' / 'hicolor' / 'symbolic' / 'apps',
)

# Letter chrome (IconOven stroke) — also in GResource. *-symbolic so GTK recolors the stroke.
install_data(
  [
    'icons/hicolor/symbolic/actions/letter-application-x-addon-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-avatar-default-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-bookmark-new-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-calendar-plus-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-checkbox-checked-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-color-select-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-all-in-one-pc-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-computer-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-contact-book-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-content-loading-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-day-view-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-document-edit-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-document-open-recent-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-document-print-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-document-save-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-drive-harddisk-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-edit-clear-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-face-smile-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-folder-documents-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-folder-download-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-folder-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-format-indent-less-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-format-indent-more-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-format-text-bold-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-format-text-italic-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-format-text-rich-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-format-text-strikethrough-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-format-text-underline-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-go-next-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-heart-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-mark-location-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-event-meeting-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-event-call-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-event-video-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-event-travel-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-event-meal-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-event-birthday-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-event-health-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-event-sport-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-event-holiday-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-event-deadline-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-event-work-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-event-study-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-event-none-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-event-reminder-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-event-repeat-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-attendee-accepted-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-attendee-declined-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-attendee-pending-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-attendee-tentative-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-heart-circle-users-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-help-about-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-id-card-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-tag-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-edit-copy-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-external-link-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-image-x-generic-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-insert-link-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-list-add-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-list-drag-handle-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-mail-attachment-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-mail-forward-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-mail-mark-important-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-mail-mark-junk-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-mail-message-new-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-mail-read-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-mail-replied-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-mail-reply-all-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-mail-reply-sender-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-mail-send-receive-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-mail-send-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-office-building-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-mail-unread-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-month-view-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-media-playback-start-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-network-workgroup-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-non-starred-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-object-select-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-open-menu-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-package-x-generic-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-pan-down-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-pan-end-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-preferences-desktop-appearance-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-preferences-system-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-sidebar-show-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-starred-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-start-here-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-system-search-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-user-arrow-right-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-user-bookmarks-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-user-circle-plus-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-user-circle-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-user-trash-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-view-list-bullet-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-view-list-ordered-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-view-list-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-view-reveal-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-week-view-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-window-close-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-x-office-address-book-symbolic.svg',
    'icons/hicolor/symbolic/actions/letter-x-office-calendar-symbolic.svg',
  ],
  install_dir: datadir / 'icons' / 'hicolor' / 'scalable' / 'actions',
)
