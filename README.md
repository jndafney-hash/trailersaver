# TrailerSaver

A screensaver that plays trailers of the games you own, in random order,
fullscreen. See a game you fancy? Press **Enter** (or click) and it starts.

Currently supports **Steam** on **Windows**. Epic, GOG, Ubisoft, Battle.net
(via Playnite), emulators (via ES-DE) and Android handhelds are planned.

## Download and run (Windows)

1. Go to the **Releases** section of this GitHub page and open **Latest build**.
2. Download **TrailerSaver-windows.zip** and extract it to a folder,
   for example `C:\Program Files\TrailerSaver` or `Documents\TrailerSaver`.
   Keep all the files together: the `.exe` needs the `.dll` files and the
   `data` folder next to it.
3. Double-click **trailersaver.exe**.
   - Windows may show "Windows protected your PC" because the app isn't
     signed. Click **More info → Run anyway**.

## First-time setup

You need two things from Steam:

- **A Steam Web API key.** Get one at <https://steamcommunity.com/dev/apikey>
  (log in, type any domain name such as `localhost`, agree, and copy the key).
- **Your Steam ID.** Paste your profile link (e.g.
  `https://steamcommunity.com/id/yourname`) or your 17-digit SteamID64.

Your Steam profile's **Game details** must be set to **Public**:
Steam → your profile → Edit Profile → Privacy Settings → Game details → Public.

Paste both into TrailerSaver and press **Start**.

The first start takes a while for big libraries: Steam only allows about
200 trailer lookups per 5 minutes, so TrailerSaver starts playing as soon as
it has found a few and keeps looking in the background. The results are
saved, so later starts are instant.

## Controls

| Action | Does |
|---|---|
| **Enter** or **left click** | Launch the game whose trailer is playing |
| Any other key, or move the mouse | Stop |

Trailers are **silent** by default. Turn on **Play trailer sound** in the
settings screen if you want audio.

## Use it as your Windows screensaver (optional)

The zip includes `TrailerSaver.scr`. Right-click it → **Install**, or copy
the whole folder somewhere permanent and pick it under
*Settings → Personalization → Lock screen → Screen saver*.
Set up your Steam details by running `trailersaver.exe` once first.
(Screensaver mode is early: the small preview window isn't supported yet.)

You can also start playback directly with `trailersaver.exe --play`.

## Troubleshooting

- **"Steam returned no games"**: your profile's Game details aren't
  public, or the Steam ID is wrong.
- **"Steam rejected the API key"**: copy the key again from
  steamcommunity.com/dev/apikey.
- **Offline**: trailers found earlier still play from the saved list. Videos
  themselves stream from Steam, so they need an internet connection.
- **Refresh library (clear cache)** on the settings screen forgets everything
  and fetches your library and trailers again.

Settings (including the API key) are stored only on this PC, in
`%APPDATA%\com.trailersaver\trailersaver`.

## For developers

See [CLAUDE.md](CLAUDE.md) for architecture and conventions.

```bash
flutter pub get
flutter analyze
flutter test
flutter run -d windows
```

Every push to `main` is tested and built on GitHub Actions; the Windows zip
is attached to the **Latest build** release.
