# Verification

Version 1.1.4, 1 January 2027. The Chrome test and the speed test used version 1.0.0.

- **Passed**: all listed steps ran.
- **Partly**: the listed evidence passed. "Open" names the rest.
- **Open**: nobody tested it yet.

## Systems

| System | What ran there |
| --- | --- |
| Apple M5, 24 GB, macOS 26.5.1, Swift 6.3.3, Chrome 159. Built-in 1512 x 982 pt and external 1920 x 1080 display | Everything below, except the Xcode project |
| GitHub Mac, macOS 15.8.3, Xcode 16.4, Swift 6.1.2 | All automated tests, the Xcode project, the UI tests |
| GitHub Mac, macOS 26.7.3, Xcode 26.6, Swift 6.3.3 | The same |

Not tested: macOS 14, Intel.

## Results

| ID | Area | Status | Evidence | Open |
| --- | --- | --- | --- | --- |
| P01 | Panel over fullscreen Chrome | Partly | 40 automatic cycles, see below. By hand: shortcut and typing | A recording |
| P02 | Displays and shortcut conflicts | Partly | A shortcut that macOS uses is refused and the old one stays. Placement after a resolution change | Stage Manager, sleep, unplugging a display, 20 cycles without Obsidian |
| U01 | First use | Passed | Keyboard test: folder, note, type, save, switch, reopen. UI test: new note with real key presses. By hand: folder picker | |
| U02 | Actions and shortcuts | Passed | Filter, disabled rows, single execution, nested layers, input-method composition, undo. UI tests: typing without a click, Escape closes Actions first | |
| U03 | Layout and accessibility | Partly | Six sizes and themes, 24 pt text, long paths, every sheet at 340 x 280, a name for every control | VoiceOver, Increase Contrast |
| F01 | Indexing | Passed | 10,000 notes without read permission: Margin indexes names only. Order, hidden files, links, outside changes | |
| F02 | File format | Passed | Same bytes for BOM, CRLF, LF, missing last newline, YAML, Turkish, emoji. Permissions, dates and extended attributes stay | |
| F03 | Changes from other apps | Partly | A separate process writes in place and by replacement, against saved and unsaved notes | Obsidian itself |
| F04 | Competing writes | Passed | A second writer and a failure at each of 7 save stages. 20 simultaneous creations with one winner | |
| F05 | Volumes and errors | Partly | Real disk images: full, disconnected, ExFAT, HFS+. Read-only file, swapped link, rename, deletion | Stale bookmark |
| F06 | Recovery | Passed | `kill -9` at each of 7 save stages, limits, cleanup, refused quit | |
| N03 | Code blocks | Passed | Typed key by key: one background from fence to fence with empty lines, fences inside lists, opening and closing around existing text, redraw at three window widths | |
| N02 | List levels | Passed | Real Tab and Shift-Tab key presses: cursor, several lines, undo, tasks, numbers, code blocks, tabs and spaces from the vault settings. Wrapped lines start under the text of the item at two widths and two text sizes | |
| N01 | Bullets and images | Partly | Bullets change only the display. Paste of PNG, TIFF and files; Obsidian's folder and link settings; a folder chosen in Settings; name conflicts; linked folders. A sandboxed test app can read a file copied to the clipboard. 40 photos of 12 megapixels: 30 MB more memory, 10 MB after the pictures are freed | Paste by hand from a screenshot, a browser and Finder |
| R03 | Signature and notarization | Passed | Apple accepted the app and the DMG. Gatekeeper accepts both with the mark of a downloaded file, and the ticket is attached to both | |
| M01 | Markdown | Partly | Bold, italic, tasks, links, templates, midnight, encoded Obsidian links | Opening a link in Obsidian |
| C01 | Chrome capture | Partly | 12 shared fixtures in Swift and JavaScript. Real Chrome: page, selection, form field, restricted page, 70,000 characters | The full path by hand |
| R01 | Speed and memory | Partly | See below | Instruments traces |
| R02 | Privacy | Partly | Entitlements, libraries, imported symbols, open sockets, log statements | Instruments network trace |

## Panel over fullscreen Chrome

A separate Chrome showed a page in native fullscreen on the external display. Margin showed and hid its panel 20 times. Chrome left and reentered fullscreen, and the 20 cycles ran again. A second program read the list of visible windows about 30 times per second.

| Expected | Observed |
| --- | --- |
| The panel opens in Chrome's Space with the cursor in the note | 40 of 40 cycles |
| Chrome stays in front, no change of Space | 910 of 910 samples |
| The panel is above Chrome | 292 of 292 samples with the panel |
| Chrome gets the keyboard back at the same scroll position | Both rounds |

To repeat it, run `./scripts/profile.sh --focus` and go to a fullscreen app within 5 seconds.

## Speed and memory

`./scripts/profile.sh`: release build, sandboxed, 10,000 notes, one open 10 KB note, screen unlocked.

| Measure | Target | Result |
| --- | --- | --- |
| Shortcut to first frame, 100 times | p95 < 50 ms | median 9.6 ms, p95 13.9 ms |
| Shortcut to keyboard focus, 100 times | recorded | median 9.6 ms, p95 13.9 ms |
| Shortcut to first frame, five tabs, 200 times | p95 < 50 ms | p95 13.6 to 14.5 ms |
| Search, 100 times | p95 < 50 ms | median 0.8 ms, p95 3.2 ms |
| Memory while editing | < 60 MiB | 41.0 MiB |
| Memory hidden, after 60 s | < 30 MiB | **35.3 MiB, over the target** |
| Memory with five tabs, after 50 and 200 cycles | no growth | 38.2 and 38.5 MiB |
| Idle CPU, hidden, 60 s | < 0.5 % | 0.005 % |
| App size | < 10 MiB | 1.5 MB |

Memory is the physical footprint. "First frame" is the first display refresh after drawing, without the delay of the display.

Margin's own data takes about 3 MiB of the hidden memory. Most of the rest belongs to macOS frameworks: color conversion tables, icons, fonts and the menu bar item.
