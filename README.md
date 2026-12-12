# Notepads for Mac

A minimal, tabbed plain-text editor for macOS, modeled on Notepads for Windows.

## Install

1. Unzip this folder anywhere (e.g. your Downloads folder).
2. If you've never installed Apple's developer tools, open **Terminal** and run
   `xcode-select --install`, then click **Install** (one-time, ~10 minutes).
3. In Terminal, type `bash ` (with a space), drag **build.sh** into the window, and press Return.

The app is built, copied to **/Applications**, and opened. To update after a code change, run build.sh again.

Requires macOS 13 (Ventura) or later.

## How tabs are kept

- **Quitting or closing the window never asks to save.** Every tab, including unsaved text and
  untitled tabs, comes back exactly as it was next time you open the app.
- **Closing a tab on purpose** (⌘W, its ✕, or right-click → Close Tab) removes it for good.
  If it has unsaved changes you'll be asked Save / Don't Save / Cancel first.
- A dot on a tab means unsaved changes. Tabs for files on disk reload the latest version from
  disk when you reopen the app, unless you had unsaved edits.
- Session data lives in `~/Library/Application Support/NotepadsMac/session.json`
  (saved within half a second of every change).

## Shortcuts

| Action | Keys |
|---|---|
| New tab | ⌘T (or double-click empty tab bar) |
| Open | ⌘O (or drop files on the editor / Dock icon) |
| Save / Save As | ⌘S / ⇧⌘S |
| Close tab | ⌘W |
| Next / previous tab | ⌃Tab / ⌃⇧Tab, or ⇧⌘] / ⇧⌘[ |
| Jump to tab 1–8 / last tab | ⌘1–⌘8 / ⌘9 |
| Find / Replace | ⌘F / ⌥⌘F |
| Bold / Italic / Underline | ⌘B / ⌘I / ⌘U |
| Text color | ⇧⌘C |
| Fonts panel | ⌥⌘T |
| Bigger / smaller / default size | ⌘= / ⌘- / ⌘0 |
| Make rich text / plain text | ⇧⌘T |

## Automatic bullets

- Type `--` (two hyphens) and then a space at the start of a line to turn it into a bullet (•). A single `-` stays a normal dash.
- Press Return on a bullet line to start the next bullet.
- Press Return on an empty bullet (Return twice) to end the list.
- Press Delete right after a bullet to remove just the bullet. ⌘Z undoes a conversion.
- Turn it off or on with **Format → Automatic Bullets**. Bullets are ordinary characters, so they work in .txt files.

## Automatic math

Type a calculation and then `=`, and the answer is filled in for you:

| You type | You get |
|---|---|
| `5 + 10 =` | `5 + 10 = 15` |
| `$10 x 5 =` | `$10 x 5 = $50` |
| `$4.99 x 3 =` | `$4.99 x 3 = $14.97` |
| `2.5 x 4 - 1 =` | `2.5 x 4 - 1 = 9` |
| `1/2 + 1/4 =` | `1/2 + 1/4 = 3/4` |
| `1 1/2 x 3 =` | `1 1/2 x 3 = 4 1/2` |
| `1 / 8 =` | `1 / 8 = 0.125` |

- Works with `+`, `-`, `x` (or `*`) and `/`, using normal order of operations (x and / first).
- `1/2` with no spaces is a **fraction**; `1 / 2` with spaces is **division**. `1 1/2` is a mixed number.
- If any number has a `$`, the answer is shown as money (rounded to the cent).
- Nothing happens until you type `=`, and only when there's at least one operator.
- ⌘Z right after removes just the answer. Turn it off or on with **Format → Automatic Math**.

## Plain text and rich text

Every tab starts as **plain text** and saves as **.txt**.

- Using a formatting feature (Bold, Italic, Underline, Text Color, Alignment, or a font change in
  the Fonts panel) quietly turns that tab into **rich text**, marked with a small "A" icon on the tab.
- When you save, the app checks whether any formatting is actually in the text. If there is, it
  saves as **.rtf**; if not (for example you bolded something and then un-bolded it), it saves as **.txt**.
- If a tab opened from a .txt file gains formatting, Save asks whether to save a .rtf copy or
  save as plain text and drop the formatting. .rtf files you open stay .rtf.
- **Format → Make Plain Text** (⇧⌘T) strips formatting from a tab (it asks first).

In a **plain** tab, the Fonts panel, Bigger/Smaller and **Format → Default Font** change how all plain
tabs look (no formatting is added). In a **rich** tab, the Fonts panel and Bigger/Smaller change the
selected text. Your default font is remembered between launches.

Drag tabs to reorder them. Right-click a tab for Close Other Tabs, Reveal in Finder and Copy Path.

## Code layout

- `Sources/Notepads/TabStore.swift`: tabs, open/save, session save and restore
- `Sources/Notepads/Editor.swift`: the text editor (one per tab, so each keeps its own undo history)
- `Sources/Notepads/TabBar.swift`: the tab bar UI
- `Sources/Notepads/AppDelegate.swift`: window, menus and shortcuts
