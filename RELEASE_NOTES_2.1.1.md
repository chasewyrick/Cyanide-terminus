# Cyanide 2.1.1

Makes the package manager and repository data JSON-driven and adds Wyrick's Repo as a built-in source.

## New

- **Bundled JSON source list:** the Sileo/Cydia manager now reads its suggested repositories from `Cyanide/manager/manager-sources.json`, which is bundled into the app. Wyrick's Repo (`https://wyrickrepo.com`) is listed first, followed by Havoc, Chariz, Packix, Dynastic, Julio Verne, ichitaso, AnthoPak, Sileo Repo and ElleKit. Edit the JSON to add, remove or reorder suggestions; a built-in fallback list is used if the file is missing or invalid.
- **Wyrick's Repo Cyanide feed:** Cyanide seeds `https://wyrickrepo.com/cyanide-repotweaks.json` as a RepoTweaks source alongside the existing MinePlayer16 default. Removing it from Sources is remembered and it is not re-added. The feed is hosted in the GitHub Pages repo (`chasewyrick.github.io`) and currently offers the read-only **SpringBoard Inspector** diagnostic tweak.
- **SpringBoard Inspector (RepoTweak):** logs which SpringBoard classes, RemoteCall helpers, window count and processor count are reachable on the device. It performs no writes and no hooks.

## Notes

- Everything from 2.1.0 is unchanged: Cydia/Sileo repository browsing, `.deb` download/verify/unpack into Cyanide's own package store, local `.deb` import, uninstall and install-file listing, and the IPA library with share-sheet handoff.
- Stock iOS 27 still cannot load third-party jailbreak tweak dylibs into SpringBoard; the manager unpacks `.deb` packages into Cyanide's package store, and Cyanide's own built-in and JavaScript tweaks remain the ones that apply through the existing DarkSword / Terminus paths.
