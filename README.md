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

### First start

This applies to Homebrew and the DMG. Margin has no Apple Developer ID signature, so macOS blocks the first start.

1. Open Margin and close the warning.
2. Go to **System Settings > Privacy & Security**.
3. Click **Open Anyway** next to the message about Margin.

If you don't want to do this, build Margin from source. macOS doesn't block an app that you build on your own Mac.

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

Margin follows the vault's Obsidian settings for the attachment folder and the link format. Without settings, images go to the vault root. `![[image.png|300]]` sets the width. Margin doesn't load images from the internet, and it doesn't show SVG files.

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

Each version has a different ad hoc signature. After an update, macOS can ask you to choose the vault again.

## Limitations

- macOS has no file lock that all apps obey. Margin keeps both versions after a conflict, but it can't protect text that another app hasn't saved.
- The vault must be on an APFS volume. Other volumes open read-only.
- These files open read-only: mixed line endings, invalid UTF-8, binary data, over 5 MB, hard links, symbolic links, and cloud files that aren't downloaded.
- Margin can't rename, move or delete notes. Use Finder or Obsidian.
- Margin colors Markdown source. It doesn't show previews or images.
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
