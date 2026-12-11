# Brimly

<p align="center">
  <a href="https://github.com/alsojosephcarter-netizen/Brimly/releases/latest/download/Brimly-macOS.zip"><img src="https://img.shields.io/badge/Download_for-macOS-000000?style=for-the-badge&logo=apple&logoColor=white" alt="Download for macOS" height="44"></a>
  &nbsp;
  <a href="https://github.com/alsojosephcarter-netizen/Brimly/releases/latest/download/Brimly-Windows-x64.zip"><img src="https://img.shields.io/badge/Download_for-Windows-0078D4?style=for-the-badge&logo=windows11&logoColor=white" alt="Download for Windows" height="44"></a>
</p>

<p align="center"><sub>macOS: Apple silicon · Windows: preview, not tested on a real PC yet (<a href="https://github.com/alsojosephcarter-netizen/Brimly/releases/latest/download/Brimly-Windows-arm64.zip">ARM version</a>) · <a href="#installing">How to open it</a></sub></p>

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

## Installing

**Mac:** unzip `Brimly-macOS.zip` and drag **Brimly** into Applications. Brimly isn't signed with an Apple developer account yet, so the first time you open it macOS will block it: open **System Settings → Privacy & Security**, scroll down, click **Open Anyway** next to Brimly, then confirm.

**Windows (preview):** unzip `Brimly-Windows-x64.zip` (or the ARM version for Snapdragon PCs) and double-click **Brimly.exe**. If Windows shows "Windows protected your PC", click **More info → Run anyway**. The Windows version hasn't been tested on a real PC yet; see `TESTING.md` inside the zip.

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
