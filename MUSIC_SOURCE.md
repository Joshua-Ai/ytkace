# YTKACE Music SideStore source

Add in SideStore: Sources -> + -> 
https://raw.githubusercontent.com/Joshua-Ai/ytkace/main/store.json

## Future update process
1. Make changes on `music-downloads`, push, dispatch `build-ipa.yml` (iOS 17+ base).
2. Note the successful build run id.
3. Dispatch `release-music.yml` with that run_id, a new tag (music-v1.1, music-v1.2, ...), and
   `build_version` set to a NEW incrementing value (e.g. 21.51.5, then 21.51.6, ...).
   The workflow stamps that value into BOTH CFBundleShortVersionString and CFBundleVersion in the
   main app AND every PlugIns/*.appex, and asserts all match. This is required: SideStore does
   NOT offer an update for a buildVersion-only bump when `version` stays the same (it shows OPEN),
   and iOS rejects app/extension version mismatches.
4. Update `store.json` on `main` (and `music-downloads`): new downloadURL, exact IPA size in bytes,
   date, localizedDescription, and BOTH `version` and `buildVersion` set to the same stamped
   value. Future bumps MUST increase `version` (not only buildVersion), even on the same
   YouTube base — otherwise SideStore shows OPEN with no update button.
5. Joshua refreshes the source in SideStore and updates in place (downloads/data kept).
