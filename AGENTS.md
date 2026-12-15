> Working contract of the `rewindbox-ultimate` branch. State of the work:
> [DEVELOPMENT_PROGRESS.md](DEVELOPMENT_PROGRESS.md). The original project's
> instructions are kept in [docs/ultimate/ORIGINAL_AGENTS.md](docs/ultimate/ORIGINAL_AGENTS.md).
>
> Added after the plan: a backlog manager based on an open-source project.
>
> Two rules learned from the audit:
>
> 1. Never raise `_databaseVersion` in `sqlite_service.dart`. The original app
>    drops every table when it opens a database with a higher version, so a
>    rollback would erase the library. New data goes to `ultimate.sqlite`.
> 2. Only Dart code and assets may change. Both live in `App.framework`, which
>    the build swaps into the published IPA. A new native plugin breaks that.

RewindBox Ultimate — Development Plan

Project information

* Repository: https://github.com/TarbleFR/RewindBox
* Base version: 0.0.11
* Build: 721
* Source commit: cfb5642 (verify before proceeding)
* Original bundle identifier: com.neogamelab.neostation
* Framework: Flutter
* Development environment: Windows PC
* Sideloading method: iLoader
* Target platform: iOS
* Build environment: GitHub Actions macOS runner

The objective is to expand RewindBox into a universal gaming frontend supporting emulated games, native iOS games and streamed PC games while preserving its existing visual identity and controller navigation.

Phase 0 — Data protection

* Audit the existing architecture, database, storage and navigation.
* Create a separate development branch.
* Preserve all imported games, saves, save states, artwork, playtime, achievements, favorites, BIOS files, skins and settings.
* Use non-destructive database migrations and additive storage.
* Implement library metadata backup and restoration.
* Preserve the effective application identity and compatible signing configuration for the final upgrade.
* Never require uninstalling the original RewindBox installation.
* Save this plan as AGENTS.md.
* Maintain a DEVELOPMENT_PROGRESS.md file.

Phase 1 — Dedicated iOS console

Create a new console/platform named iOS within the existing console selection interface.

Treat iOS as a first-class platform, equivalent to PlayStation 2, PlayStation 3, Nintendo Switch and other existing consoles.

Do not categorize native iOS games under their original consoles.

All independently installed native iOS games should appear under iOS, including:

* Official iOS games.
* Native PC ports.
* Xbox 360 recompilations.
* Nintendo Switch ports.
* Native ports from other consoles.
* Sideloaded native iOS games.

Platform integration

* Dedicated iOS platform icon and artwork.
* Dedicated iOS game library.
* Support existing themes and skins.
* Support existing game sorting and filtering.
* Support favorites and custom collections.
* Display game counts and accumulated playtime.
* Match existing console selection behavior.
* Do not require an emulator, BIOS or JIT.

Adding native games

Implement an Add iOS Game option supporting:

* Game title.
* Cover artwork.
* Background artwork.
* Description.
* Release year.
* Developer.
* Original platform as optional metadata only.
* Bundle identifier as optional metadata.
* Custom URL scheme.
* Apple Shortcuts launch method.
* Favorites.
* Estimated or manually recorded playtime.

Allow users to edit and remove entries without uninstalling the actual games.

Support future native games without requiring another RewindBox rebuild.

Initial test game

* Title: Need for Speed: Most Wanted (2005)
* RewindBox platform: iOS
* Original platform metadata: Xbox 360
* Execution method: Native iOS recompilation
* Bundle ID: com.bep1s.nfsmwios
* Launch URL: shortcuts://run-shortcut?name=NFSMW

Do not modify the NFS IPA.

Phase 2 — Steam Link game streaming

I currently use Steam Link for streaming games from my Windows PC to my iPhone.

Prioritize Steam Link rather than replacing it with Moonlight.

Create a dedicated PC / Steam platform in the console selection interface.

Required features

* Manually add streamed PC games.
* Support Steam App IDs and non-Steam games where possible.
* Custom cover artwork and backgrounds.
* Game descriptions and metadata.
* Favorites and custom collections.
* Streaming launch indicator.
* Configurable launch URLs and Apple Shortcuts.
* Launch the installed Steam Link application.
* Investigate supported direct game-launching deep links.
* Preserve existing Steam Link pairing and streaming settings.
* Provide a fallback when direct game launching is unavailable.
* Support estimated or manually recorded playtime.
* Investigate optional Steam library importing through supported APIs without storing account passwords.

Design a modular streaming-provider architecture so Moonlight and other providers can be added later.

Do not build a replacement streaming engine.

Do not claim direct game launching works until verified on iOS.

Phase 3 — Console boot animations

Implement optional console startup animations before launching games.

Support all applicable existing consoles and the new iOS and PC platforms.

For iOS, allow a custom Apple-inspired or user-supplied startup animation.

Use user-supplied or appropriately licensed media assets.

Settings

* Global boot animations ON/OFF.
* Per-console boot animations ON/OFF.
* Optional per-game override.
* Boot animation audio ON/OFF.
* Adjustable volume.
* Skip animation using controller or touchscreen.
* Import custom animations.
* Preview animations in settings.

Animations should work before launching emulated, native iOS and streamed games.

Avoid duplicate startup animations when emulators already display them.

Release audio and video resources before launching games.

Missing or invalid media must never prevent games from launching.

Preserve normal launch behavior when disabled.

Phase 4 — Custom game collections

Implement custom collections independent of console playlists.

Users should be able to:

* Create, rename and delete collections.
* Add or remove games.
* Reorder collections.
* Select custom collection artwork.
* Sort games within collections.
* Pin favorite collections.
* Add the same game to multiple collections.

Collections must support games from any platform and launch method.

Deleting a collection must not delete its games.

Use references to existing game records rather than duplicating ROMs or metadata.

Add a dedicated Collections page accessible using L1/R1 navigation.

Example collections:

* Devil May Cry
* Resident Evil
* Racing Games
* Fighting Games
* Currently Playing
* Completed Games
* Favorites Across Platforms

Phase 5 — Gaming statistics dashboard

Add a dedicated Statistics page as one of the top-level L1/R1 navigation menus.

Do not replace existing menus.

Overview statistics

* Lifetime playtime.
* Total games in library.
* Total games played.
* Total gameplay sessions.
* Most-played game.
* Most-played console.
* Average session duration.
* Current gaming streak.
* Longest gaming streak.

Time-based statistics

Provide selectable periods:

* Today.
* Last 7 days.
* Last 30 days.
* This year.
* All time.

Include daily, weekly and monthly gameplay activity charts.

Game statistics

* Top 10 most-played games.
* Per-game lifetime playtime.
* Number of launches.
* Last played date.
* First played date, when available.
* Longest gameplay session.

Platform statistics

Show playtime and game counts for each individual platform, including iOS and PC / Steam.

Also distinguish between:

* Emulated games.
* Native iOS games.
* Streamed games.

Annual gaming recap

Implement an optional annual gaming recap inspired by Steam Replay.

Include favorite games, favorite platforms, total hours played, milestones and monthly activity.

Accuracy requirements

Preserve existing lifetime playtime statistics.

Do not fabricate historical session data.

Begin recording new session history after installing the update.

Accurately track embedded emulator gameplay where supported.

Native and streamed games may require estimated durations, manual confirmation or external integrations.

Clearly distinguish estimated and verified playtime.

Prevent double-counting and avoid counting unrelated background activity.

Phase 6 — Interface and controller navigation

Maintain the original RewindBox design language.

Requirements:

* L1/R1 top-level menu navigation.
* D-pad and analog stick navigation.
* Cross/A to select.
* Circle/B to return.
* Touchscreen support.
* Restore controller focus when returning from games.
* Existing theme and skin compatibility.
* Smooth animations.
* Responsive scrolling.
* Portrait and landscape compatibility where already supported.

The iOS and PC platforms must appear in the standard console selection interface.

Collections and Statistics must be dedicated top-level L1/R1 pages.

Do not unnecessarily redesign existing menus.

Phase 7 — Testing and compilation

After every phase:

* Run relevant Flutter tests.
* Run static analysis.
* Verify existing game launching functionality.
* Verify library data persistence.
* Verify controller navigation.
* Test missing files and failed launches.
* Document known limitations.
* Commit each phase separately for easy rollback.

Configure GitHub Actions with a compatible macOS runner to compile an IPA suitable for signing and installation through iLoader.

Verify all Flutter, Xcode and native dependency requirements.

First create a separate test installation with an isolated application identity.

After testing, prepare an in-place upgrade with the original compatible application identity.

Never automatically delete or replace my current installation.

Final deliverables

* Modified RewindBox source code.
* Compiled IPA, if the build environment permits.
* GitHub Actions build workflow.
* Installation instructions.
* Backup and restoration instructions.
* Feature documentation.
* Migration and regression test results.
* Known limitations.
* Rollback instructions.
* Development progress log.

Development rules

Implement features sequentially.

Reuse existing components and services.

Do not remove existing functionality.

Do not reset user data.

Do not introduce unnecessary dependencies.

Do not fabricate successful builds or device testing.

Investigate technical limitations before implementing workarounds.

Begin by auditing the repository and creating an implementation checklist. Then proceed through each development phase.
