# RewindBox Ultimate: features

**iOS and PC / Steam platforms.** In the normal console menu. Press L3, or the
button at the bottom right, to add or edit a game.

**Launching.** Apple Shortcut, custom URL, or Steam Link. Steam Link is opened; the
game is chosen there. On return, RewindBox proposes a duration to confirm. If iOS
closed RewindBox meanwhile, it asks at the next start.

**L3 in any games list.** Collections, backlog, boot animation of the game, and for
added games: add playtime, edit, remove.

**Collections, Backlog, Statistics.** Three tabs after Library, reached with L1/R1.

**Backlog.** Not started, up next, playing, completed, replaying, dropped, ignored,
with a rating, notes, dates and a wishlist. A tracked game moves to "Playing" when you
launch it. The model comes from [Tonkatsu Box](https://github.com/hacan359/tonkatsu_box)
(MIT).

**Statistics.** Lifetime totals use RewindBox's existing playtime. Dates, streaks,
sessions and periods exist only from this version on. Each duration is labelled
verified, confirmed, estimated or entered by hand.

**Boot animations.** Off until you turn them on in Settings › Tools › RewindBox
Ultimate. Platforms whose BIOS already shows a start-up (PS1, PS2, Dreamcast and
others) stay off unless you enable them.

**Adding a streaming app.** Implement `StreamingProvider` in
`lib/ultimate/services/launch_providers.dart` and add it to `StreamingProviders.all`.

## Code

`lib/ultimate/data` storage, `services` rules and launching, `screens` pages,
`widgets` controls and controller focus. The original app calls it from 13 places.
