# YTKACE Music SideStore source

Add in SideStore: Sources -> + -> 
https://raw.githubusercontent.com/Joshua-Ai/ytkace/main/store.json

## Future update process
1. Make changes on `music-downloads`, push, dispatch `build-ipa.yml` (iOS 17+ base).
2. Note the successful build run id.
3. Dispatch `release-music.yml` with that run_id and a new tag (music-v1.1, music-v1.2, ...).
4. Update `store.json` on `main` (and `music-downloads`): new downloadURL, exact IPA size in bytes,
   date, version/buildVersion from the IPA Info.plist (CFBundleShortVersionString/CFBundleVersion),
   and localizedDescription. SideStore only offers an update when version/buildVersion increases,
   so a rebuild on the same YouTube base may need the base bumped or reinstall from the source.
5. Joshua refreshes the source in SideStore and updates in place (downloads/data kept).
