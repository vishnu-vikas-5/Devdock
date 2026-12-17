Devdock for macOS 13 Ventura or later, for both Apple silicon and Intel Macs.

## Install

1. Download **Devdock-…-macOS.zip** below and double-click it to unzip.
2. Drag **Devdock.app** into your Applications folder.
3. Open it once as described below. Devdock has no Dock icon; look for it in the menu bar.

## Opening it the first time

This build isn't signed with an Apple Developer ID or notarized yet, so macOS blocks the first launch with a message that it can't verify the app.

- **macOS 15 Sequoia and later:** open Devdock once and close the message. Then go to **System Settings > Privacy & Security**, scroll down to the line about Devdock and click **Open Anyway**, then confirm with your password or Touch ID.
- **macOS 13 Ventura and 14 Sonoma:** in Finder, right-click (or Control-click) **Devdock.app**, choose **Open**, then click **Open** in the dialog.

You only need to do this once. If you prefer the Terminal, this does the same thing:

```sh
xattr -dr com.apple.quarantine /Applications/Devdock.app
```

Because the build is ad-hoc signed, macOS may ask again for Keychain access to the vault key after you install a newer version. Choose **Always Allow**.

Secrets and database contents never leave your Mac. Each file below has a matching `.sha256` checksum.
