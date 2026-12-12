# Notepads for Mac

A minimal, tabbed text editor for macOS, modeled on Notepads for Windows. Plain text by default,
rich text when you need it, and your tabs are always there when you come back.

## Download

**[Download the latest version](https://github.com/casefreshllc/notepads-mac/releases/latest/download/Notepads.zip)**
(or see all versions on the [Releases page](https://github.com/casefreshllc/notepads-mac/releases)).

1. Open the downloaded **Notepads.zip** to unzip it.
2. Drag **Notepads.app** into your **Applications** folder.
3. Open it. The first time, macOS will say it can't verify the developer, because the app isn't
   signed with a paid Apple Developer ID. To allow it:
   - **macOS 15 (Sequoia) and later:** click **Done**, then open **System Settings → Privacy & Security**,
     scroll down and click **Open Anyway** next to Notepads.
   - **macOS 13–14:** right-click (or Control-click) Notepads.app, choose **Open**, then click **Open** again.

You only need to do this once. Works on Apple silicon and Intel Macs running macOS 13 (Ventura) or later.

To update, download the latest version again and replace the old app. Your tabs and settings are kept.

## How tabs are kept

- **Quitting or closing the window never asks to save.** Any tab with unsaved changes (an edited
  file you didn't save, or an untitled tab with text in it) comes back exactly as it was next time
  you open the app.
- **Everything else starts fresh.** If you saved your work before quitting, the app opens to a
  blank page next time instead of reopening your files.
- **Closing a tab on purpose** (⌘W, its ✕, or right-click → Close Tab) removes it for good.
  If it has unsaved changes you'll be asked Save / Don't Save / Cancel first.
- A dot on a tab means unsaved changes. If a file changed on disk while its unsaved tab was waiting,
  your unsaved version is kept.
- Unsaved work is stored in `~/Library/Application Support/NotepadsMac/session.json`
  (updated within half a second of every change, so even a crash loses almost nothing).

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

## Building from source (optional)

You don't need this to use the app. Every change pushed to `main` is built automatically by
GitHub Actions and published on the [Releases page](https://github.com/casefreshllc/notepads-mac/releases).

To build it yourself instead, run `bash build.sh` on a Mac with Apple's Command Line Tools installed
(`xcode-select --install`). It builds the app and installs it into /Applications.

## Code layout

- `Sources/Notepads/TabStore.swift`: tabs, open/save, session save and restore
- `Sources/Notepads/Editor.swift`: the text editor (one per tab, so each keeps its own undo history)
- `Sources/Notepads/TabBar.swift`: the tab bar UI
- `Sources/Notepads/AppDelegate.swift`: window, menus and shortcuts
