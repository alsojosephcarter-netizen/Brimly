# Testing Brimly on Windows

Thank you for trying this! Nobody has run the Windows version on a real PC yet, so **everything is
untested** until you tick it here. You don't need to be technical: go down the list, try each thing,
and note what happens.

**When something goes wrong:** open Brimly's Settings (right-click the tray icon by the clock →
Settings), go to **General → Save report**. A text file appears on your Desktop. Send it back along
with which step failed and what you saw. The report holds no personal data (no file names, messages,
or anything you typed).

Mark each line ✅ works, ❌ broken (say what happened), or ➖ couldn't try.

---

## Before you start

- [ ] Which Windows? (Settings → System → About: Windows 10 or 11, and the version)
- [ ] Which zip did you use: x64 or arm64?
- [ ] Unzipped and double-clicked **Brimly.exe**. If SmartScreen warned you, **More info → Run anyway** worked.

## Phase 1: the notch, settings and setup

**First run**
- [ ] The setup window opened: Welcome → What Brimly does → Pick your features → Windows privacy settings → Done.
- [ ] After setup, a black notch sits at the top-centre of your screen.
- [ ] A Brimly icon is in the tray by the clock. Right-click it: Settings, Save report, Run setup again, Quit all work.

**The notch**
- [ ] Hovering the notch makes it open with a bounce. Moving away closes it smoothly.
- [ ] Clicking things *outside* the notch still works normally (the notch doesn't block the top of the screen).
- [ ] Settings → Theme: switching between Notch, Dynamic Island and Top Bar changes the shape.
- [ ] Settings → Theme: Solid, Frosted and Liquid looks all show (Frosted/Liquid are see-through tints, no blur: that's expected).
- [ ] Watch a video full screen (YouTube in a browser, press F): the notch hides, and comes back after.
- [ ] If you have two screens: the notch sits on the main one, and "follow the mouse" in Settings moves it.
- [ ] If your display scaling isn't 100% (Settings → System → Display → Scale), the notch still looks sharp and the right size.

**Settings window**
- [ ] All six tabs open: General, Features, AI, Fun, Theme, Legal.
- [ ] Turning a feature off in Features removes its button or tile from the notch.
- [ ] Live activities that Windows doesn't allow (meetings, reminders, notifications, calls, Focus) are greyed out with a reason.
- [ ] General → Open at login: restart the PC, Brimly starts by itself.
- [ ] General → Save report puts a file on the Desktop.

## Phase 2: media and live activities

Play music (Spotify, a YouTube tab, the Media Player app…).
- [ ] The closed notch shows artwork on the left and a little waveform on the right.
- [ ] A short "now playing" pill appears when the song changes.
- [ ] Open the notch → Media: title, artist, artwork glow, play/pause, next, previous, seek bar and volume all work.
- [ ] Clicking the artwork brings the playing app to the front.

Live activities: each should pop out of the notch briefly.
- [ ] Change the volume with the keyboard or the taskbar.
- [ ] Change the screen brightness (laptops).
- [ ] Plug in / unplug the charger. Battery low warning (if you can).
- [ ] Turn Caps Lock on and off.
- [ ] Open the Camera app: a green dot shows while the camera is on. Same for the mic (Voice Recorder).
- [ ] Switch Windows between light and dark mode.
- [ ] Plug in a USB stick; connect/disconnect Bluetooth headphones; turn Wi‑Fi off and on.
- [ ] Download a file in a browser: it shows when it finishes.
- [ ] Take a screenshot (Win+PrtScn): it shows.
- [ ] Sleep the PC and wake it; lock (Win+L) and sign back in ("Unlocked").

## Phase 3: the pages

Open the notch and try each tile or button:
- [ ] **Mirror**: your camera shows (mirrored). Take a photo → it's in Pictures › Brimly. Record a short video → Videos › Brimly. If camera access is off, the "Open privacy settings" button works.
- [ ] **System**: CPU, memory, disk, battery and GPU numbers look right.
- [ ] **Weather**: shows the weather near you (allow location if asked), or for a city you type.
- [ ] **Volume**: lists apps playing sound; each app's slider and mute work.
- [ ] **Quick Notes**: write a note, close and reopen the notch: it's still there.
- [ ] **Colour Picker**: pick a colour from anywhere on screen; the copy buttons work.
- [ ] **Speed Test**: runs and shows download, upload and ping.
- [ ] **Rewind**: shows things you did recently (apps, files, sites) and reopens them.
- [ ] **Live captions** (Windows 11): opens Windows' Live Captions.
- [ ] **Clipboard**: copy some text and an image elsewhere; they appear here and copy back.
- [ ] **Timer**: a countdown, a stopwatch and a Pomodoro all run; the alarm sounds at the end.
- [ ] **Pinned Apps**: pin an app to a slot; clicking it opens the app.
- [ ] **Search**: type an app name, a file name, a sum (`12*7`), a conversion (`5 km in miles`, `20 usd in eur`), and `emoji party`. Arrow keys and Enter work. Tab changes the filter.
- [ ] **NotchBrowse**: type a website and press Enter: a browser window opens. Minimise it: it tucks into the notch and shows on the NotchBrowse page. Click the card: it comes back. Play a video, minimise: a "Playing in NotchBrowse" card shows with pause.
- [ ] **Notch Player**: Add files… (a video and a song). Both play in the notch; the size buttons change the video size; stop works.
- [ ] **Mic mute button**: mutes your mic everywhere (check in Voice Recorder); quitting Brimly unmutes it.
- [ ] **Side widgets**, **Notch eyes**, **Notch pet** (Settings → Fun): they appear and move.
- [ ] **Break reminders** (Settings → Fun): a reminder shows at the time you set.

## Phase 4: Notch to Notch, AI agents and WispAI

**Notch to Notch** (needs a second computer running Brimly, Mac or Windows, on the same Wi‑Fi)
- [ ] If Windows Firewall asks about Brimly, allow it on private networks.
- [ ] Each computer shows the other in Notch to Notch.
- [ ] Messages and emoji go both ways, and arrive as a banner when the notch is closed.
- [ ] Mac ↔ Windows works (if you have a Mac with Brimly).

**Claude Code** (only if you use it)
- [ ] Settings → AI → "Show Claude Code sessions in the notch" turns on without an error.
- [ ] Start Claude Code in a terminal and give it a task: the notch shows it working, then "Done".
- [ ] When it asks permission, the notch shows Allow / Deny, and your answer reaches Claude Code.
- [ ] Turning the switch off puts Claude Code back to normal.

**Cursor** (only if you use it)
- [ ] Settings → AI → "Show Cursor's agent in the notch", restart Cursor: agent chats show in the notch.

**WispAI**
- [ ] Settings → AI → The AI button opens → WispAI. Open the AI page in the notch.
- [ ] Download the default model: progress shows, then the chat is ready.
- [ ] Ask it something: the answer streams in. Stop works. Chats are still there after restarting Brimly.
- [ ] If it says the graphics card isn't available, note your graphics card (Settings → System → Display → Advanced display).

---

Thank you! Send the checklist and any reports back, and the features you've confirmed will be marked as tested.
