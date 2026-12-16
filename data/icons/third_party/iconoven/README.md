# IconOven (Stroke, round)

Selected UI icons from [@iconoven/svg](https://www.npmjs.com/package/@iconoven/svg) **1.0.1**,
Stroke style with round corners only.

- Upstream: https://iconoven.com
- License: MIT — see `LICENSE` (Copyright © 2026 Appic Marketing LLC)
- Only the free Stroke style is used; Pro styles are not included.

Letter ships these as `letter-*-symbolic` theme names. The stroke is
GTK’s symbolic paint `url(#gpa:foreground)` (class `foreground-stroke`),
so light and dark themes recolor the outline. A plain `-symbolic` name
without that paint fills the outline into a square. Artwork is optically
scaled (~1.12) to match Adwaita size.

## Mapping

| IconOven file (round/) | Letter icon name |
|------------------------|------------------|
| puzzle.svg | letter-application-x-addon-symbolic |
| user.svg | letter-avatar-default-symbolic |
| bookmark-plus.svg | letter-bookmark-new-symbolic |
| checkbox.svg | letter-checkbox-checked-symbolic |
| palette.svg | letter-color-select-symbolic |
| monitor.svg | letter-computer-symbolic |
| loader.svg | letter-content-loading-symbolic |
| file-edit.svg | letter-document-edit-symbolic |
| history.svg | letter-document-open-recent-symbolic |
| printer.svg | letter-document-print-symbolic |
| save.svg | letter-document-save-symbolic |
| hard-drive.svg | letter-drive-harddisk-symbolic |
| x-circle.svg | letter-edit-clear-symbolic |
| smile.svg | letter-face-smile-symbolic |
| folder.svg | letter-folder-symbolic |
| folder-open.svg | letter-folder-documents-symbolic |
| folder-download.svg | letter-folder-download-symbolic |
| outdent.svg | letter-format-indent-less-symbolic |
| indent.svg | letter-format-indent-more-symbolic |
| bold.svg | letter-format-text-bold-symbolic |
| italic.svg | letter-format-text-italic-symbolic |
| font.svg | letter-format-text-rich-symbolic |
| strikethrough.svg | letter-format-text-strikethrough-symbolic |
| underline.svg | letter-format-text-underline-symbolic |
| chevron-right.svg | letter-go-next-symbolic |
| info.svg | letter-help-about-symbolic |
| image.svg | letter-image-x-generic-symbolic |
| link.svg | letter-insert-link-symbolic |
| plus.svg | letter-list-add-symbolic |
| drag-handle.svg | letter-list-drag-handle-symbolic |
| paperclip.svg | letter-mail-attachment-symbolic |
| forward.svg | letter-mail-forward-symbolic |
| flag.svg | letter-mail-mark-important-symbolic |
| mail-spam.svg | letter-mail-mark-junk-symbolic |
| send.svg | letter-mail-message-new-symbolic |
| mail-open.svg | letter-mail-read-symbolic |
| reply.svg | letter-mail-replied-symbolic |
| reply-all.svg | letter-mail-reply-all-symbolic |
| reply.svg | letter-mail-reply-sender-symbolic |
| send.svg | letter-mail-send-symbolic |
| refresh.svg | letter-mail-send-receive-symbolic |
| mail.svg | letter-mail-unread-symbolic |
| play.svg | letter-media-playback-start-symbolic |
| penguin.svg | letter-network-workgroup-symbolic |
| star-off.svg | letter-non-starred-symbolic |
| check.svg | letter-object-select-symbolic |
| menu.svg | letter-open-menu-symbolic |
| archive.svg | letter-package-x-generic-symbolic |
| chevron-down.svg | letter-pan-down-symbolic |
| chevron-right.svg | letter-pan-end-symbolic |
| palette.svg | letter-preferences-desktop-appearance-symbolic |
| settings.svg | letter-preferences-system-symbolic |
| sidebar-left.svg | letter-sidebar-show-symbolic |
| star.svg | letter-starred-symbolic |
| penguin.svg | letter-start-here-symbolic |
| search.svg | letter-system-search-symbolic |
| bookmark.svg | letter-user-bookmarks-symbolic |
| trash.svg | letter-user-trash-symbolic |
| list.svg | letter-view-list-symbolic |
| list.svg | letter-view-list-bullet-symbolic |
| list-ordered.svg | letter-view-list-ordered-symbolic |
| eye.svg | letter-view-reveal-symbolic |
| x-circle.svg | letter-window-close-symbolic |
| contact-book.svg | letter-x-office-address-book-symbolic |
| calendar.svg | letter-x-office-calendar-symbolic |
| tag.svg | letter-tag-symbolic |
| copy.svg | letter-edit-copy-symbolic |
| external-link.svg | letter-external-link-symbolic |

Runtime copies: `data/icons/hicolor/symbolic/actions/letter-*-symbolic.svg` and GResource
(`Utils.icon()` / `IconTheme.add_resource_path`).
