<p align="center">
  <img src="ClipShelf/Assets.xcassets/AppIcon.appiconset/icon_128x128@2x.png" width="128" height="128" alt="">
</p>

<h1 align="center">ClipShelf</h1>

<p align="center">
  A clipboard history for the Mac menu bar.<br>
  Press ⌥⌘V to search your history. Double-click text to paste it.
</p>

<p align="center"><a href="README.fa.md">راهنمای فارسی</a></p>

<p align="center">
  <img src="docs/images/panel.png" width="282" alt="History with numbered cards and type filters">
  <img src="docs/images/panel-dark.png" width="282" alt="History in dark mode">
</p>

## What it does

The Mac's clipboard holds one thing: copy something new and the last thing is
gone. ClipShelf sits in the menu bar and remembers.

- **Keeps everything you copy**: text, formatted text, links, pictures, files,
  and anything else, such as a shape from Keynote or a page from a PDF.
- **Pastes it back as it was**, with its fonts, colors and original format,
  or as plain text when you want that instead.
- **One shortcut.** ⌥⌘V opens the history from any app; ↑ ↓ and Return paste
  an item where you were typing.
- **Search** by what an item says or the app it came from. Works with Persian
  and Arabic text as well as English.
- **Favorites.** Star items to keep them through Clear History. Concealed items still expire after 30 seconds.
- **Careful with secrets.** Passwords from password managers are not
  recorded unless you ask for that, and you can name apps to ignore
  completely.
- **The same history on all your Macs**, if you turn that on, through your
  own iCloud Drive.
- **Yours.** No account, no server, no analytics. The history is a folder on
  your Mac.

It needs macOS 14 or later.

## Contents

- [Install](#install)
- [First steps](#first-steps)
- [Tools and privacy](#tools-and-privacy)
- [Every key and click](#every-key-and-click)
- [What is recorded, and what never is](#what-is-recorded-and-what-never-is)
- [Preferences](#preferences)
- [Sync between your Macs](#sync-between-your-macs)
- [iPhone and iPad](#iphone-and-ipad)
- [Privacy](#privacy)
- [Accessibility](#accessibility)
- [Questions and problems](#questions-and-problems)
- [For developers](#for-developers)

## Install

This guide follows `main`. Build from source for changes that have not yet shipped in a release.

> **Before upgrading**, back up your history and Keychain. The first launch encrypts existing local content. Do not reopen the migrated history with an older build. See [Sync between your Macs](#sync-between-your-macs) before pairing other Macs.

### Download it

1. Open the [latest release](https://github.com/vrajabloo/ClipShelf/releases/latest),
   download **ClipShelf-….zip** and double-click it to unpack it.
2. Drag **ClipShelf** into your **Applications** folder.
3. Open **Terminal**, paste this line and press Return:

   ```bash
   xattr -cr /Applications/ClipShelf.app
   ```

4. Open **ClipShelf** from Applications.

Step 3 is needed once, because the app is not signed with a paid Apple
developer certificate. macOS puts a mark on everything that is downloaded and
refuses to open a marked app it cannot check with Apple; the command takes
that mark off this one app. If you would rather not trust a download, build
the app yourself as described next: it is the same code.

The download runs on Macs with Apple silicon and with Intel processors.

### Or build it yourself

This takes a few minutes and needs
[Xcode](https://apps.apple.com/app/xcode/id497799835) 16 or later, which is
free. Open **Terminal** and run these one at a time:

```bash
git clone https://github.com/vrajabloo/ClipShelf.git
```

```bash
cd ClipShelf
```

```bash
xcodebuild -project ClipShelf.xcodeproj -scheme ClipShelf -configuration Release -derivedDataPath build build
```

```bash
ditto build/Build/Products/Release/ClipShelf.app /Applications/ClipShelf.app
```

```bash
xattr -cr /Applications/ClipShelf.app
```

```bash
open /Applications/ClipShelf.app
```

The first build downloads one open-source library (GRDB, for the database),
so it needs the internet.

### After it opens

A small clipboard appears at the right of the menu bar. There is no Dock icon
and no window: that icon is the app.

<p align="center">
  <img src="docs/images/menu-bar.png" width="300" alt="The ClipShelf icon in a light and in a dark menu bar">
</p>

**To update**, quit ClipShelf (gear menu › Quit) and install the new version
the same way: replace the app in Applications with the new download and run
the `xattr` line again, or run `git pull` in the folder you built from and
repeat the last four commands. Your history and settings are kept.

**To uninstall**, quit it and delete `/Applications/ClipShelf.app`. Delete
`~/Library/Application Support/ClipShelf` as well if you do not want to keep
the history.

To have it start with your Mac, tick **Open when Mac starts** in
[Preferences](#preferences).

## First steps

**1. Copy things as you always do.** Every ⌘C in any app is added to the
history. Nothing to press, nothing to confirm.

**2. Open the history.** Press **⌥⌘V** (Option-Command-V) in any app, or
click the icon in the menu bar. The newest item is at the top and already
selected.

**3. Paste an item.** Double-click a text or link card, or use **↑** and
**↓** to select a card and press **Return**. The panel closes and ClipShelf
pastes at the insertion point in the previous app.

> Automatic paste uses permission to send ⌘V to the destination. In **System
> Settings › Privacy & Security**, look for **Device Control and Data Access**
> or **Accessibility**. This permission is broad. Enable it only for a build
> you trust. You can also single-click to copy, close the panel and press ⌘V yourself.

**4. Or only copy it.** Click a card and it is back on the clipboard, with
its formatting; the card says so and the panel stays open. On a formatted
item, **Copy as Plain Text** gives you the words without the fonts and
colors.

<p align="center">
  <img src="docs/images/copy.png" width="282" alt="Single click confirms the copy">
  <img src="docs/images/copy-plain.png" width="282" alt="Copy as Plain Text on a formatted card">
</p>

**5. Keep what you reuse.** Click the star on a card (or press ⌘D) to make it
a favorite. The star in the header, or the → key, shows only your favorites.
Clear History keeps favorites. Starring a password does not extend its lifetime.

**6. Find something.** Just start typing. The search looks at the text of
every item and at the name of the app it came from, so typing "xcode" finds
everything copied in Xcode.

<p align="center">
  <img src="docs/images/favorites-search.png" width="282" alt="Favorite cards">
  <img src="docs/images/search-by-app.png" width="282" alt="Search by source app">
</p>

**7. Remove something.** Select a card and press **Delete**. To remove
everything except favorites, click the gear and choose **Clear History…**.

**8. Close.** Press Escape or click anywhere else.

## Tools and privacy

Use ⌘1–9 for the first nine results, ⇧Return for plain text, Space to preview
and ⌘E to edit. Mark cards in order with ⌘-click or ⇧Space. Return combines
them (one line per text clip). ⌘J queues them for repeated ⌃⌥⌘V in other apps.
Use ⌘Z outside search within 15 seconds to restore the last ordinary deletion.

Right-click to name a snippet (also favorites it), assign a collection,
review JSON, adjust Persian spacing and digits, convert colors, clean links,
generate QR codes, extract text or resize and convert images. Blank names
remove labels. ⌃⌥⌘S opens snippets. Names and OCR stay local. Search includes
full text and recognized image text. Recognition languages depend on Vision.
File cards show the combined size of accessible regular files. Mixed pastes depend on target
app support. Tools includes compact mode, collections and optional Touch ID
or Mac password authentication. Drag vertically to resize.

⌃⌥⌘P pauses recording until resumed or quit. The status menu also offers
5, 15 and 60 minutes. Pausing does not stop sync of existing items.

On first launch this build migrates prior local content and images to AES-GCM.
The local key lives in Keychain. Keep it with your backups and avoid opening
this history with an older build. Timestamps, kinds, app names, sizes and
content hashes remain visible. Search uses an in-memory index.

## Every key and click

| Action | Result |
|---|---|
| Click the menu-bar icon, or press ⌥⌘V | Opens or closes the history, newest first |
| Click a card | Copies it with its original formatting. The card shows "Copied to clipboard" and the panel stays open |
| Double-click text or a link | Closes the panel and pastes into the previous app with the original formatting |
| **Copy as Plain Text** (appears on formatted cards under the pointer or the selection), or ⇧⌘C | Copies only the plain text |
| The star on a card, or ⌘D | Adds it to Favorites, or removes it. A favorite always shows its star, is never deleted by the retention setting and survives Clear History |
| The star in the header, or → and ← | Switches to Favorites and back |
| Start typing, or ⌘F | Searches the text of every item and the name of the app it came from. Upper and lower case, accents, and Persian/Arabic spelling variants are ignored; every word must match. The ⓧ in the field clears the search |
| ↑ / ↓ | Move the selection, also while the search field has focus |
| ⌘↑ / ⌘↓, Home / End, Page Up / Page Down | Jump through the list |
| Tab, Shift-Tab | Move keyboard focus through the search field, the star button, the gear button and the list. Space or Return presses the focused button |
| Right-click a card, or ⌃Return | Opens the card menu with copy, paste, favorites, deletion and tools for that content type |
| Return, or ⌘V | Copies the selected card, closes the panel and pastes into the app you were in |
| ⌘C | Copies the selected card without closing |
| Delete | Removes the selected card from the history (in the search field it edits the text) |
| Escape | Clears the search if there is one; otherwise closes the panel |
| A click outside | Closes the panel |
| ⌘, | Opens Preferences |
| Gear button, or right-click the menu-bar icon | Menu: Clear History…, Paste, Show Clipboard History, Switch to/from Favorites, Preferences…, Quit |

Under its text each card names the app the item came from and how long ago it
was copied ("Notes · 5m", "Preview · 2h · 1600 × 500"); an item from Universal
Clipboard says "Another device". Favorites carry a gold star.

While the search field holds text, ← and → move the insertion point as in any
text field; press Tab (or clear the search) to use them for Favorites again.
Every time the panel opens it shows the whole history with an empty search.

An item you copy from the panel moves to the top of the history when the panel
closes, not while you are looking at the list.

## What is recorded, and what never is

Recorded for each copy: the content in every format the source app offered,
its kind, when it was copied, the app it came from, and whether it arrived from
another Apple device through Universal Clipboard.

Every copy is kept, whatever it is:

| What was copied | Kept as | Card |
|---|---|---|
| Text, with or without formatting | Every text format the app offered | The text, in its own fonts and colors when it has them |
| A web or mail address on its own | The same | The address |
| Files in Finder | References to the files (not their contents: if a file is moved or deleted, its item can no longer be pasted) | The file names |
| A picture | The picture, plus whatever the app offered with it, such as its own format or the address it came from | The picture |
| Anything else: a shape or layer from a drawing app, a PDF, a contact, a calendar event, a color, audio or video | Every format the app offered, byte for byte | A symbol and a name: "PDF document", "Contact", "Keynote data" |

An item of the last kind pastes back exactly as it was copied, so a shape
copied in Keynote pastes into Keynote as a shape. Apps that do not understand
the format will not accept it, just as with the original copy. A picture
copied from an app that also offers its own format likewise pastes back into
that app as the original object rather than as a flat picture.

Never recorded:

- Anything a password manager marks as secret (`org.nspasteboard.ConcealedType`),
  unless you turn on [Keep passwords](#keeping-passwords).
- Anything marked `org.nspasteboard.TransientType` or
  `org.nspasteboard.AutoGeneratedType`: content that is only passing through
  the clipboard, or that an app put there without you copying it.
- Copies made while an app on the ignore list is frontmost.
- A single item larger than 20 MB.
- Whatever was already on the clipboard when the app started.
- Universal Clipboard items, files, images or other data when the matching
  setting excludes them.
- Text that is only spaces and line breaks.

### Keeping passwords

Password managers such as Passwords and 1Password mark what they copy as
secret, and ClipShelf leaves it alone. If you want the history to hold
passwords too, tick **Keep passwords** in Preferences. From then on:

- A copied password gets a card that says **Password**, the app it came from
  and when. The password itself is never shown, anywhere in the app, and
  VoiceOver does not read it.
- You paste it like any other item: select the card and press Return.
- Search does not look inside it. Typing "password", or the name of the
  password manager, finds the cards.
- It is **never synced**, whatever the sync setting.
- It goes back on the clipboard with the same secret mark, so other
  clipboard tools keep leaving it alone.

<p align="center">
  <img src="docs/images/password.png" width="282" alt="A card that reads Password, Hidden, from the Passwords app">
</p>

Concealed items expire after 30 seconds, including favorites. While running,
ClipShelf also clears an unchanged concealed clipboard after 30 seconds.
The same characters copied from
an ordinary app (a note, a web page) were never secret to ClipShelf and are
recorded as normal text either way.

<p align="center">
  <img src="docs/images/other-data.png" width="282" alt="Cards for Keynote data, a contact and a PDF document, each saying it pastes back as it was copied">
</p>

Copying something that is already in history moves it to the top instead of
adding a duplicate. Items older than the retention setting (30 days by default)
are deleted at launch and then hourly; favorites are exempt from this schedule. Concealed items expire separately.

## Preferences

Choose **Preferences…** from the gear menu (or from the menu-bar icon's
right-click menu), or press ⌘, while the panel is open. Changes apply at once;
**Done**, Escape or ⌘W closes the window.

<p align="center">
  <img src="docs/images/preferences.png" width="300" alt="The Preferences window">
</p>

| Setting | Effect |
|---|---|
| **Universal Clipboard** | When off, items copied on your other Apple devices are not added to the history |
| **Sync history between my Macs** | Shares the history with your other Macs through a folder in iCloud Drive. Off until you turn it on; see [Sync between your Macs](#sync-between-your-macs) |
| **Collect from clipboard** | *All* (everything that is copied), *Text only* (no images, files or other data) or *Text and images* (no files or other data) |
| **Keep passwords** | Also keeps what password managers mark as secret, as hidden cards. Off until you turn it on; see [Keeping passwords](#keeping-passwords) |
| **Keep history for** | 1 day, 7 days, 30 days (the default), 90 days, 1 year or Forever. A shorter period removes older items straight away; favorites are exempt from this schedule |
| **Shortcuts** | The checkbox turns a shortcut on or off. Click the shortcut itself, then press the new keys |
| **Restore Defaults** | Puts both shortcuts back to ⌥⌘V and → (←), switched on |
| **Ignore data from these apps** | **+** picks one or more apps; nothing copied while one of them is frontmost is recorded. **−** removes the selected app |
| **Open when Mac starts** | Registers the app as a login item. It is off until you turn it on |

**Recording a shortcut.** While a row shows "Press keys", the next key press
becomes its shortcut and nothing else reacts to the keyboard, so pressing the
current ⌥⌘V does not open the panel. Escape on its own cancels. A shortcut
that cannot work is refused with a reason and recording continues:

- *Show Clipboard History* works in every app, so it needs ⌘, ⌥ or ⌃ (or a
  function key). If another app already owns the keys, macOS refuses them and
  the previous shortcut is kept.
- *Switch to/from Favorites* only works inside the panel. It can be an arrow
  or function key on its own, but not a key that types into the search field,
  and not a key the panel already uses (Return, Escape, ↑, ↓, ⌘F, ⌘V and so
  on). With the default → (←), → opens Favorites and ← goes back; any other
  shortcut switches both ways.
- The two shortcuts cannot be the same.

The menus show whatever shortcuts are currently set.

**Login item.** macOS can ask you to approve the login item, or you can remove
it under *System Settings › General › Login Items*; the checkbox shows the
system's real state each time the window opens. macOS registers the copy of
the app that is running, so move the app to `/Applications` before turning
this on for everyday use; a copy in the build folder is replaced by the next
build.

## Sync between your Macs

ClipShelf can keep the same history on every Mac you use. The Macs share a
folder named **ClipShelf Sync** at the top of your iCloud Drive; iCloud
carries the files, so the Macs need the same Apple Account with iCloud Drive
turned on and a shared sync key.

**Turning it on**

1. Install ClipShelf on each Mac (build it there, or copy `ClipShelf.app`
   over and run the `xattr -cr` step from [Install](#install)).
2. On the first Mac open Preferences and tick **Sync history between my
   Macs**. macOS may ask whether ClipShelf may access files in iCloud Drive:
   allow it. The line under the checkbox reads "Up to date at …" within a
   few seconds, and the folder appears in iCloud Drive.
3. Wait until **ClipShelf Sync** shows up in iCloud Drive on the second Mac
   (Finder › iCloud Drive). Authenticate in **Sync Key** on the first Mac,
   then choose **Copy Current Key**. Transfer it privately. With sync off on
   the other Mac, open **Sync Key**, paste and choose **Use Entered Key**
   before enabling sync. Turning it on only
   once the folder has arrived avoids the two Macs each creating one.

From then on each Mac writes its changes to the folder about two seconds
after they happen and looks for the others' changes every thirty seconds. How
soon a change arrives is up to iCloud: usually well under a minute, longer on
a slow connection or in Low Power Mode. A Mac that was asleep or offline
catches up when it is back.

**What is shared**

| | |
|---|---|
| Items | Text, formatted text, links, pictures and other data, with every format that was copied, so they paste on the other Mac as they would on the first |
| Use | Copying or pasting an item from the history moves it to the top everywhere |
| Stars | A favorite is a favorite on every Mac; if two Macs disagree, the later change wins |
| Deleting | An item you delete is deleted everywhere, and **Clear History** clears every Mac (favorites stay), unless the item was copied or used again somewhere after you deleted it |

**What is not**

- **Copied files.** A copied file is only the file's name and place on that
  Mac, which means nothing on another one.
- **Passwords.** A password kept with *Keep passwords* stays on the Mac where
  it was copied.
- **Anything ClipShelf does not record**: apps in the ignore list, kinds
  switched off under *Collect from clipboard*. Those settings are per Mac, so
  set them on each.
- **Settings**, including *Keep history for*. Each Mac removes items when its
  own period ends; a Mac that keeps items longer keeps its copies. An item
  that has expired on one Mac leaves the shared folder, so a Mac that joins
  later receives what the Macs with the shortest period still have.
- **iPhone and iPad.** There is no ClipShelf for them. Universal Clipboard
  still brings what you copy there into the history.

**Privacy.** New sync files are encrypted before upload. Keep your shared
key private. Different keys create separate folders. Previous plaintext cloud
files are left untouched. Each upgraded Mac publishes its local history when
enabled. File names still include content hashes.

**Turning it off.** Untick the box. That Mac stops reading and writing the
folder; its history stays as it is, and so does the folder. To remove the
shared copy as well, untick the box on every Mac and delete **ClipShelf
Sync** from iCloud Drive. If you turn sync on again later, the first Mac
writes its whole history into a new folder.

**If it does not work.** The line under the checkbox says what is wrong:

- *iCloud Drive is not turned on on this Mac*: turn it on under *System
  Settings › your name › iCloud › Drive*.
- *ClipShelf is not allowed to use iCloud Drive*: allow it under *System
  Settings › Privacy & Security › Files and Folders*. A rebuilt copy of the
  app counts as a new app there (see [Code signing](docs/DEVELOPMENT.md#code-signing)), so
  macOS may ask again after an update.
- *Waiting for N items to arrive from iCloud*: iCloud has announced files it
  has not delivered yet. Nothing to do but wait; a cloud icon next to the
  folder in Finder shows the same thing.
- If iCloud Drive shows both **ClipShelf Sync** and **ClipShelf Sync 2**, two
  Macs created the folder at the same moment. Untick the box on every Mac,
  delete both folders, and turn sync on one Mac at a time as described above.

<p align="center">
  <img src="docs/images/sync.png" width="300" alt="The Sync history between my Macs checkbox, turned on, with the line Up to date under it">
</p>

## iPhone and iPad

There is no ClipShelf for iPhone or iPad, and there cannot be one that works
the same way: iOS does not let an app watch the clipboard in the background.
Apple's **Universal Clipboard** covers most of the need, with the same Apple
Account, Wi-Fi, Bluetooth and Handoff turned on:

- What you copy on the iPhone or iPad and paste on the Mac is added to the
  history (leave **Universal Clipboard** ticked in Preferences).
- An item you pick from the history on the Mac can be pasted on the iPhone or
  iPad for the next couple of minutes.

## Privacy

- **It stays on your Mac.** The app makes no network connections. There is no
  account, no telemetry and no update check.
- **Passwords are skipped.** Password managers mark what they copy as secret,
  and ClipShelf records nothing with that mark unless you turn on
  [Keep passwords](#keeping-passwords). Even then a password is hidden on its
  card and never synced.
- **You choose the apps.** Add an app under *Ignore data from these apps* and
  nothing copied while it is in front is recorded.
- **You choose how long.** *Keep history for* removes older items for you;
  Delete removes one item now, and Clear History removes all but favorites.
- **Sync is your choice.** It is off until you turn it on, and then the
  history goes to your own iCloud Drive and nowhere else. Read
  [its privacy note](#sync-between-your-macs) first.

## Where your data is

```
~/Library/Application Support/ClipShelf/
├── History.sqlite        the history database (plus -wal and -shm files)
├── Images/               one file per copied image
└── Thumbnails/           legacy cache, now generated in memory
```

The folder is readable by your user account only. Deleted items are
overwritten in the database file (`PRAGMA secure_delete`), and an image's file
and thumbnail are removed with its item.

With **Sync history between my Macs** turned on there is a second copy, in
iCloud Drive:

```
~/Library/Mobile Documents/com~apple~CloudDocs/ClipShelf Sync/Encrypted-<key fingerprint>/
├── items/<hash>.payload      an item's content, every format that was copied
├── items/<hash>.meta.json    when it was last used and whether it is a favorite
├── deleted/<hash>.json       "this item was deleted", kept for 60 days
└── deleted/clear-<mac>.json  "history was cleared"
```

`<hash>` is the SHA-256 of the content, the same value the database uses to
recognise a repeated copy. A deleted item's two files are removed; what stays
for 60 days is the note with its hash, so that a Mac that was away learns of
the deletion.

## Accessibility

**VoiceOver.** The history is a table, and each card is one row with a
description such as "Favorite link from Safari: https://example.com" or
"Image, 1200 by 900 pixels from Preview". The card's buttons are not separate
stops; they are the row's actions (VO-⌘-Space): Paste, Copy, Copy as Plain
Text, Add to or Remove from Favorites, and Delete. VO-Space copies the card,
and VO-Shift-M opens its menu. All the panel's own keys work with VoiceOver
on, so Return pastes the card you are on.

Things that are only drawn are also spoken: "Copied to clipboard", the number
of results after each change to the search, "Favorites, 3 items" when the view
changes, and the card that takes a deleted card's place. While you type in the
search field, ↑ and ↓ read the card they move to. In Preferences, starting to
record a shortcut and the reason a shortcut was refused are spoken as well.

**Keyboard only.** Everything in the panel can be reached without a pointer;
the table under [Using the panel](#every-key-and-click) lists the keys. Tab stops
at every control in the panel whatever the system's *Keyboard navigation*
setting, because a menu-bar app has no menu bar to fall back on. The gear's
menu holds the commands that have no key of their own (Clear History… and
Quit): Tab to the gear and press Space. The menu-bar icon is reached the way
every status item is (⌃F8, then the arrow keys). The Preferences window is a
standard window: Return is Done, Escape closes it, the ignore list takes the
arrow keys and Delete, and its checkboxes and pop-ups are reached with Tab
when *Keyboard navigation* is on in System Settings › Keyboard.

**Increase contrast.** With this on (System Settings › Accessibility ›
Display), cards get a solid outline and a more opaque background, the
highlight border is thicker, and the stars, the magnifier and the secondary
text are drawn at full strength. The change applies at once.

**Reduce motion.** The app's one animation is the short fade of "Copied to
clipboard". With Reduce motion on, the confirmation appears and disappears
without it. The panel itself opens and closes instantly either way.

**Light and dark.** Everything follows the system appearance, live. A
formatted card keeps the background it was copied with, and the controls on
it choose dark or light to stay readable on that background.

## Questions and problems

**I cannot find the icon.** It is a small clipboard among the icons at the
right of the menu bar. On a MacBook with a notch, a full menu bar hides the
icons that do not fit; quit a menu-bar app or two, or just use ⌥⌘V, which
works whether or not the icon is visible.

**The panel closes but nothing appears.** In an empty TextEdit document,
choose a test clip and press Return. If nothing appears, press ⌘V. If manual
paste works, check the permission to send keystrokes. After an update the
switch can still look enabled even when the new build lacks permission.

1. Quit ClipShelf from its menu.
2. In **System Settings › Privacy & Security**, open **Device Control and Data Access** or **Accessibility**.
3. Select only **ClipShelf**, click **−** and authenticate on the Mac if prompted.
4. Click **+**, select `/Applications/ClipShelf.app` and verify that its switch is on.
5. Relaunch from Applications. In a blank document, open history with ⌥⌘V and double-click a text card. Check that it appears exactly once. Repeat with Return.

**The panel stays open.** A single click copies. Click twice quickly on the
text of the same card. If Return works, leave permissions unchanged.

**⌥⌘V does nothing.** Another app may own that shortcut. Open Preferences
from the menu-bar icon (right-click › Preferences…), click the shortcut and
press different keys.

**Something I copied is not in the history.** Check, in this order: the app
you copied from is not in the ignore list; *Collect from clipboard* is set to
*All*; the item is not larger than 20 MB; it did not come from a password
manager (passwords are kept only with [Keep passwords](#keeping-passwords)
turned on).

**Nothing at all is recorded.** Check that ClipShelf is running: its icon is
in the menu bar, or ⌥⌘V opens the panel. Recent versions of macOS can also
ask whether an app may read the clipboard ("paste from other apps"); if macOS
asks about ClipShelf, choose to always allow it, because without that
nothing can be recorded.

**Can it start by itself?** Yes: tick **Open when Mac starts** in
Preferences.

**Sync does not work.** The line under the checkbox says why; see
[If it does not work](#sync-between-your-macs).

**Is my history sent anywhere?** No. See [Privacy](#privacy).

## For developers

ClipShelf is written in Swift with AppKit and SwiftUI; its one dependency is
[GRDB](https://github.com/groue/GRDB.swift). How to build and test it, how it
is put together, and the checklists for testing it by hand are in
[docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).
