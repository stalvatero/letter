# Changelog

All notable changes to Letter are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project follows [Semantic Versioning](https://semver.org/).

How we maintain it:

- During development, add bullets under **[Unreleased](https://github.com/stalvatero/letter/compare/v1.8.0...HEAD)**.
- On each release (rc or stable), rename that section to the version + date, and
copy a short summary into `data/io.github.stalvatero.Letter.metainfo.xml.in.in`
(`<releases>`, leave msgstr empty in po files — keep release notes in English)
and the GitHub Release notes.
- Prefer user-visible changes (features, fixes, translations). Skip internal
refactors unless they affect behaviour.



## [Unreleased](https://github.com/stalvatero/letter/compare/v1.8.0...HEAD)

### Added

- **Calendar** and **Contacts** views for Microsoft 365 accounts signed in
  with Letter Identity (Microsoft Graph). Calendar: day, week, month and
  agenda views; create, edit and delete events; create and delete calendars
  with colours. Contacts: address books, favourites and the Global Address
  List; create, edit and delete contacts, categories and pictures; export
  as vCard.

### Changed

- The Flatpak is about 60% smaller: the unused Evolution shell is no longer
  shipped. GNOME Online Accounts remain available.
- On desktops without GNOME Online Accounts or Evolution Data Server, Letter
  no longer probes for them at startup.
- The Flatpak no longer asks for read access to the host system
  (`host-os`). The contact picture picker offers a file or initials; the
  desktop's stock faces show up in native installs only.
- Opening a message no longer waits behind a long first sync of a big folder
  on GNOME Online Accounts: the folder sync pauses at its last saved page and
  resumes right after the message opens.

### Fixed

- Sent replies stay in their conversation.
- Messages whose plain-text part sits after a MIME preamble no longer open
  empty.
- Sending text with very long lines (over 998 bytes) no longer risks a
  rejected or mangled message: such parts go out as quoted-printable.
- Folder names with emoji or other characters outside the Basic Multilingual
  Plane show correctly on IMAP accounts.
- Unread counts no longer go missing for IMAP folders whose names contain
  parentheses.
- Attachment names encoded the RFC 2231 way (common for non-ASCII names, and
  long names split in parts) are shown correctly; a `filename=` parameter is
  no longer mistaken for `name=`.
- A message copied on an IMAP account no longer disappears from its original
  folder when Letter restarts before the copy reaches the server.
- Message previews made of unreadable bytes are hidden instead of shown as
  garbage.
- Update-available menu row stays native GMenu (correct padding); a 🔴 prefix
  marks **Check for Updates…** when a release is waiting. Italian translation
  for the main-menu “update available” tooltip.

## [1.8.0](https://github.com/stalvatero/letter/compare/v1.7.1...v1.8.0) - 2026-11-23

### Translations

- Spanish translation by [msc-ffs](https://github.com/msc-ffs).

### Changed

- Search: Space no longer creates chips. Enter runs the query with the live
  draft (no “Contains” chip). Only From:/To: suggestions pin a chip. Chips
  stay left-aligned; overflow pans with swipe/wheel and never shows a
  scrollbar (`GTK_POLICY_EXTERNAL`). From:/To: suggestions hide once the
  draft contains a space. Suggestion popover anchors under the whole field.
- Once per session, Letter quietly checks for updates after startup settles.
  If a newer release exists, a red dot appears on the main menu button and
  beside **Check for Updates…**; opening that entry shows the release dialog
  and clears the badges.

### Fixed

- Search after Enter no longer freezes the message list for seconds while
  scanning body-text indexes: the scan yields to the main loop, and the
  header `Adw.Spinner` stays visible until the search (headers + bodies)
  finishes.
- Outbox send toasts (Queued → Sent) reuse one high-priority toast so
  “Queued” does not reappear after “Sent”, and archive Undo dismisses the
  send toast instead of parking it for minutes. A later successful send
  dismisses a stale “could not send” toast.
- Compose window no longer flashes a white editor while opening in dark mode
  (placeholder/stack stayed hard-coded light until WebKit finished loading).
- Invalid UTF-8 in Camel / header-cache previews no longer grows ×6 on every
  sanitize pass (`collapse_spaces` was re-encoding `(unichar)-1` as six bad
  bytes). Previews are hard-capped; oversized header-list files are
  quarantined so startup cannot OOM (#49).
- Compose paste inserts clipboard images again (screenshots, etc.). Ctrl+V /
  Paste read the image from GTK’s clipboard first; WebKit’s DOM paste alone
  often sees empty `clipboardData` on modern GNOME/Wayland (#47).
- Compose Ctrl+V / Paste attaches files copied from the file manager instead of
  inserting their path as plain text (e.g. `/home/…/Attachment.pdf`).
- Attachment preview works when Sushi is the Flatpak NautilusPreviewer (e.g.
  Fedora atomic): Letter exports the file through the Documents portal before
  `ShowFile`, so the sandboxed previewer can read it (#45).
- Move to Folder: Enter / double-click on a folder closes the dialog after the
  move (it previously moved but left the modal open) (#43).
- Window controls (close / minimize / maximize) stay visible when GNOME Tweaks
  moves them to the left: they use the folder-pane HeaderBar on the start side
  (and the reader / unified header on the end), like other multipane GNOME apps.
  With left-side controls the folder pane no longer auto-collapses on a narrow
  window (and cannot be hidden), so the message list is not clipped under the
  buttons.

## [1.7.1](https://github.com/stalvatero/letter/compare/v1.7.0...v1.7.1) - 2026-10-23

### Added

- Main menu → Check for Updates… queries the latest GitHub release and shows
  whether Letter is current, or offers to open the newer release page.
- Compose: **Ctrl+Return** (and Ctrl+keypad Enter) sends the message.
- Move to Folder: with a writable folder focused, **Return** (or double-click)
  confirms the move.

### Fixed

- Message-list preview no longer shows Camel image placeholders such as
  `[image: Google]` or `[Firma.png]`. Image-only snippets stay empty; real
  text after a logo alt remains.
- Do not abort when a Camel preview contains invalid UTF-8. Vala’s
  `string.replace()` uses GRegex and hits `assert_not_reached` on those
  snippets (crash on archive / startup while loading the header cache).

## [1.7.0](https://github.com/stalvatero/letter/compare/v1.6.0...v1.7.0) - 2026-10-21

### Added

- Preferences → Accounts: drag the handle on an account row to set a custom
  order (no longer alphabetical only). The same order is used in the account
  rail and under Local library.
- Compose suggestions: recent addresses show a close button to remove a bad or
  unwanted entry from history (address-book contacts are unchanged).
- Signature (and compose) formatting can insert and edit hyperlinks from the
  toolbar (`insert-link-symbolic`) or the editor context menu, with Ctrl+K.
  The link dialog offers clickable `https://` and `mailto:` chips instead of a
  fixed placeholder. Bold / italic / underline / strikethrough sit in one
  text-style popover so the compose toolbar stays compact.

### Changed

- Preferences → Appearance: **Enable account rail** (on by default) replaces
  the old “Hide” colour option. **Account rail colour** offers Default
  (system accent), Follow system, or Custom with GNOME accent presets and a
  colour picker. Account pictures stay tied to the rail being enabled.
- The Online Accounts list pane (between the rail and folders) is hidden for
  now: switch accounts from the rail, add or edit them in Preferences. The
  rail no longer has an add (+) button; icons start at the top with normal
  GTK padding (easy to restore the pane if feedback asks for it).
- Preferences row descriptions wrap within about two thirds of the row width so
  dropdowns and switches on the right stay readable; ComboRow values are
  right-aligned. “Download message bodies” copy explains on-disk cache for
  browsing and search.
- Preferences are split into four header pages (Accounts, Appearance, Behavior,
  Integrations) instead of one long scrolling sheet with section chips.
- Folder sidebar and Move dialog folder tree use the same padding and height
  as Adwaita `.navigation-sidebar` (GNOME Files places), so both lists are as
  compact as native GTK4 sidebars.
- The Move dialog shows the account folder tree (indented, with expanders and
  icons) instead of a flat name list, so nested folders stay clear. The account
  header stays pinned while searching; non-writable nodes such as “[Gmail]”
  are disabled; Move applies only from the dialog button. Search hits show the
  parent path so identically named folders stay distinguishable ([#34](https://github.com/stalvatero/letter/issues/34)).
- Updated Brazilian Portuguese translation by
  [Thiago Haeitmann](https://github.com/ThiagoHaeitmann).
- Important messages show an icon with a tooltip instead of a labelled pill;
  the reader action row clips instead of raising the pane (and window) minimum
  width, so menu / minimize / maximize / close stay reachable while resizing.
- Folder and message panes resize more like GNOME native Gtk4 apps.
- For greater visual consistency and an improved user experience, the search bar
  has been removed from the reading pane. A search icon is now located in the
  message list panel (which can also be triggered via the shortcut Ctrl+F);
  clicking it activates the search bar within the appropriate pane.
  Pressing the Escape key or clicking the search icon again will close the search bar.
- Search chips scroll horizontally in one line instead of wrapping and growing
  the toolbar.

### Fixed

- Compose address suggestions no longer show glued Sent “To” display names
  (several people as one chip). Harvest now uses the raw header with addresses,
  and corrupted collected-address entries are cleaned on load. The suggestion
  popover left-aligns with the start of the typed text.
- In the signature editor, Tab from the name field jumps straight into the
  compose area instead of stepping through the formatting toolbar.
- Recipient completion ranks people you write to often above cold address-book
  near-matches, seeds suggestions from Sent (including mail sent in other
  clients), remembers Bcc, and prefers the composing account’s address books
  (honouring EDS Autocomplete IncludeMe so GAL / Organizational Users can
  participate). Other accounts remain as fallback ([#33](https://github.com/stalvatero/letter/issues/33),
  [#32](https://github.com/stalvatero/letter/issues/32)).
- Moved messages appear in the destination folder immediately (cache-first),
  without waiting for F5 or the sync timer. Gmail Inbox / All Mail twins with
  the same Message-ID still count as one mail in a conversation.
- Online Accounts opens again on desktops without GNOME Settings (for example
  COSMIC) when `gnome-online-accounts-gtk` is installed.
  Thanks to [Thiago Haeitmann](https://github.com/ThiagoHaeitmann).
- Opening large folders is faster: cleaning addresses and saving the local
  header index spend less time on the main thread.
  Thanks to [Illya Yalovyy](https://github.com/IllyaYalovyy).


## [1.6.0](https://github.com/stalvatero/letter/compare/v1.5.0...v1.6.0)

### Added

- Japanese translation by [Kansa_Fu](https://github.com/Kansa-fu).
- Preferences → **Appearance** → **Account pictures** shows profile pictures
  (Google and Microsoft 365) or initials in the accounts rail. Off by default.
  Thanks to [Illya Yalovyy](https://github.com/IllyaYalovyy).
- Drag messages from the list onto a folder to move them. Multi-select and
  conversations only move mail that belongs to the open folder; the drag icon
  shows how many.
- Move mail window has now a live filter search for fast selecting a folder. Useful 
  if you have a large number of custom folders.


### Fixed

- Mail from senders you have not trusted no longer loads anything from the
  network. Remote stylesheets, fonts, audio, video, frames and page redirects
  were still loaded and could tell the sender the message was opened.
  Replies and forwards to such mail no longer load its remote images.
  Thanks to [Illya Yalovyy](https://github.com/IllyaYalovyy).
- FIX - Recover HTTPS images with missing intermediate certificates
  HTTPS images fail when servers omit intermediate certificates. Trusting 
  the sender does not repair the certificate chain. Add optional recovery
  for trusted senders, off by default because some revocation checks are
  unavailable. Check certificate trust, hostname, expiry, and key usage.
  Prevent proxy bypass, limit downloads, and release recovered images when
  switching messages. All 10 tests pass, and native rendering confirms image recovery.
  Thanks to [Illya Yalovyy](https://github.com/IllyaYalovyy).
- After a finished server refresh, Letter trusts the shorter folder list when
  Camel’s local UID summary was already roughly in line with Letter — so
  empties and deletes from another PC, phone, or Empty Trash stay aligned.
  Incomplete tips, skipped walks, and a “finished” walk that still only saw a
  tiny Camel summary (common on a slow link after a budget tip) keep the
  longer Letter index instead of wiping it.

### Changed

- The global search box now has a UI consistent with the system's search fields.
- New mail and send buttons now has a border radius consitent with the rest of the app.


## [1.5.0](https://github.com/stalvatero/letter/compare/v1.0.0...v1.5.0) - 2026-10-08


### Added

- Greek translation by [Ioannis Argyropoulos](https://github.com/Argy22).
- Preferences → **Appearance**: application theme (follow system / light /
  dark, synced with the main-menu theme buttons), **Reading mode** for the
  message body, and **Accounts rail** (accent by default, match the window
  theme, or hide).

### Changed

- Tighter account rail, window headers, and search field layout.
- Right-click an inline image for **Forward image** (opens compose with that
  picture attached) or **Save Image As…**.
- With the reading pane on the right, the message list and reader each have
  their own header so the separator runs the full height. Bottom and hidden
  reading pane keep a single shared header.
- Removed the search-results banner and Close Search button; clear search from
  the search field or Escape instead.
- **Reading mode** (always light, or follow system): when the desktop is dark,
  plain text and rich HTML use a dark canvas — near-black text is lightened
  and near-white backgrounds are darkened; coloured bands stay as authored.

### Fixed

- Folder, message, and conversation rows are released when they leave the
  list. Opening many conversations no longer keeps those rows in memory.
  Reported by [Jake](https://github.com/user13ac05dcf7).
- Gmail’s Important folder drops messages that are no longer important,
  including when that folder is large. Those messages no longer stay marked
  important in other folders. Reported by [Illya Yalovyy](https://github.com/IllyaYalovyy).
- After a Microsoft 365 move, the old item id is dropped from the destination
  folder. Opening a leftover row opens the copy that arrived with the move,
  instead of saying the message is still syncing.
- Selected account rows no longer cover the separator next to the account
  pane.
- Saving an inline image from the reader opens a file dialog. Copying the
  internal image address, and Copy Link with Highlight, are no longer offered.


## [1.0.0](https://github.com/stalvatero/letter/compare/v1.0.0-rc.5...v1.0.0) - 2026-10-05


### Changed

- Opening a folder shows the messages already saved on disk. The server is
  asked only about the folder you opened, and downloading message bodies
  follows the preference window, continuing next time from where it stopped.
- Search shows header matches immediately, then adds matches from message
  text already saved on disk.
- On Microsoft 365, an interrupted walk of a large Archive keeps the local
  summary already saved, instead of shrinking the folder.
- Opening a message reuses one reader. Switching mail is faster and no longer
  flashes black. On a computer with two graphics chips, Letter draws on the
  one that drives the screen.
- Scrolling a long message follows the wheel. The page no longer animates
  between notches and lag behind the mouse.
- The message text appears first. Inline pictures fill in afterwards, so a
  mail full of images can be read and scrolled before they have all loaded.
  Reply and forward still include those pictures.
- Letter is installed as a Flatpak. Downloaded message bodies stay on disk:
  the bundled Microsoft 365 library no longer deletes them after a week.
  The system evolution-ews package is still required for a Microsoft 365
  mailbox to appear. Spell checking and attachment preview stay optional.


### Fixed

- Letter could crash when marking the open message read or unread.
- Pressing Delete while the cursor is in the search field, or any text field,
  no longer deletes the open message.
- Opening a message that moved to another folder before sync had caught up
  looks it up in the folder it is in now, instead of reporting an error.
- A message whose saved copy ends in the middle of an inline image is
  downloaded again, so the picture is not left cut off.
- Clicking a message that has just arrived, while that folder is still
  syncing, shows the sender and subject from the list and waits for the body,
  instead of an empty message.
- Startup sync no longer stops for good on Archive when the server list is
  shorter than the one Letter already has, so Inbox still gets its turn.
- Downloading message bodies no longer holds up new mail when memory is high.



## [1.0.0-rc.5](https://github.com/stalvatero/letter/compare/v1.0.0-rc.4...v1.0.0-rc.5) - 2026-09-18


### Translations

- Added Brazilian Portuguese translation (Thiago Haeitmann).


### Added

- Debian / Ubuntu `.deb` package on GitHub Releases alongside the Flatpak
  bundle (`Letter-…-amd64.deb`, package name `letter`).


### Fixed

- After every message of a conversation leaves the current folder (archive,
  move, or trash), list selection stays next to that conversation’s place in
  the list — anchored to its newest message there — instead of jumping near
  the oldest.


### Changed

- Compose no longer autosaves to Drafts every two minutes. Save with the
  toolbar button, or choose Save / Discard when closing; this avoids duplicate
  drafts especially with Microsoft 365 accounts.



## [1.0.0-rc.4](https://github.com/stalvatero/letter/compare/v1.0.0-rc.3...v1.0.0-rc.4) - 2026-09-17



### Added

- Right-click a To/Cc recipient chip in the message view for **Write to**
  (new compose) or **Copy Email**.
- Open `.eml` / `message/rfc822` files in a read-only viewer (no reply, forward,
  or other actions). Letter can register as a handler for those MIME types.
- Context menu **Save as EML…** on a single message exports it to a file you choose.
- Compose **High priority** toggle sets Importance / X-Priority headers.
- Multi-select preview shows bulk action buttons (Archive, Move, Mark as Read /
  Unread, Delete) instead of only instructional text.
- Compose context menu **Paste and Match Style** (also Ctrl+Shift+V) pastes
clipboard text using the font and size you are already typing with.
- Preferences **Aggregate sound** (on by default): one beep for all new mail in
a check cycle instead of a beep per message.



### Changed

- Opening **Drafts** does a short server tip refresh (with a small cooldown) so
a just-saved draft appears in Letter without waiting for the next mail check.
- Large Archive / Sent folders no longer keep retrying endless server refreshes  
when Microsoft 365 Online Archive makes message counts drift.
- Context menu **Update Folder** runs a thorough server high priority align for that folder. 
- Compose image-size controls ignore images inside the signature (and quoted
  mail); the signature editor still offers resize for its own images.



### Fixed

- Typing a recipient address and pressing Space turns it into a chip (or takes
  the autocomplete suggestion); display names without `@` still accept spaces.
- Compose keeps a single Drafts copy per message: later autosaves replace the
previous revision instead of leaving duplicates, and closing after further
edits asks to save those changes again. Opening Drafts also rebuilds from
Camel when even a single new local UID is missing from the list.
- Bulk **Mark All as Read** no longer blocks Send or draft save: flag upload
pauses for outbound mail, can be cancelled mid-flight, then resumes with the
remaining dirty SEEN flags still durable on disk.
- Compose format bar now shows the font, size, and bold/italic/underline/strike
under the caret or selection. Dropdowns clear when the face is not in Letter’s
font list or when the selection mixes different fonts or sizes.
- Compose / Sent recipient chips no longer glue bare addresses into the next
`Name <email>` entry when the To list mixes plain emails and display names
(also repairs “Send again” and older mangled Sent headers when possible).
- Compose recipient field no longer storms the GDK frame clock with continuous
layout requests while typing addresses (WrapBox + expanding entry).



## [1.0.0-rc.3](https://github.com/stalvatero/letter/compare/v1.0.0-rc.2...v1.0.0-rc.3) - 2026-09-14



### Added

- Soft archive / move / copy / flag changes are written to an on-disk mutation
registry. Pending work stays durable across crash, offline use, and restarts
instead of living only in RAM.
- Compose autosave every 2 minutes into the account **Drafts** folder (local
Camel store; server upload follows the normal sync interval). Toast once per
compose window.
- Virtual **Outbox**: Send writes the message to disk first, then delivers on
an isolated retry pump (badge, Edit / Send Now / Cancel Send). Sending no
longer waits behind Archive body sync.



### Changed

- Opening a folder is cache-first (disk/Camel local); server header sync runs
on F5, the mail-check timer, scout, or when the local list is clearly
incomplete while online. Status “Updating…” stays for the open folder / F5.
- Large folders (Archive, Sent, custom bulk): scout uses short, widening
budgets instead of a full 90s `refresh_info` every cycle, with backoff after
a failed full attempt. Sent/Drafts also get a periodic tip refresh.
- Empty Trash / Junk and permanent deletes use Camel `synchronize` then
`expunge` where needed. Microsoft 365 repairs missing Trash/Junk folder type
flags and hard-deletes Junk via Trash.
- Archive / delete / flag apply in the UI immediately; Graph push waits for the
sync timer, F5, startup, or a timed quit flush so Send stays responsive.
- Recipient chips require a real `user@domain` address. Outbox surfaces the
first send failure immediately.
- Inline compose images (insert, drag-drop, clipboard paste) are sent as
`multipart/related` CID parts instead of raw `data:` URIs.
- Flatpak ships a minimal Evolution + `evolution-ews` stack so Microsoft 365
Graph mail works in the sandbox (bundle is larger). Host `evolution-ews`
remains useful for Calendar/Contacts. UI translations ship inside the
bundle; new Flatpak / first-sync strings translated for Italian and German.
- Folder pane shows live activity (Updating… / Sending… / Downloading…). Body
prefetch pauses when a send is waiting. Hung Graph folder refreshes are
time-bounded so they cannot block reading forever.



### Fixed

- Opening a folder no longer forces a server refresh on every click (that broke
offline browsing and cancelled work when switching folders).
- Startup no longer skips the first Inbox sync when opening a folder preempts
the folder-tree job.
- Microsoft 365 Archive moves no longer hang for minutes on one message;
Letter freezes the Camel folders around the transfer so moves finish in
seconds and can run in bulk.
- Microsoft 365 Empty Junk and permanent deletes from Trash no longer come
back after sync.
- Large Archive (and similar) folders no longer stay stuck on a stale local
header list when Camel already has many more UIDs; opening the folder
rebuilds the list.
- Sending could stick on “Sending…” forever while Archive body download held
Camel; send can now finish even when background work was stuck.
- Preferences “Download message bodies” applies to every folder, not only
Inbox.
- Flatpak Dependencies page correctly detects host `evolution-ews` and Sushi;
Online Accounts / Calendar / Contacts menu actions open the host apps over
D-Bus.
- Folders with unread/total hints but no local headers yet show an “aligning
local cache” wait state instead of looking empty during first sync.



## [1.0.0-rc.2](https://github.com/stalvatero/letter/compare/v1.0.0-rc.1...v1.0.0-rc.2) - 2026-09-09



### Added

- Compact “Important message” badge for high-priority mail (sender Importance);
list/thread icons only — no user toggle on Microsoft accounts.
- Localized search operators via gettext (`contains:` / `from:` / `to:` plus
Italian `contiene:` / `da:` / `a:` and German `enthält:` / `von:` / `an:`);
English operators always work.



### Changed

- AppStream release notes stay English in translations (leave msgstr empty) so
translators are not asked to update them on every release.



### Fixed

- Microsoft 365 bookmarks map to Outlook Flag (follow-up), not High Importance;
flag push uses Camel `folder.synchronize`, and marking read no longer wipes a
remote Flag.
- Meeting invitation times use the event timezone (no more +2h shift in Rome).
- Invitation UI strings are included in gettext again.
- Accept/Decline update the UI and move the invite to Trash immediately; calendar
sync continues in the background.



### Translations

- German UI completed (Christian Lauinger), including Gmail Labels, well-known
folder names, undo toasts, and cache-loading strings.



## [1.0.0-rc.1](https://github.com/stalvatero/letter/releases/tag/v1.0.0-rc.1) - 2026-09-08



### Added

- First Flatpak bundle for GitHub Releases (GNOME Platform 50; not on Flathub yet).
- Undo toast for archive, move, and trash.
- CI validation on Fedora 44.



### Changed

- Startup always opens Inbox for the last selected account (folder selection is
no longer restored).
- Cache-first folder trees and message lists for faster account switching.



### Fixed

- Folder-tree disk cache writes after the cache directory already exists.
- Thread focus after archiving a message inside a conversation.
- Localized well-known folder names (Drafts, Sent, …) in the UI locale.

