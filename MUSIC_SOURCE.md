# YTKACE Music SideStore source

Add in SideStore: Sources -> + -> 
https://raw.githubusercontent.com/Joshua-Ai/ytkace-enhanced/main/store.json

## Future update process
1. Make changes on `music-downloads`, push, dispatch `build-ipa.yml` (iOS 17+ base).
2. Note the successful build run id.
3. Dispatch `release-music.yml` with that run_id, a new tag (v1.18.0, v1.19.0, ... — plain semver tags so GitHub orders releases correctly; do not use music-v prefix), and
   `build_version` set to a NEW incrementing value (e.g. 21.51.5, then 21.51.6, ...).
   The workflow stamps that value into BOTH CFBundleShortVersionString and CFBundleVersion in the
   main app AND every PlugIns/*.appex, and asserts all match. This is required: SideStore does
   NOT offer an update for a buildVersion-only bump when `version` stays the same (it shows OPEN),
   and iOS rejects app/extension version mismatches.
4. Update `store.json` on `main` (and `music-downloads`): new downloadURL, exact IPA size in bytes,
   date, localizedDescription (see What's New rule below), and BOTH `version` and `buildVersion`
   set to the same stamped value. Future bumps MUST increase `version` (not only buildVersion),
   even on the same YouTube base — otherwise SideStore shows OPEN with no update button.
5. Joshua refreshes the source in SideStore and updates in place (downloads/data kept).

## What's New rule (Joshua, 2026-12-26)
Each version entry's `localizedDescription` in `store.json` is SideStore's "What's New" for
THAT update only. It must list only the changes introduced in that specific version — never a
cumulative feature list, and never a trailing "Plus <older features>" sentence.
- Good: "Music Downloads v1.7: <only what changed in v1.7>."
- Bad: "Music Downloads v1.7: <new thing>. Plus synced lyrics, album covers, Arrange A-Z."
The app-level `localizedDescription` (outside `versions[]`) is the general app description and
may summarise the music features overall; the per-version one may not.
Pass the same per-update text as the `whats_new` input when dispatching `release-music.yml`, so
the GitHub Release notes match SideStore's What's New. This applies to every future release,
including upstream YTKACE merges (list only what that upstream update + any fixes changed).

Format (Joshua, 2026-12-27): beautify What's New with grouped headings and bullets in plain English — no commit hashes, no jargon. Shape:
```
Music version vX.Y

New
• <plain-English change>

Fixes
• <plain-English fix>
```
Only include sections that apply (New / Fixes / Improvements), only this update's changes.
- SideStore screenshots are the 4 `-v7.png` files in `screenshots/enhanced/` (music-downloads, synced-lyrics, settings, playlist-tools; romanised-lyrics removed, first pic bottom tab bar cropped). Preserve `screenshots`/`screenshotURLs` v5 fields when updating the version entry.

Screenshot order: v7 enhanced first (music-downloads, mini-player, synced-lyrics, playlist-tools, settings), then official YTKACE `-v8` cards for unchanged areas (official-video-download, official-video-player, official-shorts, official-sponsorblock, official-player-settings, official-tabs; no profile picture). Preserve screenshots/screenshotURLs on releases.
