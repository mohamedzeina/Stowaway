# Stowaway: notes for Claude Code

Stowaway is a macOS app that shows what runs in the background on a Mac (the items behind System Settings → General → Login Items & Extensions), explains who each one belongs to, and removes the unwanted ones safely. See `IDEA.md` for the research behind it and `BACKLOG.md` for the plan. **`BACKLOG.md` is the source of truth for what's done and what's next.** It's a sibling project of Steadio (`../Steadio`), and follows the same layout and release process.

## Where we left off (end of 2026-12-09)

- **Done:** M0 foundation (SW-01 to SW-05: package, tests, CI, app bundle, macOS 14 minimum). M1 (done): SW-10 parses `sfltool dumpbtm`, SW-11 reads the launchd folders, SW-12 merges them into `Inventory` (grouped `BackgroundItem`s), SW-13 puts the Mac behind the `System` protocol (`FakeSystem` in the tests). SW-17 decided: the password only on request. SW-14 `stowaway list [--all] [--json]` matches System Settings (checked against Mohamed's screenshots). SW-15: current user plus system-wide items, each with a scope (user, all users, system). SW-16: a failed or cancelled dump falls back to the launchd folders. **M1 is done.** SW-34's icon was replaced by SW-38's (a porthole onto a list). SW-40 decided: removal of system-wide items uses an admin password prompt.
- **Done in M2:** SW-20, owners named as Finder does and guessed for items no record owns (`AppCatalog`). SW-22, orphans (`findingOrphans`): on this Mac only Steam's login item. SW-21, signers (`Signature`, `readingSignatures`). SW-23, `BackgroundItem.summary` in plain words. SW-24, `RunState` from `launchctl print` (no password). SW-25, `KnownItems.json`, a sourced list of common items. **M2 is done.**
- **Done in M3:** SW-30 to SW-35 and SW-37, SW-38: the window as System Settings-style cards, the detail pane, search and filters, Show in Finder and Copy, the first-run sheet, and the porthole icon. **Still open:** SW-36 (VoiceOver labels, an Item menu with keys) waits for a VoiceOver pass by Mohamed.
- **Done in M4:** SW-41 switches items off and on with launchctl. SW-42, SW-43 and SW-47 remove and restore items: user agents go to `~/Library/Application Support/Stowaway/Removed`, system-wide ones to the root-owned `/Library/Application Support/Stowaway/Removed`, behind one admin prompt. SW-44 adds guard rails. SW-45 handles items inside apps: switching only, with a note naming the app. SW-48 is the activity log (`Activity.json`). Mohamed checked all of these by hand.
  - **Window:** the toolbar has Filter, a Removed button with a count and a popover (shown only when something was removed), and History (shown once anything was changed). Both lists put the app first ("Usage · Helper Updater"). Edit → Undo Remove (⌘Z) undoes the last removal.
  - **Fix on 2026-12-09:** an item switched off and then removed now comes back switched off, instead of failing with launchd's "Input/output error".
- **Next (2026-12-10):** SW-46, the stale records spike. Find out, read-only, whether a single orphaned BTM record can be cleared without `sfltool resetbtm`. If not, explain the reset and let the user choose it. Never run `resetbtm` without Mohamed's say-so. After that comes M5, then M6 (see `BACKLOG.md`).
- **State of this Mac:** Usage's Helper Updater (`pro.usage.mac.Helper.Updater`) is back in `~/Library/LaunchAgents` and still **switched off** from testing. Mohamed can switch it on from the window. Both Removed folders are empty. The test runs left Spotify's Startup Helper and XQuartz's Privileged Startx as they were. 263 tests pass.
- **Checking the app by hand:** `scripts/bundle-app.sh debug && open build/Stowaway.app`; tell Mohamed first, since a window opens. Check `pgrep -fl Stowaway.app/Contents/MacOS` first: if Mohamed has it open, `open` just raises his (old) copy and `pkill` would close it. A screenshot of only its window: find the window number with `CGWindowListCopyWindowInfo` (owner "Stowaway", layer 0), then `screencapture -x -o -l <number> <file>`. Close it with `pkill -f build/Stowaway.app/Contents/MacOS/Stowaway` (it ignores AppleScript's quit).
- **Earlier:** M2 is done; SW-25's list was reviewed with Mohamed: removal notes state facts ("a leftover with nothing to update"), never "safe to remove".
- **CI:** GitHub's macOS runners queued for a long time on 2026-12-08 and 2026-12-09; each push cancelled the waiting run. The last run that actually ran (`26af10d`) passed. Check the latest one at https://github.com/mohamedzeina/Stowaway/actions; everything passes locally.
- **Found on this Mac, not committed:** 80 BTM records; 19 launchd jobs; two empty `<dict/>` plists from Google's old updater in `~/Library/LaunchAgents` (a real-world example for SW-22).

## Working agreements

- **Commits:** small and meaningful, one logical step each, conventional style (`feat(core): …`, `fix: …`, `docs: …`, `build: …`), referencing the backlog item (`(SW-12)`). **No `Co-Authored-By` lines.** Tick the item in `BACKLOG.md` in the same commit. Push when a feature or milestone is done.
- **Every feature comes with tests, in the same commit.** New logic in `StowawayCore` gets Swift Testing tests that cover the normal case and the awkward ones (missing fields, unknown values, empty input). Code that has to touch the real system (running `sfltool`, reading `/Library`, removing files) sits behind the `System` protocol so the logic can be tested with the fake and fixtures. Code that can't be unit-tested (SwiftUI views, the live system calls themselves) is checked by hand, and the backlog item says how it was checked. A backlog item isn't ticked until its tests pass.
- **Every commit builds and passes its tests** (`swift build`, `swift test`).
- **Don't run `sfltool dumpbtm` without telling the user first:** it pops up a password dialog on their screen and blocks until it's answered. Use the fixture, or a dump the user made, for development. To check the parser on a real dump: `STOWAWAY_REAL_DUMP=<file> swift test --filter readsARealDump`.
- **Never change the user's background items while developing.** Reading (`sfltool dumpbtm`, the launchd folders) is fine. Switching off, moving or removing a real item, and `sfltool resetbtm` above all, only happens with the user's say-so, on an item they name. Test removal against fixtures and temporary folders.

- **SwiftUI work follows Apple's Xcode 27 skills** (`swiftui-specialist`, `swiftui-whats-new-27`, installed in `~/.claude/skills` from `xcrun agent skills export <full path>`; the export needs Xcode's external agent access switched on). The app supports macOS 14, so SDK 27-only APIs need `if #available`.

## Architecture

- `Sources/StowawayCore`: all logic, no UI. `Stowaway.swift` holds the version.
- `Sources/stowaway`: the command-line tool (`main.swift`).
- `Sources/StowawayApp`: the SwiftUI window app. `scripts/bundle-app.sh` builds `build/Stowaway.app` (Info.plist in `scripts/`; `UNIVERSAL=1` for both architectures) and `scripts/check-app.sh` checks the result.
- `Design/`: the icon. Edit `make-icon.py` (geometry and colours at the top), then run `render-icons.sh`; `preview.png` shows all six appearances.
- `Tests/StowawayCoreTests`: Swift Testing tests, run with `swift test`. Test data in `Fixtures/` (see its README); load it with `Fixtures.text("name")`. Fixture contents are always made up: never commit a real `sfltool dumpbtm` dump, it lists the user's installed software.

## Facts learned

- `sfltool dumpbtm` **needs an admin password** on macOS 27.2: it opens the system authorization dialog and waits, unless a password was typed in the last few minutes (which once made it look like it needed none). It prints records grouped by user ID (`-2`, `0` and the user's own); the format is in `BACKLOG.md` under "What the data looks like". `BTMDump.parse` reads it (SW-10). It writes the home folder as `/Users/<user ID>` (`/Users/501/…`); `Inventory.merge(homes:)` puts the real one back. An enabled `app` record with nothing under it is an app that opens at login (SW-12, confirmed). A developer record with no developer name is unsigned software; System Settings lists its items as rows of their own (SW-14).
- The launchd folders need no password to read. `LaunchdScan.scan` reads them (SW-11). Real Macs have empty `<dict/>` plists (Google's old updater leaves them), which launchd ignores.
- The minimum is macOS 14 (SW-05), set in `Package.swift` and `scripts/Info.plist`; `check-app.sh` fails if they disagree.
- Removal of system-wide items will use an admin password prompt, not a privileged helper (SW-40).
- **Root never trusts what the user can write** (security review of SW-43): anything a root script acts on lives in a root-owned place, and the script checks paths, domain, owner and hash itself before acting.
- `launchctl disable` doesn't change System Settings' switch (checked 2026-12-09 on Usage's Helper Updater): System Settings has one switch per app or developer, and it stays as it was.
