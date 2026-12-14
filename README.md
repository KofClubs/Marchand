<p align="center">
  <img src="Resources/Marchand-icon.png" width="104" alt="Marchand">
</p>

<h1 align="center">Marchand</h1>

<p align="center">
  Golden Gate Bridge wallpapers that follow your local daylight cycle.<br>
  <strong>macOS 27 | Swift 6 | No third-party dependencies</strong>
</p>

Marchand keeps your wallpaper and screen saver in sync from dawn to nightfall.
It switches between the four Golden Gate Bridge aerials available in macOS and calculates each transition on your Mac.

> **All four videos must be available locally.** Download them in **System Settings > Wallpaper**.
> Marchand never downloads, copies, or deletes videos. If a video is missing or incomplete, Marchand
> leaves your wallpaper and screen saver alone.

## Get started

You need macOS 27 and Xcode with a Swift 6 toolchain. Run the commands as the signed-in user without `sudo`.

1. In **System Settings > Wallpaper**, download the day, sunset, evening, and night views of the Golden Gate Bridge.
2. Double-click **Status.command** in the project folder. If you see fewer than **4/4**, run it again after the downloads finish. Thumbnails do not count.
3. Double-click **Install.command** and allow location access when prompted. Marchand starts automatically at login.

If you ran the installer before the downloads finished, run it again once all four videos are ready.
An installed agent checks again when the video directory or the local catalog changes.

## Daily schedule

| Local time | Aerial | System identifier |
| --- | --- | --- |
| Astronomical dawn to sunrise | Twilight | `GG_A_EVENING` |
| Sunrise to sunset | Day | `GG_A_DAY` |
| Sunset to civil dusk | Sunset | `GG_A_SUNSET` |
| Civil dusk to astronomical dusk | Twilight | `GG_A_EVENING` |
| Astronomical dusk to the next astronomical dawn | Night | `GG_A_NIGHT` |

The same aerial covers morning and evening twilight. The default solar elevations are -0.83 degrees for sunrise
and sunset, -6 degrees for civil dusk, and -18 degrees for astronomical dawn and dusk. During polar day, polar night,
or extended twilight, Marchand uses the Sun's elevation and direction of travel.

## Manage Marchand

| Command | What it does |
| --- | --- |
| `Status.command` | Lists local videos. When all four are ready, it also shows the installed agent's status and today's solar events. |
| `Install.command` | Builds, installs, or updates Marchand and enables automatic switching. |
| `Setup.command` | Requests location access and saves your current location. |
| `Disable.command` | Stops automatic switching and tries to restore your previous wallpaper and screen saver. Keeps the app and saved location. |

**Run `Disable.command` before removing any videos.** Install, setup, and disable all exit silently
when the set is incomplete. Run `Install.command` again to turn automatic switching back on.

## Privacy and compatibility

- Marchand uses macOS Location Services and saves only the most recent usable location. It calculates solar events locally and never sends coordinates to a weather or astronomy service.
- The app runs from `~/Applications/Marchand.app`. It stores settings, location data, the wallpaper backup, logs, and agent status in `~/Library/Application Support/Marchand/`. You can move the source folder after installation.
- Marchand uses the private wallpaper settings format in macOS 27. It applies the same aerial to all displays and Spaces. It skips changes if it cannot verify that the current settings match its saved state.
- If an earlier version used a custom data directory, stop that agent first. Move `config.json`, `location.json`, and `wallpaper-backup.plist` to the standard support folder before upgrading.

## Development

Run these commands from the repository root. They leave the installed app and agent untouched.

```sh
./scripts/check.sh
.build/release/marchand assets
```

The checks cover Swift formatting, shell syntax, Swift helper scripts, unit tests, and a release build.
Tests use temporary files and synthetic videos. They require neither location access nor downloaded aerials.

For automation, use `marchand check-assets` to test readiness. It returns `0` for a complete set and `3` for
an incomplete or unreadable set. Other prerequisite checks and `marchand report` also return `3` when
the videos are unavailable. Commands that change the wallpaper exit quietly with `0` in that case.

| Module | Responsibility |
| --- | --- |
| [SolarCore](Sources/SolarCore) | Solar position, dawn and dusk, and phase transitions |
| [WallpaperCore](Sources/WallpaperCore) | Local video inventory, QuickTime structure checks, and wallpaper settings |
| [Marchand](Sources/Marchand) | Command-line interface, location access, scheduling, and status reports |

---

The icon is adapted from Jean-Baptiste Mauzaisse's [portrait of Louis-Joseph Marchand](https://commons.wikimedia.org/wiki/File:Jean-Baptiste_mauzaisse_schilderde_Louis-Joseph_marchand.gif).
This repository contains no Apple aerial videos.
