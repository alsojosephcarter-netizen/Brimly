# Brimly for Windows

A Windows version of Brimly: the black, rounded, bouncy notch at the top of your screen, with the same
pages, live activities and settings as the Mac app. It's written natively for Windows (C#, WinUI 3,
.NET 8, Windows App SDK). The Mac app's code is not touched by anything in this folder.

> **Status: UNTESTED.** Everything below compiles on GitHub's Windows build machines, but nobody has
> run it on a real Windows PC yet. Every feature is marked UNTESTED until a Windows tester confirms it
> works. See [TESTING.md](TESTING.md) for the checklist.

## Download and run

1. On GitHub, open **Actions → Windows build**, pick the latest green run, and download
   `Brimly-Windows-x64` (most PCs) or `Brimly-Windows-arm64` (Snapdragon / ARM PCs).
2. Unzip it anywhere (for example `Documents\Brimly`) and double-click **Brimly.exe**.
3. Windows SmartScreen may warn that the app is from an unknown publisher (it isn't signed yet).
   Click **More info → Run anyway**.

Needs Windows 10 (version 1809 or later) or Windows 11. Nothing needs installing: .NET and the
Windows App SDK are included in the zip. NotchBrowse and WispAI use Microsoft Edge WebView2, which is
built into Windows 11 and almost every up-to-date Windows 10 PC.

Brimly keeps its settings and data in `%LOCALAPPDATA%\Brimly`. **Settings → General → Save report**
puts a text file on your Desktop to send back if something goes wrong (it holds no personal data).

## Every Mac feature, and how it is on Windows

**Same** = works the same way. **Different** = there's a Windows version that works differently.
**Not possible** = Windows doesn't let apps do this; it's shown greyed out in Settings with the reason.
Every row is UNTESTED on a real PC.

### The notch itself

| Mac feature | Windows | Notes |
|---|---|---|
| Notch, Dynamic Island, Top Bar styles | Same | PCs have no camera notch, so the shape is drawn at the top-centre of the screen. |
| Hover to open, bouncy open / smooth close | Same | Same spring maths as the Mac. |
| Cards fly back and melt into the notch on close | Different | Same flight, without the Mac's gooey blur effect. |
| Solid look | Same | |
| Frosted and Liquid Glass looks | Different | See-through tints. WinUI can't blur what's behind a window like the Mac's notch can. |
| Notch length, sizes, colours (Theme tab) | Same | |
| Which screen | Different | Choose main screen or follow the mouse. Display scaling and several monitors are handled. |
| Hides for full-screen apps | Same | Hides when a game or video goes full screen. |
| Menu-bar icon | Different | A tray icon by the clock (Settings, Save report, Run setup again, Quit). |
| Open at login | Same | Uses your Windows startup list. |
| Setup flow (first run) | Same | Welcome, What Brimly does, Pick features, Windows privacy settings, Done. |
| Settings: General, Features, AI, Fun, Theme, Legal | Same | |

### Pages and buttons

| Mac feature | Windows | Notes |
|---|---|---|
| Home page and tiles | Same | |
| Media (now playing, artwork glow, seek) | Same | Any app that shows in Windows' media overlay (Spotify, browsers, Media Player…). |
| Mirror (camera, photo, video) | Same | Photos go to Pictures › Brimly, videos to Videos › Brimly. |
| System (CPU, memory, disk, battery, GPU) | Same | |
| Weather | Different | Same forecast (Open‑Meteo). Shows "Near you" unless you type a city, because Windows' location doesn't give a place name. |
| Volume (per-app volume and mute) | Same | |
| Per-app EQ, boost over 100%, per-app output device | Not possible | Windows doesn't let one app process or reroute another app's sound without a system audio driver. |
| Quick Notes | Same | |
| Colour Picker | Same | |
| Speed Test | Same | Uses Cloudflare's public speed test servers. |
| Rewind | Same | |
| Live captions | Different | Opens Windows 11's own Live Captions. Not available on Windows 10. |
| Notch pet and Notch eyes | Same | |
| Clipboard history | Same | |
| Timer, stopwatch, Pomodoro | Same | |
| Pinned Apps | Same | |
| NotchBrowse | Same | Uses Microsoft Edge WebView2. Minimising a window tucks it into the notch. |
| Search (files, apps, folders) | Different | Uses Windows Search, so it finds what Windows has indexed. |
| Search: sums, units, currency, emoji | Same | |
| Search: translate | Not possible | The Mac uses Apple's offline translator. Windows has no built-in translator apps can use. |
| Dictionary look-ups | Not possible | Windows has no built-in offline dictionary for apps. |
| AI button: Claude Code, Cursor, Codex | Same | Live progress and Allow / Deny in the notch for Claude Code and Cursor; Codex tasks open in a terminal. |
| WispAI (on-device AI) | Same | Same models, run on your graphics card through WebGPU in WebView2. Needs a fairly recent graphics driver. |
| Mic mute button | Same | Mutes every app's mic; unmutes again when Brimly quits. |
| Notch Player | Same | Plays what Windows can play (MP4, MOV, MKV, MP3, M4A, WAV, FLAC and more). |
| Side widgets | Same | |
| Notch to Notch | Same | Group chat with everyone running Brimly on the same network, Macs included. Windows may ask to allow Brimly through the firewall. |
| Break reminders | Same | |
| Hand gestures | Not possible | Needs Apple's on-device hand tracking. Windows has no built-in equivalent. |

### Live activities

| Mac live activity | Windows | Notes |
|---|---|---|
| Music, timer, stopwatch | Same | |
| Battery / charging, low battery | Same | |
| Volume and brightness | Same | Brightness works on laptop screens (Windows only reports built-in displays). |
| Mic and camera in use | Same | Read from Windows' privacy indicators. |
| Caps Lock | Same | |
| Light / dark mode change | Same | |
| Displays, drives, Wi‑Fi / network, Bluetooth | Same | |
| Downloads and screenshots | Same | Watches your Downloads and Screenshots folders. |
| Woke from sleep | Same | |
| Touch ID unlock animation | Different | Shows an "Unlocked" activity when you sign back in. |
| Notch to Notch messages, NotchBrowse, AI agents, WispAI | Same | |
| Calendar / meetings | Not possible | Windows only lets Store-installed apps read your calendar. |
| Reminders | Not possible | Windows has no shared reminders store for apps. |
| Notifications from other apps | Not possible | Needs a Store-installed app. |
| Incoming calls | Not possible | Windows doesn't tell apps about calls from other apps. |
| Focus / Do not disturb | Not possible | Windows doesn't let apps read it. |

## Privacy

Same as the Mac: everything stays on your PC. The only network use is the features that need it
(weather, currency rates, speed test, NotchBrowse, downloading a WispAI model, Notch to Notch on your
own network). See Settings → Legal.

Connecting Claude Code or Cursor adds Brimly's hook to `.claude\settings.json` / `.cursor\hooks.json`
in your user folder. A backup (`.brimly-backup`) is saved first, and disconnecting removes only
Brimly's lines. The hook talks to Brimly over a named pipe that only your Windows account can open.

## Building it yourself

```
cd windows
dotnet publish Brimly/Brimly.csproj -c Release -r win-x64 -p:Platform=x64 -o out
dotnet publish NotchHook/NotchHook.csproj -c Release -r win-x64 -o out-hook
```

Copy `notch-hook.exe` next to `Brimly.exe`. Needs the .NET 8 SDK (`global.json` pins it). GitHub
Actions does all this on every push (`.github/workflows/windows.yml`).

.NET 8's Microsoft support ended in November 2026. It still runs, because the runtime is bundled
inside the zip, but moving to .NET 10 is a needed follow-up.
