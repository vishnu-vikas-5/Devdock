# Devdock for macOS

A menu bar app with two tabs:

- **Ports**: every process listening on a TCP port, refreshed every 2 seconds, with its project name, PID, working directory and uptime. Stop it, open it in the browser, copy its URL, or give it a stable name such as `http://api.localhost`.
- **Vault**: per-project `.env` profiles (dev, staging, prod, or your own), encrypted at rest. Switching a profile writes its values to the project's `.env`. Values stay masked until you reveal them with Touch ID or your password. The menu bar icon turns into a red shield when a linked project's `.env` is committed, staged or not in `.gitignore`.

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

To make a release build for GitHub Releases: **Product > Archive**, then **Distribute App > Direct Distribution** (Developer ID, notarized), and attach the zipped `Devdock.app` to a release.

### Project layout

| Path | What's in it |
| --- | --- |
| `Sources/DevdockCore` | lsof/ps parsing, project names, stopping processes, settings, the encrypted vault, dotenv parsing, git checks and the pre-commit hook. No UI. |
| `Sources/DevdockProxy` | The SwiftNIO reverse proxy for `*.localhost`. |
| `DevdockApp` | SwiftUI app: `MenuBarExtra`, Ports and Vault tabs, Preferences, Keychain, Touch ID, launch at login. |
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
| **Other users' processes** | `lsof` run as you lists your own processes. Ports opened by root or other users (for example a Homebrew service run as root) may not appear, and Devdock can't stop them. |

Files:

```
~/Library/Application Support/Devdock/
    settings.json   preferences and port names (plain JSON, nothing secret)
    vault.json      projects, profiles and variable names; every value is AES-GCM encrypted
```

Both files are written with owner-only permissions (0600).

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
