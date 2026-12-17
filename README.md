# Devdock

**Every port. Every secret. One menu bar.**

Website: https://devdock-sage.vercel.app

Devdock is a macOS menu bar app for developers:

- **Ports**: every process listening on a TCP port, with its project, PID, working directory and uptime. Kill it, open it, copy its URL, or give it a stable name like `http://api.localhost`.
- **Vault**: encrypted `.env` profiles (dev, staging, prod) per project, with Touch ID to reveal values and git safety checks that keep secrets out of commits.
- **Databases**: every local SQLite database in your projects, grouped by folder. Browse tables, run read-only SQL, and edit rows after an automatic backup.

## Install

1. [Download Devdock-macOS.zip](https://github.com/vishnu-vikas-5/devdock/releases/latest/download/Devdock-macOS.zip) (always the newest version; release notes are on the [releases page](https://github.com/vishnu-vikas-5/devdock/releases/latest)), unzip it and drag **Devdock.app** to Applications.
2. Open it once. The build isn't notarized by Apple yet, so macOS stops the first launch:
   - **macOS 15 Sequoia or later:** close the message, go to **System Settings > Privacy & Security** and click **Open Anyway**.
   - **macOS 13 Ventura or 14 Sonoma:** right-click **Devdock.app** in Finder, choose **Open**, then click **Open**.
3. Devdock has no Dock icon. Look for it in the menu bar.

Requires macOS 13 Ventura or later, on Apple silicon or Intel. To build it yourself, see [`app/README.md`](app/README.md).

## Repository

| Folder | What it is |
| --- | --- |
| [`app/`](app/) | The macOS app (Swift, SwiftUI, SwiftNIO). See [`app/README.md`](app/README.md) for build steps. |
| [`web/`](web/) | The landing page (static HTML, deployed on Vercel with root directory `web`). |

Secrets and database contents never leave your Mac.
