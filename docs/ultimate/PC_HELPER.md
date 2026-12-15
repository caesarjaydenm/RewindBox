# RewindBox PC Helper

Steam Link on iOS offers no documented way to start a given game. The helper runs on
the gaming PC: RewindBox asks it to start the game, then opens Steam Link.

## Set up, once

1. Extract the zip on the PC and open **Start RewindBox Helper.cmd**. It compiles
   `RewindBoxHelper.cs` with the compiler included in Windows and starts the helper.
2. Windows Firewall asks about RewindBoxHelper: allow **Private networks** only.
3. On the iPhone, on the same Wi-Fi: Settings › Tools › RewindBox Ultimate › Gaming PC.
   Enter the code. If iOS asks for the local network, allow it and try again.
4. Optional: tick **Start with Windows**.

The PC must be on, with its user signed in. PC games need their Steam App ID in
RewindBox; games from the Steam import already have it. Without the helper, RewindBox
opens Steam Link as before.

## What it can do

Only `steam://rungameid/<number>`. It answers addresses of a home network only. Every
request signs a challenge that is valid once for 30 seconds (HMAC-SHA256); the code is
not sent. The helper has no access to Steam credentials. The code is kept in
`%LOCALAPPDATA%\RewindBoxHelper` on the PC and in the Keychain on the iPhone.

## Remove

Untick **Start with Windows**, choose **Quit helper**, and delete
`%LOCALAPPDATA%\RewindBoxHelper`.
