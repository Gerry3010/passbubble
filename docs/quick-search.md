# Quick search on the Linux desktop

A small search window, like Quick Access in 1Password: type a few words, then
copy the user name, password or 2FA code of an entry, or open it in the vault.

## Opening it

- Tray menu: **Quick search…**
- From anywhere: `passbubble-app --quick-search` (or the bundle's `passbubble`
  binary with that flag). Wayland does not let an app grab a global shortcut,
  so bind the command to one in GNOME: Settings → Keyboard → View and Customize
  Shortcuts → Custom Shortcuts. Ctrl+Shift+Space matches 1Password.

Release builds run as a single instance. A second launch with the flag hands
the request to the running app (the GApplication action `quick-search`) and
exits; without a running app it starts one that opens straight into the quick
search. Debug builds are not unique, so there the flag only works at start.

## Using it

- Each word of the search has to occur somewhere in the entry, in any order;
  `#tag` tokens filter as in the vault list. Favourites come first.
- Every result has two buttons. **Copy** opens a menu with only what the entry
  has: user name (`username`, else `account`, else `email`), password and the
  current 2FA code. **Open in vault** shows the entry in the full window.
- Keyboard: ↑/↓ pick a result, Enter opens its copy menu (Enter again copies
  the first item), Shift+Enter opens the entry, Esc closes.
- With the vault locked, the small window first shows the unlock screen and
  then the search.

After a copy, Esc, or a click elsewhere the window gets out of the way so the
app you came from has the focus again: it hides if it was hidden before, and
is minimised if it was open. In both cases it gets its size and page back.
The copied value stays on the clipboard; Passbubble does not clear it.

## How it works

There is one Flutter window, so the quick search borrows it.
`QuickSearchController` (`lib/features/quick_search/`) remembers the current
page, routes to `/quick` and asks the runner (`linux/runner/my_application.cc`,
channel `net.geraldhofbauer.passbubble/window`) to shrink the window:

| Method | Direction | Arguments | Returns |
|---|---|---|---|
| `showCompact` | Dart → runner | activation token or null | whether the window was visible before |
| `leaveCompact` | Dart → runner | `show`, `hide` or `minimize` | nothing |
| `quickSearch` | runner → Dart | none | nothing; a second launch asked for it |
| `compactClosed` | runner → Dart | none | nothing; the close button ended it, the runner already restored and hid the window |

The window is 560×460 while compact. The runner keeps the full size (and
whether it was maximised) and gives it back in `leaveCompact`. The search
index records per entry which of the three values exist, so the menu opens
without decrypting; the value itself is decrypted only when copied.

Focus loss is read from the app lifecycle: once the compact window had the
focus, `inactive` or `hidden` ends the quick search.
