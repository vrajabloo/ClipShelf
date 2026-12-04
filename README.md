# ClipShelf

A menu-bar clipboard manager for macOS 14 and later. It records what you copy
(text, rich text, links, files, images and other data), keeps it searchable,
and puts any item back on the clipboard with its original formatting. If you
turn it on, your Macs share one history through iCloud Drive.

> **Status: all five milestones are complete.** (a) clipboard monitor and
> storage, (b) the history panel, (c) Favorites and search, (d) preferences,
> shortcuts and launch at login, (e) accessibility and polish.

## Requirements

- macOS 14 or later
- Xcode 16 or later (the project uses folder-synchronized groups)
- Network access on the first build, to fetch the one dependency

## Build and run

Open `ClipShelf.xcodeproj` in Xcode and press **Run**, or from Terminal:

```bash
xcodebuild -project ClipShelf.xcodeproj -scheme ClipShelf -configuration Debug -derivedDataPath build build
```

```bash
open build/Build/Products/Debug/ClipShelf.app
```

The app has no Dock icon. Look for the clipboard icon in the menu bar. Click
it, or press ⌥⌘V anywhere, to open the history. To quit, use the gear menu in
the panel or right-click the menu-bar icon.

Run the unit tests:

```bash
xcodebuild -project ClipShelf.xcodeproj -scheme ClipShelf -derivedDataPath build test
```

The tests use private pasteboards and temporary folders. They never read your
real clipboard or touch your real history or your iCloud Drive; the sync tests
run two histories against a temporary folder.

A second group of tests opens the real panel and the preferences window with
sample content, sends them key presses and clicks, and saves pictures of them.
It is off by default because the windows (and, for a moment, two menus) appear
on screen for about fifteen seconds. To run it, name a folder for the
pictures:

```bash
TEST_RUNNER_CLIPSHELF_SNAPSHOT_DIR="$PWD/build/snapshots" xcodebuild -project ClipShelf.xcodeproj -scheme ClipShelf -derivedDataPath build test
```

The pictures show the content on a flat background; the blurred backdrop is
drawn by the window server and only exists on screen. Leave the mouse and
keyboard alone while this group runs: the panel takes the keyboard, and it
closes on a click anywhere else, exactly as it does in normal use. A test
that loses its panel fails; run the group again.

## Install

Build the Release version, copy it to Applications and start it:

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

The `xattr` step matters when the project folder is synced (iCloud Desktop,
for example): the sync adds file attributes to the built app that make its
code signature invalid, and the copy would carry them along. To update, quit
ClipShelf from the gear menu and repeat the steps. To uninstall, quit it and
delete `/Applications/ClipShelf.app` and, if you no longer want the history,
`~/Library/Application Support/ClipShelf`.

## Using the panel

| Action | Result |
|---|---|
| Click the menu-bar icon, or press ⌥⌘V | Opens or closes the history, newest first |
| Click a card | Copies it with its original formatting. The card shows "Copied to clipboard" and the panel stays open |
| **Copy as Plain Text** (appears on formatted cards under the pointer or the selection), or ⇧⌘C | Copies only the plain text |
| The star on a card, or ⌘D | Adds it to Favorites, or removes it. A favorite always shows its star, is never deleted by the retention setting and survives Clear History |
| The star in the header, or → and ← | Switches to Favorites and back |
| Start typing, or ⌘F | Searches the text of every item and the name of the app it came from. Upper and lower case, accents, and Persian/Arabic spelling variants are ignored; every word must match. The ⓧ in the field clears the search |
| ↑ / ↓ | Move the selection, also while the search field has focus |
| ⌘↑ / ⌘↓, Home / End, Page Up / Page Down | Jump through the list |
| Tab, Shift-Tab | Move keyboard focus through the search field, the star button, the gear button and the list. Space or Return presses the focused button |
| Right-click a card, or ⌃Return | Opens the card's menu: Paste, Copy, Copy as Plain Text, Add to Favorites, Delete |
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

### Pasting needs the Accessibility permission

Pasting into another app means pressing ⌘V on your behalf, which macOS allows
only for apps you have approved under *System Settings › Privacy & Security ›
Accessibility*. The first time you press Return, ClipShelf explains this and
then shows the system prompt. Until you approve it, Return still copies the
item and closes the panel; you press ⌘V yourself. Nothing else in the app
needs this permission. See [Code signing](#code-signing) for why a rebuilt
copy asks again.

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
the table under [Using the panel](#using-the-panel) lists the keys. Tab stops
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

## Preferences

Choose **Preferences…** from the gear menu (or from the menu-bar icon's
right-click menu), or press ⌘, while the panel is open. Changes apply at once;
**Done**, Escape or ⌘W closes the window.

| Setting | Effect |
|---|---|
| **Universal Clipboard** | When off, items copied on your other Apple devices are not added to the history |
| **Sync history between my Macs** | Shares the history with your other Macs through a folder in iCloud Drive. Off until you turn it on; see [Sync between your Macs](#sync-between-your-macs) |
| **Collect from clipboard** | *All* (everything that is copied), *Text only* (no images, files or other data) or *Text and images* (no files or other data) |
| **Keep history for** | 1 day, 7 days, 30 days (the default), 90 days, 1 year or Forever. A shorter period removes older items straight away; favorites are never removed |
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
turned on, and nothing else: no server, no account with anybody, no Apple
developer membership.

**Turning it on**

1. Install ClipShelf on each Mac (build it there, or copy `ClipShelf.app`
   over and run the `xattr -cr` step from [Install](#install)).
2. On the first Mac open Preferences and tick **Sync history between my
   Macs**. macOS may ask whether ClipShelf may access files in iCloud Drive:
   allow it. The line under the checkbox reads "Up to date at …" within a
   few seconds, and the folder appears in iCloud Drive.
3. Wait until **ClipShelf Sync** shows up in iCloud Drive on the second Mac
   (Finder › iCloud Drive), then tick the same box there. Turning it on only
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
- **Anything ClipShelf does not record**: password-manager items, apps in the
  ignore list, kinds switched off under *Collect from clipboard*. Those
  settings are per Mac, so set them on each.
- **Settings**, including *Keep history for*. Each Mac removes items when its
  own period ends; a Mac that keeps items longer keeps its copies. An item
  that has expired on one Mac leaves the shared folder, so a Mac that joins
  later receives what the Macs with the shortest period still have.
- **iPhone and iPad.** There is no ClipShelf for them. Universal Clipboard
  still brings what you copy there into the history.

**Privacy.** Turning this on puts your clipboard history in your iCloud
Drive, as ordinary files that anything with access to your iCloud Drive can
read. They are protected the way the rest of your iCloud Drive is: encrypted
in transit and on Apple's servers, and end-to-end encrypted only if you have
turned on Advanced Data Protection for iCloud. That is why the setting is off
until you choose it. Leave it off on a Mac whose history should stay on that
Mac.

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
  app counts as a new app there (see [Code signing](#code-signing)), so
  macOS may ask again after an update.
- *Waiting for N items to arrive from iCloud*: iCloud has announced files it
  has not delivered yet. Nothing to do but wait; a cloud icon next to the
  folder in Finder shows the same thing.
- If iCloud Drive shows both **ClipShelf Sync** and **ClipShelf Sync 2**, two
  Macs created the folder at the same moment. Untick the box on every Mac,
  delete both folders, and turn sync on one Mac at a time as described above.

### Testing sync by hand

You need two Macs signed in to the same Apple Account, called A and B here.

1. **First sync.** With a few items in A's history, turn sync on on A, then
   on B once the folder has arrived. Within a minute or so B's panel shows
   A's items in the same order, with the same source apps and times, and A
   shows whatever B had.
2. **A new copy.** Copy a sentence on A. It appears at the top of B's panel
   without anything being done on B. Do the same with a picture and with
   formatted text from a web page; on B the formatted text pastes with its
   formatting.
3. **Use.** On B, select an older item and press Return. On A it moves to the
   top.
4. **Star.** Star an item on A; it shows in Favorites on B. Remove the star
   on B; it leaves Favorites on A.
5. **Delete.** Delete an item on A; it disappears from B. Its two files are
   gone from `ClipShelf Sync/items`.
6. **Clear History.** Star one item, then choose Clear History on A. B is left
   with the favorites only.
7. **Offline.** Turn Wi-Fi off on B, copy two things on A and delete a third,
   then turn Wi-Fi back on. B catches up with all three changes.
8. **A copied file.** Copy a file in Finder on A. It is in A's history and
   never shows up on B.
9. **Off.** Untick the box on B and copy something on A. B does not get it.
   Tick it again: B gets it.
10. **A password.** Copy a password from a password manager on A. It is in
    neither history and not in the folder.

## Testing milestone (e) by hand

*VoiceOver* (⌘F5 turns it on and off):

1. **Open.** Press ⌥⌘V. VoiceOver says "Clipboard History" and reads the
   first card: its kind, the app it came from and its first words.
2. **Move.** ↓ and ↑ read each card as it is highlighted. A favorite's
   description starts with "Favorite".
3. **Actions.** On a card press VO-⌘-Space: the list offers Paste, Copy, Add
   to Favorites and Delete (plus Copy as Plain Text on a formatted card).
   Choose Add to Favorites: you hear "Added to Favorites".
4. **Copy.** Press ⌘C: you hear "Copied to clipboard".
5. **Search.** Type a word: after each change you hear the number of results.
   ↓ reads the next result while the insertion point stays in the field.
6. **Favorites.** Press Escape to clear the search, then →: "Favorites, N
   items". ← : "All items, N items".
7. **Delete.** With the list focused press Delete: "Deleted", followed by the
   card that is now highlighted.
8. **Header.** VO-navigate to the header: "Search clipboard history", "Show
   Favorites" and "Menu" are announced as a search field and two buttons.
9. **Preferences.** Open them (⌘,). Every control has a name; pressing a
   shortcut announces "Press the new shortcut, or Escape to cancel."

*Keyboard only* (VoiceOver off):

10. **Tab loop.** Open the panel and press Tab four times: the insertion
    point appears in the search field, then a blue outline on the star, then
    on the gear, then focus is back on the list. Shift-Tab goes the other
    way.
11. **Buttons.** With the outline on the star press Space: Favorites. Space
    again: back. With the outline on the gear press Space: the menu opens and
    the arrow keys and Return work in it.
12. **Star by key.** Select a card and press ⌘D: its star turns gold. ⌘D
    again removes it.
13. **Plain text by key.** Select a formatted card and press ⇧⌘C, then paste
    into TextEdit: no formatting.
14. **Card menu.** Press ⌃Return: the menu opens beside the selected card,
    with the shortcut next to each command. Right-click another card: that
    card becomes the highlighted one and the menu is its own.

*Display settings* (System Settings › Accessibility › Display):

15. **Increase contrast.** Turn it on with the panel closed, then open the
    panel: every card has a clear outline, the unselected header star is
    easy to see, and the selected card's border is thicker. Turn it off: the
    lighter look is back the next time the panel is drawn.
16. **Reduce motion.** Click a card with it off: "Copied to clipboard" fades
    in and out. Turn it on and click again: it appears and disappears at
    once.
17. **Dark mode.** Switch to Dark with the panel open: the header's star and
    gear turn light, the cards darken, and formatted cards keep their own
    backgrounds.

*Polish:*

18. **Icon.** In Finder, `ClipShelf.app` shows a blue clipboard icon. The
    same icon appears in the Accessibility and Login Items lists.

## Testing milestone (d) by hand

1. **Open.** Open the panel, click the gear and choose Preferences…. The panel
   closes and a 300-point-wide window titled "Clipboard History" appears in
   the middle of the screen, with no close button. Open it also with ⌘, from
   the panel and from the menu-bar icon's right-click menu.
2. **Close.** Done, Escape and ⌘W each close it, and the app you were in is
   active again.
3. **Collect.** Set "Collect from clipboard" to *Text only*, copy an image
   (⌃⇧⌘4 and drag): it does not appear in the history. Set it back to *All*
   and copy the image again: it appears.
4. **Retention.** The pop-up offers the six periods and keeps your choice
   after quitting and reopening the app.
5. **Record the global shortcut.** Click ⌥⌘V in the Shortcuts list: it reads
   "Press keys". Press a plain letter: a red note says a modifier is needed
   and it keeps listening. Press ⌃⌥⌘H: the row shows ⌃⌥⌘H. Close the window;
   ⌃⌥⌘H now opens the panel in any app and ⌥⌘V does not. The gear menu shows
   ⌃⌥⌘H next to Show Clipboard History.
6. **Cancel recording.** Click a shortcut and press Escape: nothing changes.
7. **Turn a shortcut off.** Untick Show Clipboard History: the keys no longer
   open the panel (the menu-bar icon still does) and the menu shows no
   shortcut for it. Tick it again.
8. **Favorites shortcut.** Record ⌘B for Switch to/from Favorites. In the
   panel ⌘B switches to Favorites and back, and → and ← no longer do. Try to
   record ↓ or Return: refused, "The panel already uses that shortcut."
9. **Restore Defaults.** The button is dimmed while both shortcuts are the
   defaults. After the changes above, click it: ⌥⌘V and → (←) are back and
   work.
10. **Ignore list.** Click **+**, choose TextEdit and click Ignore: it appears
    in the list with its icon. Copy something in TextEdit: not recorded. Copy
    in another app: recorded. Select TextEdit in the list and click **−**;
    copying in TextEdit is recorded again.
11. **Universal Clipboard.** With the box unticked, copy on an iPhone or iPad
    signed in to the same Apple Account and paste on the Mac: the item is not
    added to the history. Tick it and repeat: the item appears with a cloud
    icon.
12. **Open when Mac starts.** Tick the box: ClipShelf appears under *System
    Settings › General › Login Items*. Log out and in: the menu-bar icon is
    there. Untick it and it is gone from the list.
13. **Appearance.** Switch macOS between light and dark with the window open:
    it follows.

## Testing milestone (c) by hand

With the app running and a dozen or so items in the history:

1. **Header.** The panel's top row has a rounded "Search" field with a
   magnifier, a faint star and the gear. The star and the gear get a soft
   background under the pointer.
2. **Star a card.** Point at a card: a faint star appears at its bottom
   right. Click it: the star turns gold and stays when the pointer leaves.
   Click it again: it is removed.
3. **Favorites view.** Star two or three cards, then click the star in the
   header (or press →). Only the starred cards remain, the panel shrinks to
   fit them, and the header star is gold. Press ← or click the star again:
   the whole history is back.
4. **Unstar in Favorites.** In the Favorites view click a card's star: the
   card leaves the view at once. With nothing starred the view says "No
   favorites yet".
5. **Type to search.** Open the panel and just type a word from one of your
   items. The text goes into the search field and the list narrows as you
   type. Try different capitalisation, a word without its accent (`cafe` for
   `café`), a Persian word, and the name of an app (`safari`): each finds the
   matching cards. Two words find only cards containing both.
6. **Keys while searching.** ↑ and ↓ move through the results. Return pastes
   the selected result. Backspace deletes a character and never a card. ← and
   → move the insertion point. ⌘A and ⌘X work in the field.
7. **Escape.** With search text, Escape clears it and the panel stays open. A
   second Escape closes the panel.
8. **No results.** Type something that matches nothing: "No results".
9. **⌘F and Tab.** ⌘F puts the insertion point in the search field. Tab moves
   focus on through the star and the gear to the list, and from the list
   back to the field.
10. **Search inside Favorites.** Switch to Favorites and type: only favorites
    are searched.
11. **Menu.** The gear menu has "Switch to Favorites" with → next to it; in
    the Favorites view it reads "Switch from Favorites" with ←. Right-click
    the menu-bar icon with the panel closed and choose it: the panel opens on
    Favorites.
12. **Favorites are kept.** Star a card, choose Clear History… from the gear
    menu and confirm: the starred card is the only one left.
13. **Fresh start.** Close the panel while searching or in Favorites and open
    it again: whole history, empty search.

## Testing milestone (b) by hand

With the app running:

1. **Open and close.** Click the menu-bar icon: the panel opens under it.
   Click the icon again, press Escape, or click anywhere outside: it closes.
   Press ⌥⌘V in any app: it opens; press ⌥⌘V again: it closes.
2. **Empty state.** On a fresh install the panel is short and says "No
   clipboard history yet".
3. **Cards.** Copy a few lines of code or plain text, a paragraph in Persian
   or Arabic, some styled text from TextEdit or a web page, a link, an image
   (for example a screenshot with ⌃⇧⌘4), and a file in Finder. Open the panel:
   one card each, newest on top. Plain text is monospaced; the Persian
   paragraph is right-aligned with joined letters; styled text keeps its
   fonts and colors on a white card; the image fills its card; the file shows
   its name. Each card has the source app's icon at the bottom left, followed
   by the app's name and how long ago the item was copied ("Notes · 5m"); an
   image also shows its size in pixels. Text that does not fit is cut at the
   last whole line, without "…".
4. **Live update and size.** With one or two items the panel is short. Run
   `sleep 5; date | pbcopy` in Terminal and open the panel before the five
   seconds are up: the new card appears at the top while the panel is open,
   and the panel grows with its content, up to 633 pt, then scrolls.
5. **Hover and selection.** Move the pointer over the cards: the one under it
   gets a blue border and tint. Press ↓ and ↑: the highlight follows the
   keyboard and the list scrolls to keep it visible.
6. **Click to copy.** Click a card: it dims and shows "Copied to clipboard"
   for about a second, the panel stays open. Paste somewhere: you get the
   item with its formatting.
7. **Copy as Plain Text.** Point at a styled card and click the button. Paste
   into TextEdit (rich text mode): no fonts or colors.
8. **Return to paste.** Put the cursor in a text field, press ⌥⌘V, choose a
   card with the arrow keys, press Return. The first time, a dialog explains
   the Accessibility permission; approve ClipShelf in System Settings, then
   try again: the panel closes and the item is pasted where the cursor was.
9. **Delete.** Select a card and press Delete: it disappears and the selection
   moves to its neighbour.
10. **Menu.** Click the gear: Clear History… asks for confirmation and then
    removes everything except Favorites. Right-click the menu-bar icon: the
    same menu.
11. **Privacy.** Copy a password from a password manager: no card appears.
12. **Persistence.** Quit from the menu and start the app again: the same
    cards are there.
13. **Light and dark.** Switch the system appearance: the panel follows.

To look at what was stored (metadata only, not your content):

```bash
sqlite3 -header -column ~/Library/Application\ Support/ClipShelf/History.sqlite "SELECT id, kind, length(text) AS chars, sourceAppName, isRemote, hasRichText, byteSize FROM item ORDER BY lastUsedAt DESC LIMIT 20"
```

Settings are changed in [Preferences](#preferences). To return every setting
to its default, quit the app and run:

```bash
defaults delete com.clipshelf.app
```

## Renaming the app

The name lives in one place: `APP_NAME` in `Config/App.xcconfig`. It drives the
product name, the display name and the data folder. `APP_BUNDLE_ID` in the same
file is the bundle identifier.

## Where your data is

```
~/Library/Application Support/ClipShelf/
├── History.sqlite        the history database (plus -wal and -shm files)
├── Images/               one file per copied image
└── Thumbnails/           a small version of each image, for its card
```

The folder is readable by your user account only. Deleted items are
overwritten in the database file (`PRAGMA secure_delete`), and an image's file
and thumbnail are removed with its item.

With **Sync history between my Macs** turned on there is a second copy, in
iCloud Drive:

```
~/Library/Mobile Documents/com~apple~CloudDocs/ClipShelf Sync/
├── items/<hash>.payload      an item's content, every format that was copied
├── items/<hash>.meta.json    when it was last used and whether it is a favorite
├── deleted/<hash>.json       "this item was deleted", kept for 60 days
└── deleted/clear-<mac>.json  "history was cleared"
```

`<hash>` is the SHA-256 of the content, the same value the database uses to
recognise a repeated copy. A deleted item's two files are removed; what stays
for 60 days is the note with its hash, so that a Mac that was away learns of
the deletion.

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

- Anything marked `org.nspasteboard.ConcealedType` (password managers),
  `org.nspasteboard.TransientType` or `org.nspasteboard.AutoGeneratedType`.
- Copies made while an app on the ignore list is frontmost.
- A single item larger than 20 MB.
- Whatever was already on the clipboard when the app started.
- Universal Clipboard items, files, images or other data when the matching
  setting excludes them.
- Text that is only spaces and line breaks.

To check it by hand, with "Collect from clipboard" set to *All*:

1. **Picture.** Take a screenshot to the clipboard (⌃⇧⌘4) and open the panel:
   a card with the picture, the app and its size in pixels.
2. **Files.** Copy two files in Finder: one card with both names and
   "2 files".
3. **App data.** In Keynote (or any drawing app) select a shape with no text
   and copy it. If the app offers a picture of it, the card shows the picture;
   otherwise it says "Keynote data". Copy something else, then press Return
   on that card with a Keynote slide in front: the shape is pasted as a shape.
4. **PDF.** In Preview, open a PDF, choose Edit › Select All in the sidebar
   and copy a page: a picture or "PDF document" card. Paste it back into
   Preview's sidebar.
5. **Not kept.** Set "Collect from clipboard" to *Text and images* and repeat
   step 2: no new card.

Copying something that is already in history moves it to the top instead of
adding a duplicate. Items older than the retention setting (30 days by default)
are deleted at launch and then hourly; favorites never expire.

## Architecture

| Folder | Contents |
|---|---|
| `ClipShelf/App` | Entry point, app delegate, menu-bar item, menu, app identity |
| `ClipShelf/Pasteboard` | Polling monitor, reader (filters and classification), writer |
| `ClipShelf/Storage` | SQLite store, image files, retention sweeper |
| `ClipShelf/Sync` | The shared folder's file formats, the engine that reconciles a history with it, the controller that runs it |
| `ClipShelf/Models` | History rows, list summaries, captured clips, content hashing |
| `ClipShelf/Panel` | The floating panel window, its controller (keys, copy, paste, delete), the paste service |
| `ClipShelf/UI` | Card and header views, the recycling list, card actions and their menu, contrast styles, text drawing, layout measurements |
| `ClipShelf/Previews` | Card previews: plain and rich text, HTML conversion, thumbnails, app icons |
| `ClipShelf/Hotkeys` | Key combinations, the global shortcut and its registration, keyboard-layout lookups |
| `ClipShelf/Preferences` | Settings persisted in `UserDefaults`, shortcut rules, the login item, the preferences window and its model |
| `ClipShelf/Support` | Search text folding, text direction, logging |
| `ClipShelfTests` | Unit tests, and the opt-in on-screen tests |
| `Scripts` | The script that draws the app icon |

How a copy becomes a history item:

1. `PasteboardMonitor` polls `NSPasteboard.general.changeCount` every 0.3 s on
   the main run loop. This is one integer read.
2. On a change it notes the frontmost app, checks the ignore list, and hands
   off to a background queue.
3. `PasteboardReader` checks the privacy markers before reading any content,
   then classifies the copy as file, image, link, rich text or plain text and
   applies the collection setting and the size cap.
4. `HistoryStore` saves it in one transaction: a new row, or a move to the top
   if the content hash already exists.

### The panel

- **Window.** A borderless, non-activating `NSPanel` over an
  `NSVisualEffectView`. It takes keyboard focus without making ClipShelf the
  active app, so the app you were typing in stays frontmost and is still the
  paste target.
- **List.** An `NSTableView` that recycles a screenful of rows, each hosting
  one SwiftUI card. Opening the panel loads only light summaries (a few
  hundred bytes per item); 5,000 items cost a few megabytes and no more views
  than fit on screen.
- **Previews.** Nothing heavy happens while scrolling. A formatted item's
  preview is a short RTF excerpt made when it is copied; an image's thumbnail
  is a small file made when it is copied. Both are decoded on a background
  queue and cached; the card shows plain text or a placeholder until then.
- **Web content.** Formatting that exists only as HTML is converted once,
  after scripts, images, style sheets and every other reference to the network
  have been stripped from it. A preview never loads anything from the
  internet. The original HTML is kept untouched for pasting.
- **Text.** Cards draw text with TextKit and stop at the last line that fits,
  so nothing is cut through the middle and no "…" is added. Each paragraph
  gets its direction from its first strong character, and Persian or Arabic
  words inside monospaced text use a font that joins their letters.
- **Shortcut.** ⌥⌘V is registered with the system's hot-key API, which needs
  no permission and keeps the keystroke from reaching the frontmost app.
- **Keys.** One monitor sees every key press in the panel before any view
  does and decides: list navigation, a panel command, or text for the search
  field. That is what lets typing start a search from anywhere and lets ↑ and
  ↓ work while the insertion point is in the field. The header is plain AppKit
  for the same reason: focus is moved in and out of a real `NSTextField`.
- **Search and Favorites.** Both are one live database query. Changing the
  search text or the view restarts it; the first results of a search are
  fetched off the main thread, so typing stays smooth. Searching 5,000 items
  takes about 12 ms on the development machine.

### Accessibility

- **One element per card.** The card is drawn by SwiftUI, but to assistive
  apps it is the table cell that contains it (`CardCellView`): the cell
  supplies the description and the list of actions, and the SwiftUI content
  is hidden from them. `CardAction` is the single list of what can be done
  with an item; the context menu, the VoiceOver actions and the shortcuts
  are all built from it.
- **Selection.** The highlighted card is also the table's selected row. The
  row draws nothing, but that is how VoiceOver follows the arrow keys, and a
  row that VoiceOver selects becomes the highlighted card.
- **Announcements.** Changes that are visible but not focused are posted as
  VoiceOver announcements by the panel controller.
- **Display settings.** Increase contrast and Reduce motion are read from
  `NSWorkspace` and passed down as `DisplayOptions`; the panel observes the
  system's change notification. Passing them explicitly, rather than reading
  them from the environment in each view, is what lets the tests render both
  looks.

### App icon

`Scripts/make-app-icon.swift` draws the icon with vector shapes and writes all
ten sizes into the asset catalog. To change the icon, edit the drawing and run
it from the project folder:

```bash
swift Scripts/make-app-icon.swift
```

### Look of the panel

- **Measurements.** `PanelMetrics` holds every fixed size. Cards are centered
  in the panel; the search field and the gear line up with their edges.
- **Cards.** `CardView` draws a card: the preview, then a caption from
  `CardCaption` (app, age, and an image's size or a file count). A picture is
  darkened along its bottom edge so the caption and the star stay readable on
  any colors. Ages are recomputed every time the panel opens.
- **Gold.** `FavoriteTint` is the one definition of the favorite color, used
  by the cards' stars and by the header's star while Favorites is showing. It
  is darker on light surfaces, and darker still at increased contrast.
- **Header.** The search field sits in `SearchPill`, which is outlined in the
  accent color while the insertion point is in it. `HeaderButton` draws its
  own hover, pressed and keyboard-focus looks.

### Menu-bar icon

`MenuBarIcon` draws the menu-bar picture in code: the same clipboard as the
app icon, with the newest item shown as a solid card. It is a 20 × 20 point
template image, so the menu bar tints it for light, dark and highlighted
states, and every edge sits on a half point so it stays sharp on standard and
Retina displays. To change it, edit the shapes in
`ClipShelf/App/MenuBarIcon.swift`.

### Preferences and shortcuts

- **Settings.** `AppSettings` is the single source of truth, stored in
  `UserDefaults`. The monitor and the retention sweeper read it when they
  need it, so a change in the window applies to the next copy without a
  restart. A shorter retention period is swept at once.
- **Shortcuts.** A shortcut is a physical key plus modifiers, so it stays on
  the same key when the keyboard layout changes; the layout is only used to
  show its name. `HotKeyCenter` registers the global one with Carbon's
  `RegisterEventHotKey`, which needs no permission, and registers again
  whenever the setting changes. The Favorites shortcut is matched by the
  panel's own key handling.
- **Window.** A SwiftUI column in an `NSWindow` that takes its height from
  the content. The two pop-up menus are `NSPopUpButton`s, which fill the
  column's width, and the ignore list is a standard `List`, which brings
  keyboard selection and VoiceOver's table navigation with it.
- **Login item.** `SMAppService.mainApp`, behind a small protocol so the
  tests never register anything with the system.

### Dependency

[GRDB.swift](https://github.com/groue/GRDB.swift) 7.x, fetched by Swift Package
Manager. It provides schema migrations, a write-ahead-log connection pool so
the list can read while a copy is being saved, and change observation for the
panel. There are no other third-party dependencies.

### Search

Each item stores a folded copy of its text: lower-cased, diacritics and width
differences removed, Arabic and Persian letter variants unified (ي/ی, ك/ک),
zero-width joiners and harakat dropped, and Persian or Arabic digits mapped to
ASCII. A query is folded the same way and split into words; every word must
appear in the item's text or its source app's name.

### Source app

The pasteboard does not say which app wrote to it, so the source is the app
that is frontmost when the change is noticed. That is right for ordinary
copies. A background script that writes to the clipboard is attributed to
whatever app is in front, and the ignore list is applied on the same basis.

### Sync

Syncing is file exchange through a folder, and iCloud Drive is only the
transport: `SyncEngine` never talks to iCloud, and the tests run two
histories against one temporary folder.

- **Identity.** An item is its content hash, so the same text copied on two
  Macs is one item, with one pair of files named after the hash.
- **Two files per item.** The content (`.payload`, a binary property list)
  is written once; the small state file (`.meta.json`) is rewritten when the
  item is used or starred. Both carry a stamp that changes whenever the
  content is rewritten, and a reader uses them only when the stamps agree,
  because iCloud delivers the two files separately.
- **One pass.** `reconcile` passes on deletions made here, applies deletions
  made elsewhere, merges every item both sides have ("last used" is the later
  of the two, the star is the later decision), takes in items only the folder
  has, and writes items only this Mac has. A pass with nothing to do opens no
  files and writes none.
- **Deletions** are notes with a time. A note removes an item only where
  nothing was done with the item after that time, so copying something again
  after deleting it elsewhere keeps it.
- **Conflicts.** If two Macs rewrite a state file at the same moment iCloud
  keeps both ("… 2.json"); the engine merges them by the same rules and
  removes the extra copy.
- **Not downloaded yet.** A file iCloud lists but has not delivered is asked
  for, counted as waiting, and read on a later pass.

`SyncController` runs a pass two seconds after any change to the local
history and every thirty seconds, on a background queue, and only while the
setting is on.

## Pasteboard privacy

macOS 15.4 introduced a per-app control over reading the clipboard without a
paste gesture. On macOS 27.0.1 a fresh build reports "always allow" and
records copies without any prompt. If a future system asks, choose to always
allow ClipShelf; if access is denied, nothing can be recorded. The app logs
the current state at launch.

## Code signing

The project signs ad hoc ("Sign to Run Locally"), so it builds without an Apple
developer account. One consequence: macOS ties the Accessibility permission
(needed to paste into other apps) to the code signature, and an ad hoc
signature changes with every build. After a rebuild the old entry in *System
Settings › Privacy & Security › Accessibility* no longer matches: remove it
with the − button and approve the new build. To keep the permission across
rebuilds, select your team under *Signing & Capabilities* for the ClipShelf
target.

The same holds for the permission to use iCloud Drive that
[sync](#sync-between-your-macs) needs.

## Logs

```bash
/usr/bin/log stream --predicate 'subsystem == "com.clipshelf.app"' --level debug
```

Logs contain kinds, sizes and skip reasons. Clipboard contents are never
logged.
