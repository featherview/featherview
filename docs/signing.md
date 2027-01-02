# Signing, notarization and the App Store upload

Release builds are signed with the certificate named by `SIGN` in `Resources/Editions/<edition>.conf`. While it is `-`,
everything works as without an Apple account. Debug builds are never signed with a certificate.

## The download: Developer ID

Once, by the maintainer:

1. Xcode › Settings › Accounts: add the Apple Account, then Manage Certificates… › + › **Developer ID Application**.
   Back up the certificate with its key (Keychain Access › Export).
2. On account.apple.com › Sign-In and Security, make an app-specific password for the notarization, then run in Terminal
   (it asks for the Apple Account, the password and the team ID, and keeps them in the Keychain):
   `xcrun notarytool store-credentials featherview`

Then, in the repo:

3. `Resources/Editions/direct.conf`: `SIGN="Developer ID Application"`. From here on `make release` signs, notarizes and
   staples the app and the disk image, and stops before writing anything when the certificate or the access is missing.
4. Before the first signed release, on screen:
   - `scripts/dmg.sh`, then open the disk image with its download mark (`xattr -w com.apple.quarantine "0081;0;Safari;" …`):
     the app opens after macOS's usual question about downloaded apps
   - update from the last unsigned version; the settings are kept, macOS asks for Photos once more and never again
   - Photos library, Finder thumbnails, Quick Look, Trash, batch into another folder
     (after an update from an unsigned version no "differs from previously used versions" question; a debug build is
     ad-hoc signed and does get it once a signed version's extensions have run on the same Mac)
   - launch time and next/previous against the budgets in AGENTS.md

The signed release stays below 1.0 (`make release VERSION=0.x.0`).

## The App Store edition

1. developer.apple.com › Identifiers: `net.mynetx.featherview-store`, and one each for its `.thumbnails` and `.previews`.
2. Xcode › Manage Certificates…: **Apple Distribution** and **Mac Installer Distribution**.
3. developer.apple.com › Profiles: **Mac App Store Connect** for `net.mynetx.featherview-store` with the Apple
   Distribution certificate, saved as `Resources/Editions/store.provisionprofile` (never committed; valid until the
   certificate expires). The store doesn't need it, TestFlight does.
4. `Resources/Editions/store.conf`: `SIGN="Apple Distribution"`, then `scripts/store.sh`: it leaves a `.pkg` in
   `build/store`, to send with Apple's Transporter app. A build number (`CFBundleVersion`) can be uploaded only once.
5. App Store Connect: agreements, tax and bank, trader details, price, texts, screenshots, privacy
   (<https://featherview.mynetx.net/privacy.html>, "Data Not Collected").

`xcrun altool --validate-app <pkg> -t macos -u <Apple ID> -p @env:ASC_PW` has Apple check a package without using up
its build number; `--upload-package` instead of `--validate-app` uploads it without Transporter.
