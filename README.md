# Devdock

**Every port. Every secret. One menu bar.**

Website: https://devdock-sage.vercel.app

Devdock is a macOS menu bar app for developers:

- **Ports**: every process listening on a TCP port, with its project, PID, working directory and uptime. Kill it, open it, copy its URL, or give it a stable name like `http://api.localhost`.
- **Vault**: encrypted `.env` profiles (dev, staging, prod) per project, with Touch ID to reveal values and git safety checks that keep secrets out of commits.
- **Databases**: every local SQLite database in your projects, grouped by folder. Browse tables, run read-only SQL, and edit rows after an automatic backup.

| Folder | What it is |
| --- | --- |
| [`app/`](app/) | The macOS app (Swift, SwiftUI, SwiftNIO). See [`app/README.md`](app/README.md) for build steps. |
| [`web/`](web/) | The landing page (static HTML, deployed on Vercel with root directory `web`). |

Secrets and database contents never leave your Mac.
