# TrailerSaver

A screensaver that plays trailers of the games you own, in random order,
fullscreen. See a game you fancy? Press **Enter**, **Ⓐ on your controller**
(or click) and it starts.

On **Windows** it reads your **Winhanced** library, so Steam, Epic, GOG,
Amazon, Xbox, EA, Ubisoft, Battle.net, PlayStation (PS5) and emulated games
all appear. Without Winhanced it uses your Steam account instead.
Android handhelds are planned.

## Download and run (Windows)

1. Go to the **Releases** section of this GitHub page and open **Latest build**.
2. Download **TrailerSaver-windows.zip** and extract it to a folder,
   for example `C:\Program Files\TrailerSaver` or `Documents\TrailerSaver`.
   Keep all the files together: the `.exe` needs the `.dll` files and the
   `data` folder next to it.
3. Double-click **trailersaver.exe**.
   - Windows may show "Windows protected your PC" because the app isn't
     signed. Click **More info → Run anyway**.

## Android handhelds (AYN Thor, Odin 3, ...)

1. On the handheld, download
   [TrailerSaver-android.apk](https://github.com/jndafney-hash/trailersaver/releases/download/latest/TrailerSaver-android.apk)
   and open it. Android asks once to allow installing apps from your browser
   or file manager.
2. Open TrailerSaver and tap **Allow file access** (Android's "All files
   access"). It then finds ES-DE by itself (the `ES-DE` folder on internal
   storage or the SD card). If yours is elsewhere, type the folder and tap
   **Look for ES-DE again**.
3. Every game with a video downloaded by ES-DE's scraper plays its video,
   even without internet. Ⓐ starts the game with the same emulator ES-DE
   uses (RetroArch, Cemu, Eden, ..., including the alternative emulators you
   picked in ES-DE).
4. Cemu and a few other emulators need **Allow ROMs folder access** (pick
   your ROMs folder, then "Use this folder").
5. Steam / Epic / GOG games: in DroidDeck turn on **Frontend files** and
   point it at a folder ES-DE reads, e.g. `ROMs/steam`. Their trailers come
   from the Steam store and Ⓐ starts them through DroidDeck.

**As the handheld's screensaver:** in TrailerSaver's settings under
"Screensaver", tap **Open screen saver settings**, pick TrailerSaver and set
"When to start" to "While charging". Back in TrailerSaver choose **Start
after** (Android asks once to allow "Modify system settings"). Android only
starts screensavers while charging or docked; on battery, open TrailerSaver
and press Start (☰ Start on the controller also works in the menu).

Updates work like on Windows: Settings → Updates → Install. Android shows
its normal "Update" screen; settings and favorites are kept.

## First-time setup

**If you use Winhanced:** nothing to set up. TrailerSaver finds your
Winhanced library automatically (read-only; it never changes Winhanced) and
you can press **Start**. Steam trailers need no account.

Trailers come from the Steam store. Games from other stores are matched to
the same game on Steam by name, so games that aren't sold on Steam have no
trailer yet. Emulated games need downloaded videos (ES-DE), coming later.

**Without Winhanced** you need two things from Steam:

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

| Keyboard / mouse | Controller | Does |
|---|---|---|
| **Enter** or **left click** | **Ⓐ** | Launch the game whose trailer is playing |
| **→** | **D-pad right** or **right bumper** | Skip to the next trailer |
| **←** | **D-pad left** or **left bumper** | Go back to the previous trailer |
| **F** | **Ⓨ** | Add / remove the game as a favorite |
| Any other key, or move the mouse | **Ⓑ**, Start, or any other button | Stop |

Each trailer shows the game's name and where it's from (Steam, Epic Games,
Xbox, PS5, or the console for emulated games).

**Favorites:** press Ⓨ (or F) to star the game on screen. Starred games are
listed under *Favorites* in settings, and **Favorites only** plays just
those.

**Appearance:** pick Dark, Light or Match Windows, and an accent color, in
settings. The accent also colors the game name card on trailers.

**Systems:** switch individual stores on or off in settings. PlayStation is
off by default: PS5 games run on your console, so Enter/Ⓐ opens Winhanced
where you can start Remote Play.

D-pad up/down, the sticks and the triggers do nothing, so picking up the
controller won't stop the screensaver. Xbox controllers and most others that
work with Windows games are supported.

**Discovery Mode** (settings, on by default): trailers for every game you
own. Games that aren't installed get a small **Not installed** tag in the
top-right corner, and Enter/Ⓐ opens Steam's install window for them. Turn
it off to see installed games only, so Enter/Ⓐ always starts playing.
TrailerSaver reads Steam's install list on this PC (it never changes it).

Trailers are **silent** by default. Turn on **Play trailer sound** in the
settings screen if you want audio.

**Play time:** by default trailers play until you stop them. Under
*Play time* you can pick a limit (5 minutes to 2 hours). When it runs out
the trailers stop and the screen goes black, so your monitor can switch off
as usual. Any key, button or mouse movement then exits.

## Using a controller in settings

The settings screen works with a controller too: **D-pad or left stick**
moves between items (an outline shows where you are), **Ⓐ** presses or
flips the highlighted item, **Ⓑ** closes a menu or dialog, and **☰ Start**
starts the trailers.

## More than one monitor

Under **Screens**, switch on each monitor that should play trailers. Each
monitor plays its own shuffle. Stopping on any of them (a key, moving the
mouse, a button) stops all of them; clicking a monitor's trailer launches
that game. The controller controls the main (first) monitor.
**Fill the screen** (on by default) removes black bars by cropping the
edges when a trailer's shape doesn't match the monitor.

## Battery saver

Settings → **Battery saver**: *When unplugged* (default), *Always* or
*Never*. While on, trailers play at lower quality (smaller video, less
decoding), muted audio isn't decoded at all, and offline downloads and new
trailer lookups pause. On a desktop PC "When unplugged" never kicks in.

## Offline mode

Every time TrailerSaver opens it also checks your library for new games and
saves their trailers in the background (Offline mode "Favorites" or "All
games"). Saved trailers play first because they start instantly; a streamed
trailer that hasn't started after 8 seconds is skipped.

Normally trailers stream from Steam, so they need internet. **Offline mode**
(in settings) keeps trailers on your PC so they also play without it:

- **Off / Favorites / All games**: which trailers to keep. Favorites keeps only
  games you starred (a game you unstar has its saved trailer removed the next
  time TrailerSaver opens).
- **Quality**: HD (about 50–150 MB per trailer) or Smaller (about 480p,
  10–30 MB).
- **Storage limit**: when it's reached, TrailerSaver stops saving new trailers
  (it never deletes old ones by itself).
- Trailers save in the background while TrailerSaver plays, or press
  **Download now**. The box shows how much space they use. **Delete saved
  trailers** removes them all.

Without internet only saved trailers play, with a small "Offline" note in the
corner. A saved trailer is also used when you're online, which saves data.

## Updates

TrailerSaver keeps one permanent copy in `%LOCALAPPDATA%\Programs\TrailerSaver`
(with Start menu and desktop shortcuts). The first time you open any
trailersaver.exe it moves itself there; after that, whichever copy you open
(an old download, a Winhanced entry pointing at it, the screensaver) starts
the newest version from that folder, and updates always go there.

Settings → **Updates** shows your build number. TrailerSaver checks for a
newer build each time you open settings, and **Update now** downloads it,
installs it and restarts. Your settings, favorites and saved trailers are
kept. This won't work if the TrailerSaver folder is in Program Files, or if
you open trailersaver.exe straight from inside the zip: extract the zip
first ("Extract All") and keep the folder somewhere like Documents. The
Updates section shows which folder is in use, and whether the last update
installed (details in `%TEMP%\TrailerSaver-update\update.log`).

## Use it as your Windows screensaver (optional)

1. Put the extracted folder somewhere permanent first (for example
   `Documents\TrailerSaver`). Windows runs the app from that folder, so
   don't move or delete it afterwards.
2. Open `trailersaver.exe`, enter your Steam details, and under
   **Windows screensaver** pick how many idle minutes before it starts.
3. Click **Use as my screensaver**. That's it.

**Turn screensaver off** switches it off again. **Open Windows screensaver
settings** shows Windows' own dialog, where TrailerSaver appears as the
selected screensaver and **Settings…** opens TrailerSaver's settings.

Notes:
- If **On resume, display logon screen** is ticked in that Windows dialog,
  a game you launch from the screensaver will open behind the lock screen.
  Untick it if you want to launch games straight from the screensaver.
- Windows only counts keyboard and mouse as activity, so playing a game
  with only a controller can let the screensaver start mid-game, as with
  any screensaver. Games that keep the screen awake (most do) avoid this.
- The small preview in Windows' dialog stays blank; use **Preview** there
  instead.
- It shows on your main monitor only.

You can also start playback directly with `trailersaver.exe --play`.


**Winhanced or Xbox full screen mode:** Windows' screensaver never starts
while those are open (they keep the screen awake, and Windows ignores the
controller). Turn on **Start over Winhanced and Xbox mode** instead: TrailerSaver
then keeps a small hidden timer running from sign-in and starts the trailers
after the "Start after" time with no keyboard, mouse or controller input, as
long as a launcher (not a game) is in front.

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
`%APPDATA%\com.trailersaver\TrailerSaver`.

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
