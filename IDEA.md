# Stowaway: the idea

Chosen 2026-12-08 from the Project-Researcher run of that day (`Project-Researcher/reports/portfolio-ideas-2026-12-08T20-38-15.md`, idea #2). The name: background items are stowaways on your Mac, hidden, aboard without a clear yes, and often still there after their app is deleted.

## Background Items Inspector – make 'App Background Activity' explainable and removable

**Project** · intermediate · 3-5 weekends

A SwiftUI app that turns `sfltool dumpbtm` and the LaunchAgents/LaunchDaemons folders into a readable list. For every toggle in System Settings it shows the owning app, the signer, the file path, and whether the app still exists. It then safely removes orphaned or unwanted items, for people who see 'item from unidentified developer' and don't know what it is.

**Demand:** strong · **Competition:** few

**Why it stands out:** It hits exact skills from Apple macOS job postings (launchd, SMJobBless, code signing). It deals with privilege escalation and security, and it fixes a long-standing gap: System Settings can only toggle these items, not explain or remove them.

**The gap:** Nobody presents the BTM database the way System Settings shows it ('App Background Activity') with a plain-language owner, signer, 'app deleted' orphan flag and one-click safe removal. Users in 2026 threads ask how to remove items 'correctly', and today's answer is Terminal.

**People complaining**
- "I see that there are MANY launch items that refer to things I haven't used in years. ... I want to remove the offenders, but I'm not sure how to do it correctly." (Apple Community – 'Slow computer after Tahoe upgrade, remove launch items?', undated; Tahoe era (2026), [source](https://discussions.apple.com/thread/256243424))
- "Under login items and extensions, under app background activity, the application bash says "item from unidentified developer"." (Apple Community – 'Removing background activity from unidentified app', undated; 2026, [source](https://discussions.apple.com/thread/256318784))
- "How to remove items in Allow in the Background" (Apple Community (thread title), undated; Tahoe era, [source](https://discussions-jp-prz.apple.com/thread/256211951))
- "Multiple duplicates that constantly reproduce on my 24” M4 iMac" (Eclectic Light blog comments (jrswebhome…), 2025-12-03, [source](https://eclecticlight.co/2025/12/03/manage-login-and-background-items/))
- "I've had this problem for years and have learned to live with it." (Eclectic Light blog comments (joethewalrus), 2025-12-03, [source](https://eclecticlight.co/2025/12/03/manage-login-and-background-items/))

**Existing apps**

| App | Price | Status | What it gets wrong |
|-----|-------|--------|--------------------|
| [Lingon / Lingon Pro (Peter Borg)](https://peterborgapps.com/lingon) | Lingon free; Pro is a one-time purchase | Maintained (Lingon 10, 'macOS 14 and later') | A launchd job editor for power users. It doesn't map the BTM toggles in System Settings back to their owning app, signer and orphaned files. |
| [LaunchControl (soma-zone)](https://tinyapps.org/blog/soma-zone-utilities.html) | ~$33 (per a roundup; may be outdated) | Long-running paid utility | Expert-oriented and paid. The everyday 'what is this toggle and can I delete it?' user isn't who it's built for. |
| [CleanMyMac (MacPaw)](https://macpaw.com/how-to/stop-background-items-added-mac) | Subscription ($34.99/yr per TidBITS) or $89 one-time | Maintained | A large paid maintenance suite. It's overkill for one question, and power users distrust cleaner suites. |
| [Terminal: sfltool dumpbtm / resetbtm](https://eclecticlight.co/2025/12/03/manage-login-and-background-items/) | Built in | Undocumented | The output is a raw text dump, and resetbtm wipes all third-party items at once. |

**Other evidence**
- Eclectic Light (Dec 2025) recommends listing background items with `sudo sfltool dumpbtm` and resetting with the undocumented `sfltool resetbtm`. Both are Terminal-only, which shows there's no GUI for this. ([source](https://eclecticlight.co/2025/12/03/manage-login-and-background-items/))
- An Apple senior macOS Swift job listing names launchd, SMJobBless, code signing, notarization, entitlements and sandboxing. ([source](https://jobs.anitab.org/companies/apple/jobs/76664860-senior-software-engineer-swift-macos))
- System Settings offers no way to remove background items, only toggles (MacRumors, 2023; still the case per the 2025 Eclectic Light article). ([source](https://www.macrumors.com/2023/02/02/macos-background-items-added-notification-bug/))

**Core features (MVP)**
- Parse `sfltool dumpbtm` output (admin, via an authorized helper) into structured items
- Cross-reference with ~/Library/LaunchAgents, /Library/LaunchAgents and /Library/LaunchDaemons plists
- Code-signature check (SecStaticCode) showing Team ID, notarized or not, Apple or third party
- Orphan detection: the item's program or owning app no longer exists
- Safe remove: move the plist to a quarantine folder, with undo

**Stretch features**
- On-device 'What is this?' explanation via Apple's Foundation Models framework
- Watch for new items and notify with the real culprit, instead of the vague 'Background Items Added'
- Export a report to paste into a support forum
- Detection of ghost 'Allow in Menu Bar' entries

**Suggested stack:** Swift 6, SwiftUI, SMAppService + privileged helper (or AuthorizationServices), Security.framework, Swift Testing with captured dumpbtm fixtures

**Skills it shows:** launchd/BTM internals, Privilege separation and helper tools, Code-signing APIs, Parsing semi-structured CLI output, Security-conscious UX

**How to showcase it**
- Before and after screenshots: the System Settings toggle versus your detailed row
- Blog post: 'What macOS's Background Items really are'
- Demo video removing a leftover Google Keystone agent

**Pitfalls to avoid**
- Never delete Apple or system items; block anything signed by Apple
- Quarantine, don't delete, and always offer undo
- dumpbtm output changes between OS versions, so keep fixtures for 26 and 27
