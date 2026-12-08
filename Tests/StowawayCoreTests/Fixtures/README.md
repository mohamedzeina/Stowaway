# Test fixtures

**`dumpbtm-27.2.txt`** is `sfltool dumpbtm` output in the exact format macOS 27.2 prints, but **made up**: every app, developer, Team ID and UUID is fictional, so no one's real list of installed software ends up in this public repo. It covers every record type, disposition and field seen on a real Mac in December 2026:

- three user groups (`-2`, `0`, `501`) with their header lines
- developer records with one and several `Embedded Item Identifiers`
- every type: app, developer, login item, agent, legacy agent, legacy daemon, spotlight, quicklook, background app refresh
- every disposition seen, including `disallowed` and `not notified`
- `(null)` values, absolute and app-relative URLs, flags `legacy` and `sandboxed`
- an orphan (`OldMeet Updater`), whose app no longer exists

When macOS changes the format, add a new fixture named after the version (`dumpbtm-28.0.txt`) the same way: copy the structure from a real dump, replace the contents.

**`launchctl-print-gui-27.2.txt`** and **`launchctl-print-system-27.2.txt`** are `launchctl print gui/501` and `launchctl print system` output (SW-24) in the format macOS 27.2 prints, cut down and **made up** to match the jobs in `dumpbtm-27.2.txt`: running and idle services, a last exit status, a running app (`application.<bundle id>.…`), the nested blocks the parser has to skip, and `disabled services` overrides, including a value it doesn't know.
