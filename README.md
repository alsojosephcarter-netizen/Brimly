# Brimly

Brimly turns the notch on your MacBook into a home for live activities, controls and quick tools. Hover the notch and it opens with a bouncy animation. Move away and it tucks itself back in.

You can choose how it looks: a **notch**, a floating **Dynamic Island**, or a **Top Bar** that takes over the whole menu bar.

## Features

**Live activities**
- What's playing, from Music, Spotify, YouTube or any app, with the album cover
- Timers, downloads, screenshots, AirDrop, calls, battery, volume, brightness, Focus, headphones, mic and camera in use, and more
- Claude Code and Cursor agents: see what they're doing, and Allow or Deny their requests from the notch

**Pages and tools**
- Media controls, per-app volume and EQ, system stats and weather
- Clipboard history, Timer, Stopwatch and Pomodoro, Pinned Apps
- **Search** for anything on your Mac, plus a calculator, unit and currency converter, dictionary, translation and emoji search
- **NotchBrowse**, a small browser that lives in the notch
- **Notch Player** for your own videos and music
- **WispAI**, an AI chat that runs entirely on your Mac
- Quick Notes, Colour Picker, Rewind, Mirror (your camera), live captions and an internet speed test
- **Notch to Notch**, a group chat with everyone running Brimly on the same Wi-Fi
- Break reminders, a notch pet, notch eyes and hand gestures

You can switch every feature on or off in **Settings → Features**.

## Requirements

- A Mac with Apple silicon
- Built and tested on macOS 27. The build targets macOS 14.2, but older versions haven't been tested.
- Xcode Command Line Tools, to build it (`xcode-select --install`)

## Building

```bash
./build.sh
open Brimly.app
```

`build.sh` compiles everything with `swiftc` (there's no Xcode project) and writes `Brimly.app` next to the script.

The first time Brimly runs, a short setup walks you through the macOS permissions it needs. Every permission is optional, and each feature explains what it uses.

## Privacy

Brimly has no accounts, ads, analytics or tracking, and its developer runs no servers. Almost everything stays on your Mac. The full privacy policy is in the app, under **Settings → Legal**.

## Licence

Brimly is free software under the [GNU General Public License v3.0](LICENSE).
