# Margin

Floating Markdown editor for macOS: Swift 6, AppKit, macOS 14 or newer, arm64, no dependencies. [README.md](README.md) describes the behavior.

## Structure

- `MarginCore/`: files, saving, recovery, search, Markdown. Imports no AppKit.
- `Margin/`: the app. `App` holds startup, panel, shortcut and commands. `Workspace` connects open notes to the interface. `Editor`, `Interface` and `Sheets` hold views.
- `MarginTests/`: app tests on a temporary vault. `MarginUITests/`: UI tests, Xcode only.
- `ChromeCapture/`: the browser extension, plain JavaScript without a build step.

`Package.swift` and `Margin.xcodeproj` build the same folders and find new files automatically. Change build settings in both.

## Commands

| Command | Use |
| --- | --- |
| `./scripts/verify.sh --without-xcode` | Run before each commit. Passes only when every line says `passed` |
| `./scripts/verify.sh` | The same plus the Xcode project and UI tests. The UI tests take over the keyboard |
| `./scripts/swift-test.sh . --filter <name>` | One app test. Use `MarginCore` in place of `.` for core tests |
| `MARGIN_SNAPSHOTS=<folder> ./scripts/swift-test.sh .` | Write an image of each screen, to inspect interface changes |
| `./scripts/profile.sh` | Speed and memory on 10,000 notes. Shows the panel for 90 seconds |
| `./scripts/profile.sh --focus` | Focus test over the app in front. Stops if someone uses the Mac |

Use `swift-test.sh`, not `swift test`: the Command Line Tools keep the test framework outside the default search path.

## Rules

**Focus**
- The panel takes the keyboard while the app below stays in front. Keep it a nonactivating `NSPanel`, and never call `NSApp.activate`.
- After a change to `NotePanel`, `PanelController` or `HotKey`, run `profile.sh --focus` over fullscreen Chrome.

**Saving**
- All writes to notes go through `NoteReplacement`. It swaps files with `renameatx_np(RENAME_SWAP)`, then compares the file it replaced.
- When bytes on disk are unexpected, keep both versions and show a conflict.
- `ReplacementTests` stops the save at each stage. Add a case when you add a stage.
- New images go through `VaultRoot.addImage`. It never replaces a file and follows `.obsidian/app.json`.
- Files open through a vault descriptor and `VaultPath`, so a path can't leave the vault.

**Privacy**
- Entitlements stay at three: sandbox, user-selected files, app-scoped bookmarks. `release.sh` fails on any other.
- Logs contain event names and error codes. Keep note text, paths, links and clipboard data out of them.
- Tests and screenshots use generated notes, never a real vault.

**Interface**
- Add each command to `CommandRegistry`. The menus, Actions and shortcuts read from it.
- Colors come from `Palette`. Each control needs an accessibility name; a test checks this.
- `DemoRun` and `ProfileRun` compile only with `DEBUG` or `MARGIN_PROFILE`.
- The editor shows bullets and images only in the displayed paragraph. A bullet replaces one character with one character, so positions match the note.
- `ImageStore` keeps about 20 MB of pictures and frees them when the panel hides.

**Text**
- Short, direct sentences in the style of ASD-STE100. Use `-` for a dash. Comments give the reason, not the action.

## Limits

p95 below 50 ms from shortcut to first frame and for search. Memory below 60 MiB while editing and below 30 MiB hidden. App below 10 MiB. Current values are in [VERIFICATION.md](VERIFICATION.md). Hidden memory is over its limit.

## Release

1. Set `CFBundleShortVersionString` and increase `CFBundleVersion` in `Margin/Resources/Info.plist`.
2. Run `./scripts/verify.sh --without-xcode`.
3. Commit, tag `v<version>`, and push both. Wait until CI passes.
4. Run `./scripts/release.sh --notarize` last, because `verify.sh` replaces the DMG with an ad hoc signed one. It signs with the Developer ID in the keychain and needs a login saved with `xcrun notarytool store-credentials margin`. Keep the certificate and the login out of the repository and CI.
5. Run `gh release create v<version> build/Margin-<version>.dmg --generate-notes`.
6. In `furkanakkurt/homebrew-tap`, set `version` and `sha256` in `Casks/margin.rb`. Get the hash from `shasum -a 256` on the published file.
