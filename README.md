<p align="center">
  <img src="docs/icon.png" width="128" alt="Nook icon">
</p>

<h1 align="center">Nook</h1>

<p align="center">
  <b>A free, open-source alternative to Alcove.</b><br>
  Turns your MacBook's notch into a floating Dynamic Island: music, volume and brightness, battery, AirPods, Focus, calendar and lock screen widgets.
</p>

<p align="center">
  <img src="docs/7-expanded.png" width="520" alt="Expanded Now Playing">
</p>

## Features

**Now Playing**
- Compact player in the island with album art and a waveform. Click the waveform to play/pause, click the art to open Spotify or Music
- Hover for a mini view with the song title; long titles scroll slowly so you can read them
- Optional expanded player (Expand on click) with scrubber, previous / play / next and one extra button (Favorite, Shuffle, Repeat or Copy link)
- **Live waveform** that follows the music's actual sound (Core Audio process tap + FFT, only the player's audio)
- Monochrome, artwork-colored or gradient waveform, artwork flip on track change, format/source badge, title cleanup ("feat.", "Remastered"…)
- Works with Spotify and Apple Music

**Replaces the macOS overlays**
- Volume and brightness keys show Nook's Sound / Display bars instead of the system popup
- White, Accent, Glow or Decibel bar styles, optional percentage, Smooth / Fast / Instant animation
- Shows your AirPods or headphones as the output device

**Notifications in the notch**
- Charging, unplugging, low battery and Low Power Mode
- Bluetooth devices connecting and disconnecting, with battery level and low-battery warnings
- Focus on/off (name and icon with Full Disk Access)
- Upcoming calendar events with a live countdown, Up Next list or month view

**Coding agents**
- See when Claude Code or Codex finishes a task, or needs an answer from you (Claude ✱ with a "?")
- A small badge while agents are working; hover for how long they've been running and their task list
- Token usage and estimated cost per model, a 30-day spending chart, and a forecast for today and the month
- Hover the island for today's spending and where the month is heading
- Codex plan limits, with a warning if you're on pace to run out before they reset, and a token price table
- Reads the logs both tools already keep on your Mac; nothing is sent anywhere

**Lock screen**
- Lock icon in the island while locked, with an unlock animation and optional sounds
- Widgets below the clock: battery, AirPods, Focus, next event and a Now Playing card with controls and volume, in Glass or Clear style

**And more**
- Floating Dynamic Island or classic notch style, with an adjustable top offset
- Swipe gestures: skip tracks, switch between music and your next event, dismiss popups
- Hides in full screen, Mission Control and games
- Every feature can be tuned or turned off in Settings

<p align="center">
  <img src="docs/13-hover-media.png" width="260"> <img src="docs/4-sound.png" width="260"> <img src="docs/5-display.png" width="260"><br>
  <img src="docs/9-bt-connected.png" width="260"> <img src="docs/10-cal-alert.png" width="260"> <img src="docs/11-focus.png" width="260"><br>
  <img src="docs/10-agent-hover.png" width="390"> <img src="docs/10-agent-question.png" width="390"><br>
  <img src="docs/10-usage-hover.png" width="390">
</p>

<p align="center">
  <img src="docs/12-lockscreen.png" width="520" alt="Lock screen widgets">
</p>

<p align="center">
  <img src="docs/p-general.png" width="300" alt="Settings: General"> <img src="docs/p-nowPlaying.png" width="300" alt="Settings: Now Playing">
</p>

## Requirements

- macOS 15 Sequoia or later
- A Mac with a notch works best; other Macs get a simulated one
- Xcode or the Command Line Tools to build (`xcode-select --install`)

## Build and install

```bash
git clone https://github.com/ricekitti/nook.git
cd nook
./build-app.sh --install
open /Applications/Nook.app
```

`build-app.sh` builds a release binary with Swift Package Manager, wraps it in `build/Nook.app` and, with `--install`, copies it to `/Applications`.

## Permissions

Nook asks only for what each feature needs. You can see and change them under **Settings → Permissions**.

| Permission | Used for |
| --- | --- |
| Accessibility | Taking over the volume and brightness keys so Nook replaces the macOS overlays |
| Automation (Spotify, Music) | Reading the current song and controlling playback |
| System Audio Recording | The live waveform (only the music app's audio is used) |
| Calendars | Upcoming events |
| Bluetooth | Showing connected devices |
| Focus status / Full Disk Access | Detecting Focus; Full Disk Access adds the Focus name and icon |

## Notes

- Some features use private macOS APIs (display brightness, drawing above the menu bar and lock screen), as every notch app does. They work on current macOS releases but could change in a future update.
- Not affiliated with Alcove or Apple.
