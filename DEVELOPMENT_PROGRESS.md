# RewindBox Ultimate: progress

Last update: 15 December 2026.

**Not run on a device yet.** The Dart code passes `flutter analyze` without
errors and the new tests pass on GitHub Actions. The original suite fails 25 tests
on the untouched sources and 29 on this branch. The four new ones are layout checks
affected by the three extra tabs: the header takes two rows on an iPad with very
large text, the Glacier tab strip sits about 4 pixels off centre, and a test draws
the strip without the scaling that the real header applies.

## Audit

| Finding | Consequence |
| --- | --- |
| `cfb5642` is not in the public repository. The README maps it to tag `0.0.11` (`2eff04d`). | The branch starts at `0.0.11`. |
| Build 721 compiled an older version of 78 files than the tag contains (`build-utils/delivery/721.json`). | The first commit restores them. 536 assets of the shipped IPA then match the branch exactly. |
| `SqliteService._onDowngrade` drops every table. | No schema change. New data is in `ultimate.sqlite`. |
| The official build needs the maintainer's private engine archives. | Only `App.framework` is compiled and placed in the published IPA. |
| The app has 7 helper extensions, so 8 App IDs. Free Apple accounts allow 10 per week. | `test-lite` build without helpers. |
| The NFS IPA registers no URL scheme. | It can only be opened through an Apple Shortcut. |
| Valve documents no link that starts a game in Steam Link on iOS. | A helper on the PC starts the game, then the app is opened. Without it the game is chosen there. |

## Phases

| Phase | Code | Verified |
| --- | --- | --- |
| 0 Data protection | Separate database, snapshot before first use, backup and merge-only restore | SQL run on SQLite |
| 1 iOS platform | Platform, editor, artwork, shortcut and URL launch, playtime question, NFS entry | Shortcut address and storage tested |
| 2 PC / Steam | Same, plus provider interface, Steam store details, library import | Compiles; launch rules tested where they apply |
| 3 Boot animations | Global, platform, game, sound, volume, skip, import, preview | Compiles; launch rules tested where they apply |
| 4 Collections | Create, rename, delete, pin, order, artwork, sort, multiple membership | SQL run on SQLite |
| 5 Statistics | Figures, periods, charts, platforms, kinds, yearly recap | Rules tested |
| Backlog (added) | Status, rating, notes, dates, wishlist, random pick | Rules tested |
| 6 Interface | Three L1/R1 tabs, L3 game menu, controller focus, Glacier glyphs | Compiles; launch rules tested where they apply |
| 7 Build | Workflow, IPA assembly with engine check | IPA assembly run on the real 0.0.11 IPA |

## What was checked here

- `python3 test/ultimate/schema_test.py`: 8 tests pass. They run the SQL found
  in the Dart sources, including the original app's table definitions.
- `graft_ipa.py` on the published IPA in all three modes: about 5000 entries
  kept with identical checksums. A framework for another Flutter engine and a
  different base IPA are both refused.
- Delimiters and imports of every new Dart file, with a script. This is not a
  compiler: type errors are still possible.

## Known limitations

- New texts are in English only; the original app has twelve languages.
- Scraping through ScreenScraper needs developer credentials at build time.
  Those of the original project are private. Without your own, scraping does not
  work in this build (existing artwork and texts stay).
- `steamlink://` is the address of Remote Play invitations: on the iPhone it
  opened Steam Link with an invitation error, so it is no longer used. RewindBox
  now opens the app by its identifier, through a private iOS call that is
  unverified on a device. If iOS refuses, the shortcut "Steam Link" is used.
- Automatic time in other apps is the time away from RewindBox. After 12 hours
  (4 if iOS closed RewindBox meanwhile) the time is asked instead.
- iOS reports success when Shortcuts opens, even if the shortcut does not exist.
- The iOS tile has a logo but no Glacier illustration. A custom background can be
  set in the platform settings.
- Playtime of emulators in other apps (RetroArch) is time away, so an estimate.
- The original test suite contains checks tied to the original delivery process.
  Some are expected to fail on this branch; the workflow reports them without
  blocking.

## To verify on the iPhone

1. `test-lite`: the three tabs, controller focus, adding a game, NFS launch and
   return, automatic playtime, also after iOS closed RewindBox.
2. PC helper: does Steam Link show the game already running on the PC?
2. Steam Link and NFS: do they open directly, or through the shortcut?
3. Boot animation before an emulated game, with sound, then skipped.
4. Backup, then restore into the test installation.
5. `upgrade` over the real installation only after the points above.
