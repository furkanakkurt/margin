# Margin

Margin is a floating Markdown editor for macOS. Press a shortcut in any app, also over a fullscreen browser, and type into a note. The app below keeps its place on the screen.

Notes are plain `.md` files in a folder you choose. An Obsidian vault works without changes.

![Margin with the explorer open, light theme](docs/explorer-light.png)

| Editor | Actions |
| --- | --- |
| ![Editor, dark theme](docs/editor-dark.png) | ![Actions list, dark theme](docs/actions-dark.png) |

- Native AppKit, 1.5 MB, no third-party code.
- No network access, no account, no analytics.
- Safe saves: Margin detects changes from other apps and keeps both versions.

## Install

Margin needs macOS 14 or newer and Apple silicon.

### Homebrew

```sh
brew install --cask furkanakkurt/tap/margin
```

### DMG

1. Download `Margin-<version>.dmg` from [Releases](https://github.com/furkanakkurt/margin/releases/latest).
2. Open it and drag Margin to Applications.

Margin is signed with an Apple Developer ID and notarized: Apple scanned it for malware. On the first start, macOS asks once whether you want to open an app from the internet. Click **Open**.

### Build from source

You need Xcode 16.4 or newer, or the Command Line Tools with Swift 6.1 or newer.

```sh
git clone https://github.com/furkanakkurt/margin.git
cd margin
./scripts/release.sh
cp -R build/Release/Margin.app /Applications/
open /Applications/Margin.app
```

## Use

1. Click the note symbol in the menu bar. Margin has no Dock icon.
2. Click **Choose Vault** and select your notes folder.
3. Press ⌃⌥Space to show or hide the panel.

macOS also uses ⌃⌥Space if you have two or more keyboard layouts. In that case, click **Choose a Shortcut** in Margin and record a different one.

| Keys | Action |
| --- | --- |
| ⌃⌥Space | Show or hide Margin from any app |
| ⌘K or ⌘P | Search all actions |
| ⌘O | Open or create a note |
| ⌘N / ⇧⌘N | New note / new folder |
| ⌘B / ⌘I | Bold / italic |
| ⌥⌘S | Show or hide the explorer |
| ⌘S / ⌘W | Save / close the tab |
| ⌘T / ⇧⌘[ / ⇧⌘] | New / previous / next tab |
| ⌘F / ⌘G | Find / next match |
| Tab / ⇧Tab | Move a list item one level deeper / back |
| ⌘L | Toggle the task on the current line |
| ⇧⌘D | Open the daily note |
| ⇧⌘O | Open the note in Obsidian |
| ⇧⌘V | Import a Chrome capture |
| ⌘V | Paste text or an image |
| ⌘-click | Follow a `[[wikilink]]` or open an image |
| ⌘, / ⌘Q | Settings / quit |
| Esc | Close the top layer, then hide the panel |

### Images

Paste a screenshot, an image from a browser, or an image file from Finder. Margin saves it in the vault and adds a link such as `![[Pasted image 20260105093000.png]]`. The image appears above its link.

Margin follows the vault's Obsidian settings for the attachment folder and the link format. Without settings, images go to the vault root. To use another folder, open Settings and change "Pasted images". `![[image.png|300]]` sets the width. Margin doesn't load images from the internet, and it doesn't show SVG files.

Obsidian shows every image in its file explorer. To hide them, keep them in one folder, for example `Images`, and add a CSS snippet in Obsidian under Settings > Appearance. Notes still show the images. Don't use a folder that starts with a dot: Obsidian can't find images in it.

```css
.nav-folder:has(> .nav-folder-title[data-path="Images"]) { display: none; }
```

## Chrome capture (optional)

The extension copies the title, link and selected text of a page to the clipboard. Margin works without it.

1. Open `chrome://extensions` and turn on **Developer mode**.
2. Click **Load unpacked** and select the `ChromeCapture` folder of this repository.
3. Turn on **Import captures from the clipboard** in Margin's Settings.

To capture, select text in Chrome, click the extension, and click **Copy Capture**. Then press ⇧⌘V in Margin.

The extension runs only when you click it. It can't read PDFs, embedded frames or form fields, and it is off in Incognito. The clipboard can sync to your other devices.

## Saving and recovery

Margin saves 500 ms after you stop typing, and when you switch tabs, hide or quit. Before each save it compares the file on disk. If another app changed the file, Margin shows **Conflict** and you select which version to keep.

**Recover Drafts** in Actions lists earlier versions and text that Margin couldn't save. Margin keeps 10 versions per note for 7 days, up to 100 MB in total. This isn't a backup. The copies are plain text here:

```
~/Library/Containers/local.margin.editor/Data/Library/Application Support/Margin/Recovery
```

## Permissions

Margin runs in the App Sandbox and can use only the folder you choose. It doesn't ask for Accessibility, Input Monitoring, Screen Recording or Full Disk Access. Logs contain event names and error codes, never text or paths.

Version 1.0.0 had a different signature. After the update from 1.0.0, macOS can ask you once to choose the vault again. The same can happen after each new build from source.

## Limitations

- macOS has no file lock that all apps obey. Margin keeps both versions after a conflict, but it can't protect text that another app hasn't saved.
- The vault must be on an APFS volume. Other volumes open read-only.
- These files open read-only: mixed line endings, invalid UTF-8, binary data, over 5 MB, hard links, symbolic links, and cloud files that aren't downloaded.
- Margin can't rename, move or delete notes. Use Finder or Obsidian.
- Margin colors Markdown source. It doesn't hide the Markdown characters or show a preview of the page.
- macOS adds the `com.apple.quarantine` flag to the files that Margin saves. The flag has no effect on text files.

[VERIFICATION.md](VERIFICATION.md) lists what is tested, on which systems, and what isn't.

## Uninstall

1. Quit Margin.
2. Run `brew uninstall --cask margin`, or delete `Margin.app`.
3. In Finder, delete `~/Library/Containers/local.margin.editor`. This also deletes the recovery copies.

Your notes stay as they are.

## Development

```sh
./scripts/verify.sh                    # all checks
./scripts/verify.sh --without-xcode    # without the Xcode project and UI tests
```

[AGENTS.md](AGENTS.md) describes the structure, the rules for changes and the release steps.

## License

[MIT](LICENSE)
