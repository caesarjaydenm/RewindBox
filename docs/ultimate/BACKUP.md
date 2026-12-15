# Backup and restore

**Settings › Tools › RewindBox Ultimate › Back up library metadata** writes a ZIP
in `ultimate/backups` inside the RewindBox user data folder, then opens the share sheet.

| Included | Not included |
| --- | --- |
| Favorites, playtime, last played | ROMs and BIOS files |
| Scraped texts | Saves and save states |
| Native and PC games with their artwork | Scraped images and videos |
| Collections, backlog, session history | Skins, themes, general settings |
| Imported boot animations | Passwords and keys |

For the right column, copy the RewindBox folder from the Files app.

A restore only merges: missing entries are added, the higher playtime wins and
nothing is deleted. The current state is backed up first. Games are matched by
platform and file name, so the ROMs must be in place and scanned before restoring.

Before Ultimate changes anything, it also writes one copy of the original
database: `ultimate/backups/before-ultimate-….sqlite`. The app does not restore it
by itself. It is there for a manual recovery.
