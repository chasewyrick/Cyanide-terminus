# Cyanide 2.1.0

Adds a Sileo/Cydia-style package manager on top of the existing DarkSword and Terminus tweak paths. The exploit backends are unchanged.

## New

- **Package Manager:** open it from **Home → Sileo / Cydia Manager** or **Sources → Sileo / Cydia Manager**. It has four tabs: Packages, Sources, Installed and IPAs.
- **Cydia/Sileo repositories:** add HTTPS flat APT repositories (`Release` + `Packages.xz`, `Packages.gz`, `Packages.bz2`, `Packages.zst` or plain `Packages`), refresh them, browse and search their packages, and remove them with a swipe. Eight popular repositories are offered as one-tap suggestions.
- **Package pages:** name, version, author, maintainer, section, architecture, download and unpacked size, full description, dependencies, depiction/homepage/repository links, and the list of files a package unpacked.
- **Installing .deb packages:** downloads over HTTPS into `Documents/Cyanide/Manager/Debs`, verifies the repository's SHA-256/SHA-1/MD5 checksum, reads the package's `control` metadata and unpacks `data.tar` (gz, xz, lzma, bz2, zst or plain) into Cyanide's own package store under Application Support. Installed packages can be updated, reinstalled or uninstalled.
- **Local .deb import:** Installed → **Import .deb** copies a package from Files into Cyanide, shows its control metadata and installs it into the package store.
- **IPA library:** import an IPA from Files, download one from a direct HTTPS link, or drop files into `Documents/Cyanide/Manager/IPAs` through the Files app. Cyanide reads the app name, bundle ID, version, build, minimum iOS version and icon straight from the IPA. **Install IPA…** opens the share sheet so AltStore, SideStore, ESign, Feather, TrollStore or another signing/installation app can install it.
- **iOS 27.0.1 devices:** the manager works on every iOS version Cyanide supports and does not change the Terminus profile list (including `iPhone19,2` / iPhone 18 Pro Max on `24A446`, `iPhone18,2` and the A13 rows) or the DarkSword path for iOS 17.0–18.7.1 and 26.0–26.0.1.

## Notes

- **Third-party jailbreak tweaks:** stock iOS does not allow an app to load arbitrary tweak dylibs into SpringBoard. Packages are downloaded, verified and unpacked into Cyanide's package store; they are not injected into SpringBoard. Cyanide's built-in tweaks and JavaScript repository tweaks continue to run from the Packages and Sources tabs, and the DarkSword/Terminus exploit paths are unchanged.
- **IPA installation:** iOS does not let a sandboxed app install an IPA by itself. The IPA library stores and inspects IPAs and hands them to a signing or installation app through the share sheet.
- **Dependencies:** dependency names from the package metadata are displayed but are not resolved or installed automatically.
- **HTTPS only:** repositories, package downloads and IPA downloads must use HTTPS.
