# Build and install

## 1. Put the branch on your GitHub account (Windows)

Install [Git for Windows](https://git-scm.com/download/win), then:

1. Open https://github.com/TarbleFR/RewindBox and choose **Fork**.
2. In PowerShell, in the folder that contains `RewindBox-Ultimate.bundle`
   (replace `YOUR_NAME`):

```powershell
git clone --branch 0.0.11 --single-branch https://github.com/TarbleFR/RewindBox.git
cd RewindBox
git fetch ..\RewindBox-Ultimate.bundle rewindbox-ultimate:rewindbox-ultimate
git push https://github.com/YOUR_NAME/RewindBox.git rewindbox-ultimate
```

3. On your fork, open **Actions** and enable workflows.
4. Open **Settings › General › Default branch** and choose `rewindbox-ultimate`.
   GitHub shows the **Run workflow** button only for the default branch.
5. **Actions › RewindBox Ultimate › Run workflow**, mode `test-lite`.

Optional, for scraping: add your own ScreenScraper developer credentials as the
repository secrets `SCREENSCRAPER_DEV_ID` and `SCREENSCRAPER_DEV_PASSWORD`.

## 2. Modes

| Mode | Identity | Use |
| --- | --- | --- |
| `test-lite` | `com.rewindbox.ultimate.test` | Next to RewindBox. One App ID. No PS2, PS3, Switch, GameCube or Wii. |
| `test` | `com.rewindbox.ultimate.test` | Same with every engine. Eight App IDs: needs a paid developer account, or a week without other installs. |
| `upgrade` | `com.neogamelab.neostation` | Updates the real installation in place. |

Download the artifact at the bottom of the finished run and unzip it.

## 3. Test installation

Install `RewindBox-Ultimate-test-lite.ipa` with iLoader. It appears as "RewindBox
Test", with its own empty library. The real installation is not touched.

## 4. Upgrade in place

1. Copy the whole RewindBox folder from the Files app to your PC. This is the
   only backup that contains ROMs, BIOS files, saves and save states.
2. Build the `upgrade` mode.
3. Install it with the same iLoader and the **same Apple account** as before.
   iLoader adds your team to the identity; another account would create a second,
   empty app instead of an update.
4. **Never delete the installed RewindBox first.** Deleting it deletes its data.
5. If iLoader offers to remove the app, or a second RewindBox icon appears, stop.

## 5. Roll back

Install the original `RewindBox-0.0.11.ipa` the same way, over the app. The
library, playtime and favorites stay: the original database was never migrated.
The original app removes the iOS games from its library because it does not know
that platform. They are kept in `ultimate.sqlite` and return, with their playtime,
when Ultimate is installed again.

## Apple Shortcut for a native game

In the Shortcuts app: **+**, action **Open App**, choose the game, and name the
shortcut exactly as in RewindBox (`NFSMW` for Need for Speed). The first launch may
ask for permission to run it.
