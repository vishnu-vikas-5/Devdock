# Devdock for macOS

A menu bar app with three tabs:

- **Ports**: every process listening on a TCP port, refreshed every 2 seconds, with its project name, PID, working directory and uptime. Stop it, open it in the browser, copy its URL, or give it a stable name such as `http://api.localhost`.
- **Vault**: per-project `.env` profiles (dev, staging, prod, or your own), encrypted at rest. Switching a profile writes its values to the project's `.env`. Values stay masked until you reveal them with Touch ID or your password. The menu bar icon turns into a red shield when a linked project's `.env` is committed, staged or not in `.gitignore`.
- **Databases**: every local SQLite database in your project folders, grouped by folder. Open one to browse its tables and views, filter and sort rows, run read-only SQL, and edit, add or delete rows after Devdock backs up the file.

Requires macOS 13 Ventura or later.

## Build in Xcode

The Xcode project is generated from `project.yml` with [XcodeGen](https://github.com/yonaskolb/XcodeGen), so it never goes stale in git.

```sh
brew install xcodegen
cd app
xcodegen generate
open Devdock.xcodeproj
```

Then in Xcode:

1. Select the **Devdock** target, open **Signing & Capabilities** and choose your team (a free Apple ID team is fine for local use).
2. Press **Run** (⌘R). Xcode fetches SwiftNIO through Swift Package Manager the first time.
3. Devdock has no Dock icon. Look for the server icon in the menu bar.

To run the unit tests without the app: `cd app && swift test` (needs the Xcode command line tools and git).

### Releases

GitHub Actions builds the app on every change to `app/` (`.github/workflows/macos.yml`): it runs `swift test`, generates the project and builds a universal (Apple silicon and Intel) Release `Devdock.app`. Each run keeps the zipped app as a downloadable artifact.

To publish a release, push a version tag:

```sh
git tag v0.2.0
git push origin v0.2.0
```

Or, on github.com, open **Releases > Draft a new release**, type a new tag such as `v0.2.0`, leave the description empty and click **Publish release**.

The workflow then creates or fills in the GitHub Release with `Devdock-<version>-macOS.zip`, its SHA-256 checksum and a copy named `Devdock-macOS.zip` attached (the website's Download button links to `releases/latest/download/Devdock-macOS.zip`, so it always gets the newest build), using `.github/release-notes.md` as the notes. The version in the app's About box comes from the tag.

These builds are ad-hoc signed, not signed with a Developer ID or notarized, so macOS asks before the first launch (see the root README). To ship a notarized build instead, archive in Xcode with **Product > Archive**, then **Distribute App > Direct Distribution**, and attach that zip to the release.

### Project layout

| Path | What's in it |
| --- | --- |
| `Sources/DevdockCore` | lsof/ps parsing, project names, stopping processes, settings, the encrypted vault, dotenv parsing, git checks and the pre-commit hook, and the SQLite scanner, reader, writer and backups. No UI. |
| `Sources/DevdockProxy` | The SwiftNIO reverse proxy for `*.localhost`. |
| `DevdockApp` | SwiftUI app: `MenuBarExtra`, Ports, Vault and Databases tabs, the database window, Preferences, Keychain, Touch ID, launch at login. |
| `Tests/DevdockCoreTests` | Unit tests for the core and the proxy's host routing. |
| `project.yml` | XcodeGen spec: bundle ID, `LSUIElement`, entitlements, Info.plist keys. |

## Permissions and what Devdock touches

| What | Why |
| --- | --- |
| **No App Sandbox** | Devdock runs `/usr/sbin/lsof`, `/bin/ps` and `/usr/bin/git`, reads project folders and writes `.env` files. The sandbox forbids that, so Devdock is distributed outside the Mac App Store (signed with Developer ID). Hardened Runtime stays on. |
| **Keychain** | One item, `dev.devdock.vault` / `vault-key-v1`: the 256-bit vault key. It's readable only while the Mac is unlocked and never syncs to iCloud (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`). |
| **Touch ID / password** | `LocalAuthentication` with `.deviceOwnerAuthentication` before revealing or exporting values. Touch ID when available, otherwise your login password. One success is trusted for 60 seconds, and closing the menu ends that. |
| **Login item** | Uses `SMAppService.mainApp`. macOS may ask you to approve it in System Settings > General > Login Items. |
| **Loopback network listener** | The proxy listens on `127.0.0.1` and `::1` only, so it is not reachable from other machines and the macOS firewall doesn't prompt. |
| **Files and Folders** | The Databases tab reads the folders it searches. If one is inside Desktop, Documents, Downloads or iCloud Drive, macOS asks once whether Devdock may access it. SQLite comes from macOS (`libsqlite3`), so there's nothing extra to install. |
| **Other users' processes** | `lsof` run as you lists your own processes. Ports opened by root or other users (for example a Homebrew service run as root) may not appear, and Devdock can't stop them. |

Files:

```
~/Library/Application Support/Devdock/
    settings.json   preferences and port names (plain JSON, nothing secret)
    vault.json      projects, profiles and variable names; every value is AES-GCM encrypted
    Backups/        copies of databases made before the Databases tab edits them
```

Both files and every backup are written with owner-only permissions (0600); the folders are 0700.

## Ports

Devdock runs, every refresh (2 seconds by default, 1 to 30 in Preferences):

```sh
lsof +c 0 -iTCP -sTCP:LISTEN -n -P          # listening sockets
lsof -a -p <pids> -d cwd -Fpn                # working directory of each process (cached per PID)
ps -o pid=,etime= -p <pids>                  # uptime
```

`+c 0` is added to the specified command so long process names (like "Google Chrome Helper") aren't cut to 9 characters. IPv4 and IPv6 sockets of the same process and port are shown as one row.

**Default label.** The project name comes from the `name` in the nearest `package.json` (the working directory or up to 3 parent folders, stopping at your home folder), otherwise the folder's name.

**Stop.** After you confirm, Devdock sends `SIGTERM`, waits up to 3 seconds, then sends `SIGKILL` if the process is still alive.

**Open / Copy URL.** Uses `http://<name>.localhost` when the server is named and the proxy is running, otherwise `http://localhost:<port>`.

## The `.localhost` proxy

Name a server with the tag button (for example `api`) and open `http://api.localhost`.

### Why `.localhost` and not `.local`

- `.localhost` is reserved for loopback by [RFC 6761](https://www.rfc-editor.org/rfc/rfc6761#section-6.3). Chrome, Edge, Firefox and Arc resolve `anything.localhost` to `127.0.0.1` / `::1` by themselves, with no DNS server, `/etc/hosts` entry or setup.
- `.local` belongs to multicast DNS (Bonjour). Names there are looked up on the local network, which is slow, can collide with real devices, and fails on some networks and VPNs. Making `api.local` point at your own Mac would need an mDNS responder or `/etc/hosts` edits that need admin rights.
- Browsers treat `http://*.localhost` as a secure context (like `http://localhost`), so features such as service workers and `crypto.subtle` work without HTTPS. `.local` gets no such treatment.
- Each name is its own origin, so cookies and `localStorage` from `api.localhost` and `web.localhost` don't mix, unlike `localhost:3000` and `localhost:5173`, which share cookies.

### How it works

```
browser ──http://api.localhost──▶ 127.0.0.1:80 (Devdock proxy, SwiftNIO)
                                   │ reads the request head, Host: api.localhost
                                   │ looks up "api" in the route table
                                   ▼
                                 127.0.0.1:3001 (or ::1:3001)  your dev server
```

1. The browser resolves `api.localhost` to loopback and connects to the proxy's port (80 by default).
2. The proxy reads only the first request's headers, takes the name from the `Host` header (`api`; `admin.api.localhost` also routes to `api`) and finds its current port.
3. It connects to the dev server on `127.0.0.1`, falling back to `::1` (Node 17+ and Vite often listen on `::1` only), sends the buffered request, and from then on copies raw bytes in both directions with backpressure. Keep-alive, streaming, server-sent events and WebSocket upgrades (hot reload) pass through untouched.
4. `http://localhost` (no name) shows a page listing all names. An unknown name gets a 404 page; a named server that isn't running gets a 502 page.

**URLs stay stable when ports change.** A name is tied to the project folder of the process you named, not to the port. After every scan Devdock looks for a process running from that folder (or a subfolder) and points the name at its port. If the project has several listeners, the previous port wins, then the lowest. When nothing from that folder is running, the name keeps its last known port.

**Port 80.** Since macOS 10.14 (Mojave) normal apps may listen on ports below 1024, so Devdock needs no root or helper for port 80. If another program already uses port 80, the footer shows "Proxy error"; pick another port such as 8080 in Preferences and the URLs become `http://api.localhost:8080`.

**Host header.** The dev server sees `Host: api.localhost`. Vite 6 and later accept `.localhost` names by default. If a dev server rejects the host, allow it: for example `server.allowedHosts: ['.localhost']` in Vite 5 or `allowedHosts: 'all'` in webpack-dev-server.

## Databases

The Databases tab lists the SQLite databases in your projects, grouped by folder. **Open** (or a double-click) shows one in its own window.

### Where Devdock looks

- your Vault projects,
- the working folder of every listening server in the Ports tab (only inside your home folder, and never the home folder itself),
- any folder you add with the folder button in the tab or in **Preferences > Databases**.

A file counts when its extension is `.sqlite`, `.sqlite3`, `.db`, `.db3`, `.s3db`, `.sl3` or `.sqlitedb` **and** it starts with the SQLite header (`SQLite format 3`), so other `.db` files are skipped. The search doesn't enter `node_modules`, `.git`, `.venv`/`venv`, `build`, `dist`, `target`, `.next`, `DerivedData`, `Pods`, `vendor`, caches or `Library`, doesn't follow symlinks or open app bundles, and goes at most 8 folders deep with a cap of 100,000 entries per folder (a notice says when a folder hit the cap). It runs when you open the tab or press refresh, not on a timer. A **WAL** badge means the database uses write-ahead logging; Devdock reads it through SQLite, so changes still in the `-wal` file are included.

This works for Prisma's `dev.db`, Django's `db.sqlite3`, Rails' `storage/*.sqlite3`, Laravel's `database.sqlite`, Drizzle, Wrangler's local D1 state (`.wrangler/state`), and anything else in your projects that uses SQLite. App data under `~/Library` is skipped on purpose.

### Browsing

The window shows tables and views in a sidebar, and the rows of the selected one 100 at a time. Click a column header to sort (ascending, descending, off), type in the filter box and press Return to keep rows where any column contains the text, and click a cell to see its full value below the grid. Blobs show their size, never their bytes. The **SQL** tab runs one read-only statement at a time (`SELECT`, `EXPLAIN`, read-only `PRAGMA`s) and shows up to 1,000 rows. Statements that would write are refused before they run (`sqlite3_stmt_readonly`).

### Editing safely

A database always opens **read-only** (`SQLITE_OPEN_READONLY` plus `PRAGMA query_only`). To change data:

1. Press **Enable Editing…**. Devdock tells you if a process has the file open (`lsof`), for example your dev server, and asks you to confirm.
2. It copies the whole database to `~/Library/Application Support/Devdock/Backups/<name>-<path hash>-<time>.sqlite` with SQLite's online backup API, which includes changes still in a WAL file. The newest 5 copies of each database are kept. **Show Backup** reveals the copy in Finder.
3. It reopens the file read-write. Now you can double-click a cell (or use **Edit…** under the grid) to change it, set it to NULL, **Add Row…** (empty fields get the column's default) or tick rows and **Delete** them (after a confirmation).

Every change runs in its own `BEGIN IMMEDIATE` transaction and is committed only if it changed exactly the rows it targeted. If a row was changed or deleted by someone else since the page loaded, nothing is written and you're asked to reload. Rows are found by `rowid`, or by primary key for `WITHOUT ROWID` tables; views and tables with neither stay read-only, and generated columns can't be edited. Text typed into an `INTEGER`, `REAL` or `NUMERIC` column is stored as a number by SQLite's type affinity, as if you'd typed it in SQL. Devdock never creates a database file, opens schemas with `trusted_schema = OFF`, and waits up to 2 seconds for a lock before telling you the database is busy.

If a program keeps data in memory (some ORMs cache, and many apps hold a write lock while running), stop it before editing so it doesn't overwrite your changes.

**No data in logs.** Cell values live in a `SQLiteValue` type whose `description`, `debugDescription` and mirror show only the storage class (`<TEXT>`), and logs name the file and table only (the file and table names are marked private in `os.Logger`).

### Not covered yet

- Database **servers** (PostgreSQL, MySQL, Redis, MongoDB). They already show up in the Ports tab; a connection browser for them could come next, reusing the grid.
- Other embedded formats: DuckDB, LevelDB/RocksDB folders, Realm, encrypted SQLCipher files (they fail the header check and aren't listed).
- Editing blobs as bytes (you can replace a blob with text or NULL), and schema changes (adding columns or tables).

## Vault

- **Encryption.** Each value is sealed with AES-256-GCM (CryptoKit) under a random key kept in the Keychain. Variable names and project paths are stored in plain text so the UI can list them without decrypting.
- **Profiles.** Every linked project starts with dev, staging and prod; add or delete profiles from the `…` menu.
- **Switching** writes the profile to the project's `.env` (mode 0600) with a `# Managed by Devdock` header. If the existing `.env` wasn't written by Devdock, you're asked before it's replaced.
- **Import** reads a dotenv file into the current profile (`KEY=value`, `export KEY=value`, single and double quotes, multi-line double-quoted values, `#` comments). **Export** writes the current profile to a file you choose, after Touch ID.
- **Diff** compares two profiles by key: only in one, or different value. It never shows values.
- **No secrets in logs.** Plaintext values live in a `SecretValue` type whose `description`, `debugDescription`, mirror and `Codable` conformance are all redacted or refuse to encode, so a value can't reach a log, crash report or test failure message by accident. Logs (`os.Logger`, subsystem `dev.devdock.Devdock`) name actions, ports, keys and files only.

### Git safety

For each linked project Devdock checks, every 15 seconds:

| Check | Command |
| --- | --- |
| `.env` is committed | `git ls-files --error-unmatch -- .env` |
| `.env` is staged | `git diff --cached --name-only -- .env` |
| `.env` is not ignored | `git check-ignore -q --no-index -- .env` |

Any of these turns the menu bar icon into a red shield and shows a banner in the Vault tab with a fix: add `.env` to `.gitignore`, or (for a committed file) `git rm --cached .env` and rotate the secrets.

**Pre-commit hook.** "Install pre-commit hook" writes [`devdock-pre-commit.sh`](Sources/DevdockCore/Resources/devdock-pre-commit.sh) to the repository's hooks folder (it honours `core.hooksPath`, so it works with Husky). An existing hook is kept as `pre-commit.devdock-chained` and runs first. The hook blocks a commit that:

- adds or changes a `.env` / `.env.*` file (`.env.example`, `.env.sample`, `.env.template` and `.env.dist` are allowed), or
- adds a line that looks like a secret: AWS access key IDs and secret keys, private key blocks, GitHub, Slack, Stripe live, Google API and OpenAI/Anthropic-style keys, or `api_key` / `secret` / `token` / `password` assigned a quoted literal of 16+ characters.

It prints the file and line number of each finding, never the value. Add `devdock:allow` to a line to let it through, or skip the hook once with `git commit --no-verify`.
