# Stowaway backlog

The plan for building Stowaway, from reading the first background item to a public release. Each milestone ends with something usable. Items have IDs (`SW-12`) so commits and issues can refer to them.

Status: `[ ]` to do · `[~]` in progress · `[x]` done

## Now / next / later

- **Now:** M0, M1 and M2 are done: `stowaway list` reads every background item as System Settings shows it, and explains each one: its owner (SW-20), signer (SW-21), whether it's left behind (SW-22), what it does (SW-23), whether it's running (SW-24) and, for common ones, a sourced note (SW-25). M3 has begun: the main window lists everything (SW-30) with a detail pane (SW-31), search and filters (SW-32).
- **Next:** M3, the app.
- **Later:** M3 app, M4 safe removal, M5 watching, M6 release.

## Scope

**In scope:** showing everything that starts or runs in the background on a Mac (the items behind System Settings → General → Login Items & Extensions), explaining who each one belongs to and what it does, and removing the ones the user doesn't want, safely and reversibly.

**Out of scope:**
- A general "cleaner" (caches, leftover app files, disk space). That's CleanMyMac's territory, and it's what power users distrust.
- Malware detection. Stowaway shows signer and origin facts; it doesn't judge files as malicious. Link to tools like KnockKnock for that.
- Editing launchd jobs (schedules, keys, environment). That's Lingon and LaunchControl.
- Apple's own items. They're shown for completeness, read-only.
- iPhone or iPad versions.

## Architecture

```
StowawayApp (SwiftUI window app)      stowaway (command-line tool)
            \                            /
             StowawayCore (Swift package)
             ├── Models: BackgroundItem, ItemKind, Disposition, Owner, Signature
             ├── Parsers: BTM dump, launchd plists           (pure, fully tested)
             ├── Inventory: items + files + apps → explained list (pure, fully tested)
             ├── Removal plan: item → steps, with undo        (pure, fully tested)
             └── System protocol
                   ├── LiveSystem: sfltool, the file system, LaunchServices, code signing
                   └── FakeSystem: for tests
```

The same idea as Steadio: the logic never runs commands or touches files itself. It takes "this is the BTM dump, these plist files exist, these apps are installed" and returns "these are the items, who owns them, and what removing one would take". That keeps it testable with fixtures instead of a real Mac.

## What the data looks like

Checked on macOS 27.2: `sfltool dumpbtm` **needs an admin password**. It shows the system's own authorization dialog, unless an admin password was typed in the last few minutes, which is why it first seemed to run without one (corrected 2026-12-09). It lists about 80 records in groups per user ID (`-2`, `0` and `501` on this Mac). Each record has a UUID, name, developer name, Team ID (when signed), type, flags, disposition, identifier, URL (an app, a plist, or a path inside an app bundle), executable path, generation, last use, bundle identifier and parent identifier.

- **Types seen:** app, developer, login item, agent, legacy agent, legacy daemon, Spotlight importer, Quick Look, background app refresh.
- **Dispositions seen:** combinations of enabled/disabled, allowed/disallowed and notified/not notified, e.g. `[enabled, allowed, notified] (0xb)`. "Allowed" is the toggle in System Settings.
- **Hierarchy:** items point to a parent (`Parent Identifier`) that's an app or a developer, which is how System Settings groups them.
- **Legacy items** (`legacy agent`, `legacy daemon`) are plist files in `~/Library/LaunchAgents`, `/Library/LaunchAgents` and `/Library/LaunchDaemons`. Modern ones (`agent`, `login item`) live inside the app bundle and are registered through `SMAppService`.

## Known risks

These shape the plan. Each has an item below.

- **The BTM dump is undocumented.** `sfltool dumpbtm` output is meant for people, not programs, and Apple can change it in any release. Parse it defensively, keep real dumps as test fixtures, and fall back to scanning the launchd folders when parsing fails (SW-10, SW-11).
- **Reading the dump needs an admin password.** `sfltool dumpbtm` asks through the system's dialog on macOS 27.2 (and presumably 14 and 15). Asking every time the app opens would be poor, so the app needs a plan for when to ask (SW-17) and a useful list without it: the launchd folders can be read freely (SW-11, SW-16).
- **Removing the wrong thing breaks apps.** Deleting a helper can stop VPNs, backup tools or drivers from working. Removal must always be reversible (move, never delete), explain what will stop working, and refuse Apple's items (SW-44).
- **System-wide items need admin rights to remove.** Files in `/Library` belong to root. A privileged helper (`SMAppService` daemon) needs a signed app, which means the paid Apple Developer Program. SW-40 chose the free path: an admin password prompt for each removal.
- **Some items can't be removed on their own.** Modern agents and login items live inside their app. Stowaway can only switch them off (the same toggle as System Settings) or point at the app (SW-45).
- **Stale records.** After an app is deleted, its BTM records often stay. The only tool Apple provides, `sfltool resetbtm`, wipes every third-party record at once. How to clear a single record needs a spike (SW-46).
- **No App Store.** Running `sfltool`, reading `/Library` and removing files rule out the sandbox. Distribute directly, like Steadio.

## M0 Foundation

- [x] **SW-01 Package layout.** `Package.swift` with the `StowawayCore` library, the `stowaway` executable and the `StowawayApp` target; `swift build` works. The platform is macOS 14 for now, until SW-05.
- [x] **SW-02 Tests.** Swift Testing target with a fixture folder; run with `swift test`.
  - *Change:* the first fixture, `dumpbtm-27.2.txt`, keeps the exact format of a real dump but its contents are made up, since a real dump is a list of someone's installed software and the repo is public. It covers every type, disposition and field shape seen on a real Mac (`Fixtures/README.md`).
- [x] **SW-03 CI.** GitHub Actions on a macOS runner: build and test on every push and pull request (`.github/workflows/ci.yml`), then bundle and check the app (SW-04).
- [x] **SW-04 App target.** A regular window app (Dock icon, one main window), since this is an inspector you open, not a menu bar tool. `scripts/bundle-app.sh` builds `build/Stowaway.app`, as in Steadio, ad-hoc signed and with the real SDK stamped in.
  - *Tests:* `scripts/check-app.sh` checks the finished bundle (valid Info.plist, version matching `Stowaway.swift`, bundle ID, no `LSUIElement`, executable, signature, minimum macOS and SDK in the binary); CI runs it after bundling. Checked that it fails on a broken bundle. Checked by hand: opened with `open`, it has a Dock icon, its window and the standard menus, and quits cleanly.
- [x] **SW-05 Minimum macOS.** Background Task Management arrived in macOS 13. Pick 13 or 14 after checking whether `sfltool dumpbtm` needs admin rights there.
  - *Decision (2026-12-09):* **macOS 14.** SwiftUI's `@Observable` needs it, it matches Steadio so code can move between the two, and macOS 13 no longer gets security updates. The dump needs an admin password on 27.2 too (found later the same day), so that's no longer a reason to prefer either. Someone on Sonoma or Sequoia should still run it once before release (SW-62).

## M1 Reading background items

Done when `stowaway list` shows every item System Settings shows, with its type, state and file.

- [x] **SW-10 Parse the BTM dump.** Records grouped by user, every field above, unknown fields kept rather than dropped. Accept: parsing the fixture gives the same count as `grep -c '^ #'`, and an unrecognized line never fails the whole parse.
  - *Done:* `BTMDump.parse` in `BTMDump.swift`. Types and dispositions are read from their numbers (`0x10000` marks legacy items; enabled `0x1`, allowed `0x2`, notified `0x8`), falling back to the words. Unreadable lines become `warnings`. 28 tests (`BTMDumpTests`), including Windows line endings, which caught a bug: in Swift `"\r\n"` is one Character.
  - *Checked by hand* against two real dumps from this Mac (80 records each, no warnings, every type and disposition recognized) with `STOWAWAY_REAL_DUMP=<file> swift test --filter readsARealDump`. Real dumps are never committed.
- [x] **SW-11 Scan the launchd folders.** Read every plist in `~/Library/LaunchAgents`, `/Library/LaunchAgents` and `/Library/LaunchDaemons`: label, program or arguments, `RunAtLoad`, `KeepAlive`, `StartInterval`. Also finds items the BTM dump misses.
  - *Done:* `LaunchdScan.scan` and `LaunchdJob.parse` in `LaunchdJob.swift`. Also reads calendar schedules, watched paths, `Disabled` and symbolic links (Homebrew). Missing folders are skipped; broken, empty or dangling files become `problems`. Needs no password. 19 tests (`LaunchdJobTests`) in temporary folders.
  - *Checked by hand,* read-only, on this Mac's folders (`STOWAWAY_REAL_FOLDERS=1 swift test --filter readsTheRealFolders`): 19 jobs and 2 problems, both empty `<dict/>` plists left by Google's old updater. Those are the kind of leftover SW-22 should flag.
- [x] **SW-12 Merge them.** One `BackgroundItem` per real thing: a BTM record matched to its plist and executable, grouped under its parent app or developer the way System Settings groups them.
  - *Done:* `Inventory.merge(dump:scan:)` in `Inventory.swift`, pure. App and developer records become `ItemOwner`s; every other record is a `BackgroundItem`. Legacy records are matched to their plist by path (or where a link points), then by label within the same kind of folder. A record listed under several users is one item. Paths inside an app (`Contents/…`) are resolved against the app. Jobs no record matches become items of their own, so the list still works without the dump (SW-16). An unreadable plist is attached to its record (SW-22). Owners named but not in the dump (`2.com.apple.weather`) get a placeholder. 16 tests (`InventoryTests`).
  - *Found on the real dump:* an **enabled app record with nothing under it is an app that opens at login** (5 on this Mac, Steadio among them), so it's also an item of its own; disabled app records are only parents. To confirm against System Settings' "Open at Login" list in SW-14.
  - *Checked by hand,* read-only, with a dump from this Mac and its real folders (`STOWAWAY_REAL_DUMP=<file> swift test --filter mergesARealDump`): 80 records and 19 jobs give 37 items in 30 groups; every job matched a record, and no legacy record lost its plist.
- [x] **SW-13 `System` protocol and fake.** Running `sfltool`, reading files and looking up apps sit behind a protocol, with a fake for tests.
  - *Done:* `System`, `LiveSystem` and `SystemError` in `System.swift`; `FakeSystem` (files, links and apps in memory, a scripted dump, a count of dump calls) in the test target. `LaunchdScan.scan` reads through it, and `Inventory.read(from:includingDump:)` reads and merges, running the dump only when asked, since it brings up the password dialog. A failed dump throws for now; SW-16 replaces that with the fallback. 12 tests (`SystemTests`); SW-11's temporary-folder tests now run through `LiveSystem`.
  - *Not run here:* `LiveSystem.dumpBTM()` against the real `sfltool` (it would open the password dialog). Its `run` helper is tested with `/bin/echo` and `/bin/sh`: output, exit status and message, a missing program, and 300 KB on both streams at once. First real run comes with SW-14.
- [x] **SW-14 `stowaway list`.** Prints items grouped by owner; `--json` for scripts. Accept: matches System Settings → Login Items & Extensions on this Mac.
  - *So far:* `stowaway list` reads the launchd folders only, with no password, and says what's missing; `stowaway list --all` also reads the dump (SW-17). Text and JSON are built by `ListReport` in `StowawayCore`: one line per item with name, kind, state (`on`, `off` in System Settings, `disabled`, `unknown` without the dump) and its plist or bundle. 7 tests (`ListReportTests`).
  - *Run on this Mac (2026-12-09):* without `--all`, 19 jobs and the two empty Google plists; with `--all` (password typed), 37 items in 30 groups, no unreadable lines, EA's two items `off`.
  - *Fixed after the first real run:* the dump writes home folders as `/Users/<user ID>` (`/Users/501/Applications/MiniMe.app`), which don't exist. `Inventory.merge` takes a map of user IDs to home folders, `System.userID` supplies it, and the real-dump check now fails if any `/Users/501/` path is left. Until then legacy agents only matched by label. Also seen: Steam opens at login from `~/.Trash/Steam.app`, which has since been emptied: an orphan for SW-22.
  - *Compared with System Settings by Mohamed (2026-12-09, screenshots):* Open at Login is exactly the five "opens at login" apps (SW-12 confirmed; Steam's icon is blank because its app is gone). Allow in the Background has the same 30 rows in the same order. An app and a developer record of the same company are separate rows there too (Docker, Docker, Docker Inc; Steam twice). One fix came out of it: System Settings shows items of the nameless "Unknown Developer" record (unsigned software, e.g. `redis-server`) as rows of their own, so `ItemOwner.Kind.unidentifiedDeveloper` splits them the same way. Remaining difference: System Settings says "Zoom" where the record says `zoom.us` (SW-20).
  - *Not shown by Stowaway yet:* System Settings' "Running in background" / "Last ran … ago" line (SW-24).
- [x] **SW-15 Which users.** Decide what to show from the `-2`, `0` and current-user groups: probably the current user plus system-wide items, labelled as such.
  - *Decision (2026-12-09):* show the current user's group and the system-wide ones (`-2`, `0`), as System Settings does; leave out other users' groups and say how many items they hold. On this Mac `-2` holds the LaunchDaemons, `0` only developer records and a parent app, and `501` everything else, including `/Library/LaunchAgents` (they run for each user who logs in).
  - *Done:* `Inventory.merge(currentUserID:)` drops other users' groups and sets `otherUsersItemCount`; `Inventory.read` passes `System.userID`. Each item has a `scope`: `user` (`~/Library/LaunchAgents`, items inside apps, apps that open at login), `allUsers` (`/Library/LaunchAgents`) or `system` (`/Library/LaunchDaemons`, root), shown as a column in `stowaway list` and in `--json`. M4 uses it to know when the admin password is needed. 4 tests.
  - *Checked by hand:* `stowaway list` on this Mac gives 10 system, 3 all users (XQuartz, Zoom ×2) and 6 user jobs, matching the folders. Other users' groups couldn't be checked here (one user on this Mac): covered by tests with a made-up `502` group.
- [x] **SW-16 When the dump fails.** If `sfltool dumpbtm` fails, or the user cancels the password dialog, fall back to the launchd folders (SW-11) and say in the app why the list may be incomplete. Tests: the fake system returning an error, empty output, a cancelled password prompt.
  - *So far:* `Inventory.read` no longer throws. When the dump fails, is cancelled, prints nothing or prints nothing readable, it lists the launchd folders and sets `dumpProblem` (`DumpProblem`: cancelled, failed with the reason, empty, unreadable). A dump whose groups are all empty still counts as a dump. `stowaway list --all` says at the top why the full list is missing; `--json` has `dumpProblem` and prints it to standard error too. 7 tests (`SystemTests`).
  - *Checked by hand (2026-12-09):* Mohamed ran `stowaway list --all` and pressed Cancel: it said "the password dialog was cancelled" and listed the 19 folder jobs, so `sfltool`'s message does mention cancelling. Other failures show `sfltool`'s own message.
- [x] **SW-17 When to ask for the password** (decision). `sfltool dumpbtm` needs one. Options: ask on every launch; or open with the launchd-folder list straight away and offer "Show everything" that runs the dump (and its password dialog) on request. The second looks better; check what the dialog says first, since it names `sfltool`, not Stowaway.
  - *Decision (2026-12-09):* **on request.** Stowaway opens with the launchd-folder list straight away (no password) and offers "Show everything", which runs the dump and its password dialog. The command line works the same way: `stowaway list` and `stowaway list --all`. Since the dialog names `sfltool`, the app should say just before it appears that the system will ask, and why (SW-35).

## M2 Explaining each item

Done when every item answers "whose is this, is it still needed, and what does it do?" in plain words.

- [x] **SW-20 Owner.** Resolve the owning app from the bundle and parent identifiers through LaunchServices; show its name and icon. Use the app's display name, as System Settings does: the record for Zoom says `zoom.us`, System Settings says "Zoom". For legacy items with no parent, guess from the label (`us.zoom.*` → Zoom) and the executable's location.
  - *Done:* `AppCatalog` and `AppInfo` in `AppCatalog.swift`; `System` gained `appInfo(atPath:)` and `installedApps()` (`/Applications`, `~/Applications`, `/System/Applications`, one level of folders inside each). `Inventory.merge(apps:)` names app owners as Finder does (`URL.localizedName`: "Zoom" for `zoom.us.app`, whose Info.plist says `zoom.us`) and finds the app for owners the dump names but doesn't list. A recorded app path is kept even when the app is gone (SW-22). Items no record owns get a guessed owner, marked `ownerGuess`: the program is inside an installed app (the outermost one), or else the label shares at least two parts with exactly one installed app's bundle identifier (`com.docker.socket` → `com.docker.docker`); several equal matches (`com.google.*`) mean no guess. A guessed owner joins the app's group from the dump. `stowaway list` marks such groups "guessed". 16 tests (`AppCatalogTests`), including `LiveSystem` reading Finder and the installed apps.
  - *Checked by hand on this Mac:* without the password, 16 of the 19 jobs get an owner, all correct (Cloudflare WARP, Docker, EA app, TeamViewer, Usage, Windscribe, XQuartz, Zoom); Google's updater (several Google apps), steamclean (Steam deleted) and redis (Homebrew) stay unowned. With the saved dump, the groups now match System Settings' list exactly, "Zoom" included.
  - *Left for the app (M3):* the owner's icon, from its app path with `NSWorkspace`.
- [x] **SW-21 Signer.** Read the code signature of the executable (`SecStaticCode`): developer name, Team ID, Apple-signed, Developer ID, ad-hoc or unsigned. This replaces "item from unidentified developer" with something useful.
  - *Done:* `Signature` in `Signature.swift`: Apple, App Store, Developer ID, other certificate, ad hoc, unsigned, or unreadable (only root can read the file), with Team ID, developer name and certificate name. `LiveSystem.signature(atPath:)` uses `SecStaticCode` and checks requirements without hashing the whole bundle again (Xcode is gigabytes). `Inventory.readingSignatures` checks each item's program, or else its bundle, skipping files that are gone. `stowaway list` has a signer column (cut to 30 characters); `--json` has `signer`. 14 tests (`SignatureTests`), the live ones on an Apple binary, copies re-signed ad hoc or stripped with `codesign`, a file only root can read, and a missing one.
  - *Checked by hand on this Mac (saved dump):* 25 items Developer ID, 4 Apple (Xcode's plug-ins), 2 App Store (Command X, Launchy: Apple signs these, so only the Team ID is known), 2 ad hoc (Steadio, redis), MiniMe a self-made certificate ("MiniMe Local Signing"), Docker's socket helper unreadable without admin rights; Steam and background app refresh have no file to check. The whole list takes about 2 seconds.
- [x] **SW-22 Orphans.** Flag items whose app was deleted or whose executable no longer exists. These are the main thing people want to clean up.
  - *Done:* `Inventory.findingOrphans(exists:)` fills `BackgroundItem.missingFiles` (`MissingFile`: the owner `app`, the `program`, the BTM record's `plist`, or the `bundle`); `isOrphan` when any is missing. Pure: it's given the check, `System.fileExists` in `Inventory.read`. A file inside a missing app isn't listed again; relative paths and bare command names (`sh`) aren't checked; an unreadable plist stays a `plistProblem`. `stowaway list` ends the line with "← left behind: app gone (…)"; `--json` has `missing`. 11 tests (`OrphanTests`).
  - *Checked by hand on this Mac:* with the saved dump, exactly one orphan: Steam, opening at login from `~/.Trash/Steam.app`, which has been emptied. None of the 19 folder jobs is one. The two empty Google plists aren't items (no record points to them); they're listed as files launchd ignores (SW-11).
- [x] **SW-23 Plain-language kind.** "Starts when you log in", "Runs all the time, for every user, with admin rights" (daemon), "Checks for updates on a schedule", "Spotlight plug-in", derived from the type and plist keys.
  - *Done:* `BackgroundItem.summary` in `ItemSummary.swift`, pure: when it runs (at login or startup, keeps running, restarted when needed, every N hours, on a schedule, when files change, when another program asks via `MachServices`/`Sockets`/`LaunchEvents`, or not by itself) and for whom (you, every user, as root for the whole Mac), plus "Its plist switches it off" and "Its name suggests it checks for updates". Plug-ins, login items, apps that open at login and background app refresh get a sentence each. `stowaway list` prints it under each item; `--json` has `summary`. 8 tests (`ItemSummaryTests`).
  - *Checked by hand:* read through `stowaway list` on this Mac; e.g. Cloudflare WARP "Starts when the Mac starts up and keeps running, as root for the whole Mac", Usage's updater "Runs every 6 hours, for you. Its name suggests it checks for updates", TeamViewer's helper "Starts when another program asks for it".
- [x] **SW-24 Last used** and whether it's running now (`launchctl print`).
  - *Done:* `LaunchdDomain.parse` in `RunState.swift` reads `launchctl print system` and `launchctl print gui/<uid>` (no admin rights): the `services` block (process ID, last exit status, label) and the `disabled services` overrides, which SW-41 will need. `Inventory.readingRunStates` gives each item a `RunState` (running with its process ID, not running with its last exit status, or not loaded), looking daemons up in `system` and everything else in the user's domain, by plist label or the label in the BTM identifier (login items and agents inside apps). Apps that open at login are running when `application.<bundle id>.…` has a process. Plug-ins and background app refresh have none. `lastUsed` comes from the dump's `Last Use`. `stowaway list` has a running column and "Last ran <day>." after the summary; `--json` has `running`, `pid` and `lastUsed` (ISO 8601; `ListReport.decode` reads it back). 14 tests (`RunStateTests`) with made-up `launchctl print` fixtures.
  - *Checked by hand on this Mac:* matches System Settings' "Running in background" lines (Command X, Launchy, MiniMe, Steadio, Ollama, redis, Usage, Windscribe running; Spotify, Steam, TeamViewer, XQuartz, Zoom not), and EA's switched-off items are not loaded. One difference: System Settings calls an app's row running when the app itself runs (Cloudflare WARP), while Stowaway reports the item, its login launcher, which quits after opening the app. For the app's group header (M3).
- [x] **SW-25 Known items.** A small, curated list of common items (Google Updater, Zoom updater, Adobe, Microsoft AutoUpdate) with one line on what each does and whether it's safe to remove. Sourced and dated, kept in a JSON file.
  - *Done:* `KnownItems.json` with 10 entries: Google Updater, Zoom's updater and update helper, Microsoft AutoUpdate, Adobe Genuine Service, Adobe's integrity service, Adobe's Acrobat updater, Docker Desktop's two helpers, Homebrew services. Each has launchd labels (`*` for a prefix), what it does, what removing it costs, and sources marked `vendor`, `forum` or `research`; researched 2026-12-09. Official pages exist only for Docker and Adobe Genuine Service; the rest rest on Microsoft's Q&A, vendors' community forums, Apple Community threads and a security talk. Team IDs only where read from a signed copy on this Mac (Google `EQHXZ8M8AV`, Zoom `BJ4HAAB9B3`, Docker `9BNSXJN65R`); an item with a known label but another signer gets a warning, since anyone can name a file `com.google.…`. A Dropbox entry was dropped: its only source turned out to be about Google. `Inventory.identifyingKnownItems` matches by launchd label; `stowaway list` prints the note under the item, `--json` has `known` with the sources. The list ships in SwiftPM's `Stowaway_StowawayCore.bundle`; `scripts/bundle-app.sh` copies it into the app and `check-app.sh` fails without it (checked by removing it). If it can't be found, Stowaway runs without notes. 9 tests (`KnownItemsTests`), including that every shipped entry has sources.
  - *Checked by hand on this Mac:* `stowaway list` shows notes for Google's updater, Zoom ×3, Docker ×2 and redis, all signed by the expected Team ID.
  - *Reviewed with Mohamed (2026-12-09):* the "Safe to remove if … isn't installed" lines were the draft's own reading, not the makers' words, so they now state the fact instead ("If no Google apps are installed, it's a leftover with nothing to update"); a test keeps "safe" out of the list. Microsoft's and Adobe's Team IDs stay out until read from installed copies: a wrong one would warn about genuine software.
  - *Follow-up:* add Microsoft's and Adobe's Team IDs when a Mac with their apps is at hand (`codesign -dv <app>`).

## M3 The app

Done when the app can replace the Login Items & Extensions pane for understanding what's on your Mac.

- [x] **SW-30 Main window.** Items grouped by owner, with icon, name, kind, state and badges (orphan, unsigned, runs as admin).
  - *So far:* `ContentView.swift` and `AppModel.swift` in `StowawayApp`. The window opens with the list that needs no password and a line saying what's missing; "Show Everything…" first explains that macOS will ask for the password in a dialog naming `sfltool`, and that Stowaway only reads (SW-17), then reads the full list off the main thread. A cancelled dialog falls back to the folders and says so (SW-16). Groups have the owner app's own icon, its name and "App", "Developer" or "(guessed)"; rows the item's name, plain kind, running dot, plain-language summary (SW-23), known-item note (SW-25), On/Off, and badges: Left behind, Unexpected signer, Unsigned, Ad hoc, Runs as root, each with a tooltip. Files launchd ignores are listed at the end. Reload with ⌘R. The row facts (`badges`, `switchState`, group `title` and `subtitle`, `statusLine`, `Kind.displayName`) are in `StowawayCore/ItemDisplay.swift`, shared with `stowaway list`; 7 tests (`ItemDisplayTests`).
  - *Checked by hand:* opened the bundled app on this Mac and looked at a screenshot of its window: the 19 folder jobs grouped under Cloudflare WARP, Docker and the rest with their app icons, running dots matching `launchctl`.
  - *Checked by Mohamed (2026-12-09):* "Show Everything…" with the password reads the full list in the window. The window's Cancel path wasn't tried. It uses the same `dumpProblem(for:)` that read his cancelled dialog correctly in `stowaway list --all`, and it's covered by the SW-16 tests.
- [x] **SW-31 Detail pane.** Everything known about the selected item: files, signer, plist keys, last used, raw BTM record.
  - *Done:* `BackgroundItem.details(owner:)` in `StowawayCore/ItemDetails.swift` builds the sections: About (kind, who it runs for, switch, running now with the process ID or last exit status, last ran, owner and how it was guessed, where it was found, each badge explained), the known-item note with its sources, Files (plist, program, bundle, app, link destination, plist problem; missing ones marked), Signature, Launch settings (label, arguments, RunAtLoad, KeepAlive, interval, schedule, watched paths, other keys) and the raw BTM record, unknown fields included. Empty sections are left out. The app shows them in an inspector beside the list (⌥⌘I hides it), values selectable, paths and identifiers in monospace so they aren't hyphenated; the first item is selected on load. 5 tests (`ItemDetailsTests`).
  - *Checked by hand:* screenshot of the bundled app on this Mac with Cloudflare WARP's daemon selected: signer, Team ID, certificate and launch settings as `launchctl` and `codesign` report them. A hyphenated label ("ma-cos") led to showing identifiers as code.
- [x] **SW-32 Search and filters.** Orphans only, unsigned only, enabled only, system-wide only. *Done:* `InventoryFilter` and `Inventory.filtered(by:)`: every search word has to match the name, label, path, owner or developer, with case and accents ignored. There are toggles for Left Behind, Unsigned or Ad Hoc, Switched On and System-Wide. Tested in `InventoryFilterTests`. Checked by hand: the search field and filter menu sit in the toolbar, and paths and labels in the detail pane wrap without hyphens (`CodeText`).
- [x] **SW-33 Actions that don't change anything.** Reveal in Finder, copy path, open the System Settings pane.
  - *So far:* `ItemActions` (`StowawayCore/ItemActions.swift`) chooses what to show in Finder: the plist, else the bundle, else the program, skipping files that are gone, including files inside a missing app. It also chooses what to copy (each path once, then the launchd label) and holds the Login Items & Extensions link. 7 tests (`ItemActionsTests`). In the window, a row's context menu has Show in Finder, the Copy items and Open Login Items Settings. The detail pane has Finder, Copy and Settings buttons, with the full names in their tooltips.
  - *Checked by hand:* a screenshot of the window shows the buttons fitting the detail pane.
  - *Checked by Mohamed (2026-12-09):* the buttons work.
- [x] **SW-34 Logo and app icon.** (Replaced by SW-38.) A ship's porthole with a pair of eyes peering out of the dark glass: a stowaway, about to be found. Same process as Steadio's icon: `Design/make-icon.py` writes the flat `icon.svg` (for `Stowaway.icns`, macOS 14 and 15) and the layered Icon Composer `Stowaway.icon` (Liquid Glass on 26 and later, the glass layer translucent); `Design/render-icons.sh` renders the sizes, the `.icns`, `logo-256.png` and `preview.png` (all six appearances, via `ictool`); `scripts/bundle-app.sh` compiles the layers into `Assets.car`.
  - *Why the porthole:* three sketches were compared at 256 and 32 px against Apple's App Icons guidance (one idea, few filled shapes, no thin lines, no baked effects, works in every appearance). A crate with eyes under its lid was charming but read as "a box" at 32 px; a lantern beam finding eyes was busy and dark like Steadio's. The porthole has the boldest silhouette, keeps its eyes readable small, and its brass is a sibling to Steadio's amber. Eyes enlarged ~15% after checking 16 to 64 px.
  - *Tests:* `scripts/check-app.sh` now fails without `Stowaway.icns` or `Assets.car` (checked by removing `Assets.car`). Checked by hand: `NSWorkspace` draws the bundled app's layered icon (this Mac uses the dark icon style).
- [x] **SW-35 First run.** One screen saying what Stowaway reads, that it never changes anything without asking, and how removal can be undone.
  - *Done:* `Welcome` (`StowawayCore/Welcome.swift`) holds the text. It covers what Stowaway reads (and that the password is asked for only on Show Everything), that it changes nothing on its own and each change will wait for confirmation, and that removal will move plists to a Removed folder rather than delete them (SW-42, SW-47). It also has a version that brings the sheet back when the promises change. 2 tests (`WelcomeTests`, which keep "safe" out of the text as in SW-25). `WelcomeView` is a sheet over the main window on first launch, and Help → Welcome to Stowaway shows it again.
  - *Checked by hand:* a screenshot shows the sheet on first launch.
- [~] **SW-36 Accessibility.** VoiceOver labels, full keyboard use.
  - *So far:* each row reads as one sentence, `BackgroundItem.spokenDescription`: its name, kind, whether it's running and switched on, what it does, its known note and its badges. 3 tests (`ItemAccessibilityTests`). Icons are hidden from VoiceOver; group headers and welcome points are read as one element each. An Item menu gives every action a key: Show in Finder ⌥⌘R, Copy Path ⌥⌘C, Open Login Items Settings ⌥⌘,. The list moves with the arrow keys, Reload is ⌘R and Details ⌥⌘I.
  - *Still to check:* a VoiceOver pass (⌘F5) and keyboard-only use with Full Keyboard Access, by Mohamed.

## M4 Safe removal

Done when the user can remove an unwanted item and get it back if something breaks.

- [x] **SW-37 A simpler window.** Mohamed (2026-12-09): "the UI has a lot of things that can be improved and made simpler for the user".
  - *Done:* rows have a plain name, `BackgroundItem.title`: the known item's name, or the meaningful end of the label, so "com.windscribe.helper.macos" becomes "Windscribe Helper". Under it is one line on what the item does. Badges appear only for warnings (left behind, unexpected signer, unsigned), with no "Runs as root" on every daemon. The running dot shows only when an item is running, and On/Off only when it's off. Group headers show the owner and a count instead of "App (guessed)", which moved to a tooltip. The detail pane leads with the plain name, with the label under it in small monospaced text. Launch settings and the BTM record are folded into "Technical details". Search also matches the plain name. 13 tests (`ItemTitleTests`).
  - *Checked by hand:* a screenshot of the window on this Mac.
  - *Second pass (2026-12-09):* Mohamed: "it doesn't look clean at all". He chose System Settings-style cards over a sidebar layout or another tidy-up.
    - **List:** one rounded card per owner, with its icon and name. Items are single-line rows: the plain name, a short tag (`BackgroundItem.tag`: "At login", "Every 6 hours", "Always on", "On demand"), a green dot while running and "Off" when switched off. A warning shows as one orange triangle with a tooltip. A summary line at the top reads "19 background items" with Show All…. Removed items and ignored files have cards of their own. The arrow keys move the selection.
    - **Detail pane:** a large icon, the name, the owner and a status pill, then the actions. Below them sit the known item's description and "Without it" note, any warnings with why they matter, and four key facts (`keyFacts`: When, Runs for, Signed by, Last ran). Everything else is under Technical details.
    - **SwiftUI:** written to Apple's `swiftui-specialist` skill from Xcode 27 (`xcrun agent skills export`, installed in `~/.claude/skills`): one `View` type per section with narrow inputs, filtering cached in `AppModel` instead of in `body`, stable `Identifiable` ids for groups and detail rows instead of offsets, ternaries instead of conditional modifiers, and no soft-deprecated APIs.
    - 5 tests (`ItemPresentationTests`). Checked by hand with screenshots.
- [x] **SW-38 A new icon.** Mohamed (2026-12-09): the porthole with eyes "looks really bad and unprofessional". Replace SW-34's mark.
  - *Done:* a clean steel porthole, and through its glass the list of what's hidden aboard: three rows, the middle one lit and marked with an amber dot. There are no bolts and no cartoon eyes. Mohamed chose it from three sketches compared at 256 and 32 px on light and dark: this one, a plain list with one row picked out, and a magnifier over a hidden card. The same `make-icon.py` and `render-icons.sh` pipeline; the layers are ring, item, rows and glass.
  - *Checked by hand:* `preview.png` shows all six appearances; `check-app.sh` passes.
- [x] **SW-40 How to get admin rights** (decision). An admin password prompt for each removal (free, works with ad-hoc signing) or a privileged helper (needs the paid Developer Program).
  - *Decision (2026-12-08):* the free password prompt, matching Steadio's free, ad-hoc signed releases. Only system-wide removals (SW-43) ask for it; user-level changes never do. Reading the full list needs a password too, but through `sfltool`'s own dialog (SW-17).
- [x] **SW-41 Switch an item off** without removing anything: `launchctl bootout` and `disable`. Fully reversible.
  - *So far:* `SwitchPlan` (`StowawayCore/Switching.swift`).
    - **Off:** `bootout <domain>/<label>`, skipped when the job isn't loaded, then `disable`.
    - **On:** `enable`, then `bootstrap <domain> <plist>` when it isn't loaded.
    - **Domains:** agents use `gui/<uid>` as the user; daemons use `system`, all in one `sh` script behind one administrator prompt via `osascript … with administrator privileges` (SW-40). A cancelled prompt changes nothing.
    - **Tolerated:** "No such process" from a bootout, and "already loaded" from a bootstrap. Any other failure stops and reports launchctl's message.
    - **Refused:** Apple's items (by label or signature), items with no launchd plist of their own (SW-45), and switching on an item whose plist is gone.
    - **Shown:** launchd's disabled override now shows as Off, so a switched-off item reads as off after a reload.
    - **Window:** a Switch Off… / Switch On… button in the detail pane and the context menu, with a confirmation that says what will happen. Copy and Settings moved into a "…" menu.
    - 13 tests (`SwitchingTests`), all against `FakeSystem`. One runs the administrator script through a real `sh` with a stand-in for launchctl. Nothing was switched on this Mac.
  - *Checked by Mohamed (2026-12-09):* switching off Usage's Helper Updater (an agent) worked: launchd lists it as disabled and not loaded, its plist is untouched, and the row shows Off. **System Settings' switch doesn't follow:** Usage stayed on under Allow in the Background. It's one switch for the whole app, which still runs Usage Helper. The confirmation now says so.
  - *Also checked by Mohamed:* switching Helper Updater back on, and XQuartz's Privileged Startx (a daemon) off and on with the password prompt, including Cancel. Afterwards launchd lists both as enabled and loaded, as they were.
- [x] **SW-42 Remove a user item.** Stop it, then move its plist to Stowaway's own "Removed" folder (never delete).
  - *So far:* `RemovalPlan` (`StowawayCore/Removal.swift`).
    - **The user's own agents** (`~/Library/LaunchAgents`) move as the user; items for the whole Mac move as root (SW-43). Apple's are refused (SW-44).
    - **Steps:** `bootout gui/<uid>/<label>` (skipped when it isn't loaded, and fine if it's already gone), then the plist moves into a new entry in `~/Library/Application Support/Stowaway/Removed/<date> <label>/`, beside a "Removed by Stowaway.json" note: label, title, original path, domain and date.
    - **Failures:** if the stop fails nothing moves. If the move fails, it says the item was left stopped. A linked plist moves as the link, so the app's own copy stays.
    - **Files:** the `System` protocol gained `createDirectory`, `writeFile`, `moveItem` (never overwrites) and `removeItem` (only for Stowaway's own entries).
    - **Window:** Remove… in the context menu and in the detail pane's "…" menu, with a confirmation that says nothing is deleted and that its app may add it back.
    - 10 tests (`RemovalTests`): the fake, plus the live file calls in a temporary folder.
  - *Checked by Mohamed (2026-12-09):* removed and restored Usage's Helper Updater. Afterwards the plist is back in `~/Library/LaunchAgents` and loaded.
- [x] **SW-43 Remove a system-wide item** with the admin prompt from SW-40.
  - *So far:* `RemovalPlan` covers plists directly in `/Library/LaunchDaemons` and `/Library/LaunchAgents` (`needsAdmin`). Links into an app are refused: removing the app removes those.
    - **A root-owned store:** system-wide removals go to `/Library/Application Support/Stowaway/Removed` (root:wheel, 755: readable, so the window lists them without a password). The first version kept them in the user's folder; a security review pointed out that malware running as the user could then edit the note or the plist and have root put anything anywhere. One root script checks the source path, stops the item, moves the plist, records its SHA-256, and writes the note itself.
    - **Restore:** one prompt. Before trusting anything, the root script checks the destination (directly in one of the two folders, no `..`), the domain (`system` or `gui/<digits>`), and that the stored plist is a plain root-owned file whose SHA-256 matches. Then it moves it back, sets root:wheel and 644, clears the entry and runs `bootstrap`.
    - **Listing:** a note in the user's folder that claims to need root is ignored. A cancelled prompt changes nothing.
    - 11 tests (`SystemWideRemovalTests`). They run against `SandboxSystem`, which maps every path into a temporary folder and runs the real root scripts in `sh`, with stand-ins only for launchctl, chown and the root-owner check. They cover a tampered plist, a stored file not owned by root, a forged note in the user's folder, odd paths and domains, and a planted link.
  - *Checked by Mohamed (2026-12-09):* removed and restored XQuartz's Privileged Startx with the password. Afterwards the plist is back, root:wheel 644 and loaded, and the root-owned store is root:wheel 755 and empty.
- [x] **SW-44 Guard rails.** Refuse Apple's items and anything SIP protects; warn for items whose owner app is still installed; say what will stop working before confirming.
  - *Done:* `StowawayCore/GuardRails.swift`.
    - **Protected:** `BackgroundItem.isProtected` covers Apple's items (by label or signature), plists or programs in SIP's folders (`/System`, `/usr` except `/usr/local`, `/bin`, `/sbin`, `/Library/Apple`), and files with the SIP `restricted` flag. The flag is read with `lstat` through the new `System.isRestricted`, in `Inventory.readingProtection`. Protected items can't be switched off or removed; the button is greyed out, and its tooltip says why.
    - **Notes before a change:** `notesBeforeChange` adds them under the confirmation's explanation:
      - what stops working: the known item's "if removed" note, otherwise a plain line about its app or developer (root items: "parts that need administrator rights"), or that Stowaway can't tell;
      - when removing, if its app is still installed: that the app may add it back, and that uninstalling the app is the way to be rid of it;
      - when switching off: that the app may not work fully while it's off.
    - 8 tests (`GuardRailTests`). On this Mac no launchd plist carries the restricted flag (`ls -lO`), so nothing that was allowed is now refused.
  - *Checked by hand:* not yet seen in a dialog; it shows the next time Mohamed switches off or removes an item.
- [x] **SW-45 Items inside apps.** For `SMAppService` agents and login items, offer the switch-off from SW-41 and explain that removing them means removing the app.
  - *So far:* `BackgroundItem.isInsideApp`: an agent, daemon or login item that isn't legacy, has no plist in a launchd folder, and has a label in its BTM identifier (`8.org.example.helper`).
    - **Switching:** off is `bootout` (skipped when it isn't loaded) and `disable`, with the label from the identifier, as for plists; daemons ask for the password. On is only `enable`: there's no plist of its own to bootstrap, so its app loads it the next time it asks, or at the next login. The confirmation says so.
    - **Removing:** refused (`RemovalRefusal.insideApp`): its app registers it again whenever it runs. Apps that open at login are refused for both, with a pointer to Login Items & Extensions (`.opensAtLogin`). Apple's stay refused.
    - **Window:** the detail pane shows a note (`BackgroundItem.appNote`): "It's part of Lantern, which registers it again whenever it runs… to get rid of it, remove Lantern", with Show Lantern in Finder. For an app that opens at login, Open Login Items Settings. No note once the app is gone: the left-behind warning covers that.
    - 9 tests (`InsideAppTests`).
  - *Checked by Mohamed (2026-12-09):* switched an item inside an app off and back on from the window. Afterwards launchd lists Spotify's Startup Helper (`managed_by = com.apple.xpc.ServiceManagement`) as enabled and loaded, as before.
  - *Also checked by Mohamed:* switched Spotify's Startup Helper off and pressed Reload: it showed Off, and launchd listed it as disabled and not loaded. Mohamed then switched it back on from the window, and launchd listed it as enabled and loaded, with Spotify open.
- [ ] **SW-46 Stale records spike.** Find out whether a single orphaned BTM record can be cleared without `sfltool resetbtm`. If not, explain the reset clearly and let the user choose it.
- [x] **SW-47 Undo.** A "Removed" list with restore: move the plist back and `launchctl bootstrap` it.
  - *So far:* `RemovedItem.list` reads the Removed folder (newest first; an entry with no readable note or no plist is skipped). `RemovedItem.restore`:
    - refuses if something is already at the old path, for example a new copy from its app, so nothing is overwritten;
    - recreates the folder if it's gone and moves the plist back;
    - clears the entry, then runs `launchctl bootstrap <domain> <path>`. "Already loaded" counts as done. If the load fails, it says the item is back and will start at the next login.
  - *Fixed (2026-12-09, found by Mohamed):* an item switched off and then removed came back with "That didn't work": launchd still had it disabled and refused to load it ("Bootstrap failed: 5: Input/output error"). Restore now reads launchd's overrides first; if it's still switched off, it moves the plist back without loading it and says it's back and still off (`RestoreOutcome.backAndStillOff`), as the user and in root's script. 2 more tests. Checked by Mohamed: switched off, removed, ⌘Z: it came back Off with no error.
  - The window shows a "Removed" button in the toolbar, with the count, whenever something was removed (moved out of the list of what runs on 2026-12-09, at Mohamed's request). It opens a popover with each entry, when it was removed, and Restore ("Restore…" when it needs the password). Right after a removal, Edit → Undo Remove (⌘Z) puts it back; it does nothing if the item was already restored from the popover. Checked by Mohamed (2026-12-09): removed an item, then put it back with ⌘Z. The welcome text now describes removal in the present tense, and its version went to 2, so it shows once more.
  - 6 tests (`RestoreTests`).
  - *Checked by hand:* a made-up entry in the real Removed folder was read without errors, then deleted. The section sits below the fold, so the screenshot didn't reach it.
  - *Checked by Mohamed (2026-12-09):* restored both a user agent and a system daemon.
- [x] **SW-48 Activity log.** What Stowaway changed and when.
  - *So far:* `ActivityLog` (`StowawayCore/ActivityLog.swift`) keeps `Activity` entries in `~/Library/Application Support/Stowaway/Activity.json`: newest first, at most 500. Each has the date, action (switched off, switched on, removed, restored), title, label, domain, and a note when a restore came back but didn't load.
    - Only changes that happened are recorded: a cancelled password prompt or a failure isn't. Writing the log can't undo or hide the change it records.
    - A log that can't be read is kept beside the new one as `Activity.json.unreadable`. Nothing acts on the log; root never reads it.
    - **Window:** a History button in the toolbar (shown once anything was changed) opens a popover: each change with its icon, the item, and "Switched off 5 minutes ago".
    - 6 tests (`ActivityLogTests`).
  - *Checked by Mohamed (2026-12-09):* switched an item off and on, and saw both in History. He asked for the app's name too: each entry, and each Removed note, now keeps whose it is, shown as "Usage · Helper Updater" in History (app first, as in the window) and in the Removed list. Older entries without one still read. 2 more tests.

## M5 Watching (stretch)

- [ ] **SW-50 Notice new items.** Watch the launchd folders (FSEvents) and the BTM records, and notify with who added what. macOS's own "Background Items Added" notice doesn't say.
- [ ] **SW-51 Menu bar extra** for the watcher, off by default.
- [ ] **SW-52 Shortcuts and Spotlight actions** (App Intents): "Show orphaned background items". Needs the Xcode project question from Steadio's S-65 answered first.

## M6 Release

- [ ] **SW-60 README:** screenshot, install steps, privacy (what it reads, that it sends nothing), how it compares with Lingon, LaunchControl, CleanMyMac and KnockKnock.
- [ ] **SW-61 License.** MIT, like Steadio.
- [ ] **SW-62 DMG and GitHub Releases.** Same scripts as Steadio: universal, ad-hoc signed. Before the first release, have someone on macOS 14 or 15 run `sfltool dumpbtm` and the app once (SW-05, SW-17).
- [ ] **SW-63 Auto-updates** with Sparkle.
- [ ] **SW-64 Homebrew cask** in the repo's own tap.
- [ ] **SW-65 Website** on GitHub Pages.
- [ ] **SW-66 Launch:** reply in the Apple Community threads that asked for this (see `IDEA.md`), r/macapps and Show HN.
