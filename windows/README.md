# Discord Recap Bot for Windows

The Windows version of Year in Review: scan a server's 2026 messages with your bot and crown the winners of 50 awards.
It's a port of the Mac app's core to Electron, so it looks and works the same way, and the two can share saved scans.

## What's in this version

- Connect with your bot token (saved encrypted with Windows' own data protection, like the Mac Keychain)
- Scan 2026 with "Track who reacted", stop any time, resume where it left off, Start Over
- Every saved server in the sidebar, loaded without connecting
- All 41 main awards and 10 🔞 After Hours awards, with the same rules as the Mac app
- Award pages: winner, bar chart, Most/Least, Top 10–50, Hide zeros, full ranking, "Pinged most by",
  Certified Banger's winning message, and every matching message for the message awards
- Raw Stats boards, Accidental Haikus
- Omitted people (with "Omit people no longer in the server"), Manage awards, NSFW channels, Likes
- Export leaderboards (CSV) and raw data (JSON)
- The award show: an "Award show" page under each server (Live and Settings) and a 1920×1080 stage in its own
  window that scales to fit. Predictions by hand or from a vote channel, number rounds, the full chart, Please stand
  by, finale haikus, the prediction scoreboard, and show music. On the stage: Space or → advances, ← goes back,
  Esc returns to the grid, M mutes, F11 is full screen. Ctrl+Enter reveals from the host page.

How the show differs from the Mac app:
- Show music takes MP3, M4A and WAV; AIFF won't play on Windows.
- Certified Banger's winning message shows its text; pictures in it aren't drawn on the stage yet.
- No GIF reveals, slide posting or winner roles, and no Server Mosts column.

Not here yet (Mac only for now): custom awards and renames (House Rules), Server Mosts and game roles, and
`!recap` slides and posting. Custom award settings saved by the Mac app are left untouched.

## Moving scans between Mac and PC

Scans live in `%APPDATA%\Discord Recap Bot\Archives` (the setup page has an "Open saved scans folder" button).
On the Mac they're in the app's Application Support folder, under `Archives`.
The files have the same names and format, so you can copy `<server ID>.json` and its settings files across either way.

## Building

```
npm install
npm start          # run it
npm test           # core logic tests
npm run dist       # Windows installer + portable zip in release/
```

`npm run dist` works best on Windows. On Linux or macOS it needs Wine (32- and 64-bit) for the installer;
the portable zip builds without it. The GitHub workflow in `.github/workflows/windows.yml` builds both on
GitHub's Windows machines.

## Layout

- `src/core` — the Mac app's model code, ported line for line: Discord client, scanner, archive store, stats, awards, likes
- `src/main` — Electron main process; the scan and the number crunching each run on their own thread
- `src/renderer` — the window (React); `src/renderer/stage` is the award show's stage window
- `test` — ported tests, plus a full scan against a fake Discord

Emoji are drawn by Windows' own emoji font rather than Twemoji.
