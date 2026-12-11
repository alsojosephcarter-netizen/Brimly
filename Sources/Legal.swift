import Foundation

// The Privacy Policy and Terms of Service shown in Settings → Legal.
// Written to match what Notch actually does. Update them if a feature changes what data is used.

enum Legal {
    struct Section { let heading: String; let body: String }
    struct Doc { let title: String; let intro: String; let sections: [Section] }

    static let updated = "December 8, 2026"

    static let privacy = Doc(
        title: "Privacy Policy",
        intro: "Brimly is built to keep your information on your Mac. There are no accounts, no ads, no analytics and no tracking. This policy explains what Brimly uses, why, and where it goes.",
        sections: [
            Section(heading: "1. What we collect",
                    body: "Nothing. The developer of Brimly does not run any servers and never receives your data. Everything Brimly shows you is read on your Mac and stays on your Mac, except for the few cases listed under “What leaves your Mac” below."),
            Section(heading: "2. What Brimly uses on your Mac",
                    body: """
                    • Camera: for Mirror and, if you turn them on, Hand gestures. Video is shown live or checked for hand shapes using Apple's on‑device Vision framework. Nothing is saved unless you press the photo or record button in the Mirror. Then the photo goes to Pictures › Notch, or the video (with sound from your microphone) to Movies › Notch, on your Mac only. Nothing from the camera is ever sent anywhere.
                    • Microphone and camera status: to show when they're in use. Notch only checks whether they're on, not what they capture.
                    • Microphone mute: when you tap the mute button, Notch mutes your Mac's microphone for every app, and unmutes it when you tap again or quit Notch. It never listens to the microphone.
                    • Speech recognition and audio capture for Live captions: while captions are on, the sound your Mac plays is turned into text by Apple's on‑device speech recognition. The sound and text are never recorded, saved or sent anywhere.
                    • Calendar and Reminders: to show upcoming meetings and reminders in the widgets.
                    • Music and Spotify: to show and control what's playing.
                    • Other apps playing sound (Safari, YouTube, QuickTime…): Notch sees which app is making sound and reads its window title on your Mac, so it can show and control it. If you allow JavaScript from Apple Events in Safari, it also reads the playing tab's title, artist and artwork. None of this leaves your Mac.
                    • Accessibility: to read notification and call banners so they can appear in the notch.
                    • Clipboard: to keep a short history of things you copy. This history is saved on your Mac only, and you can clear it at any time.
                    • Downloads, Desktop and screenshots folders: to tell you when a download or screenshot is ready.
                    • Rewind: a list of today's songs, apps you opened, downloads, screenshots, things you copied and websites you visited in NotchBrowse, so you can get them back. You can turn it off or clear it in Settings → General.
                    • Audio capture: to control each app's volume, output and EQ. Sound is processed live and never recorded.
                    • Battery, CPU, memory, storage, Wi‑Fi, Bluetooth, brightness and Focus: to show status and live activities.
                    • Location: to find local weather. macOS also requires it to show your Wi‑Fi network's name.
                    You can turn any of these permissions off in System Settings → Privacy & Security. The matching feature will then stop working.
                    """),
            Section(heading: "3. What leaves your Mac",
                    body: """
                    • Weather: Notch asks Open‑Meteo (open-meteo.com) for the forecast. It sends either the city you type or your location rounded to about 1 km. Your exact location is never sent. Open‑Meteo's own privacy policy applies to those requests.
                    • NotchBrowse: like any web browser, the websites you visit receive your requests, and what you type that isn't a web address is sent to the search engine you chose in Settings (Google, DuckDuckGo or Bing). Their own privacy policies apply.
                    • Notch to Notch: other Macs running Notch on your local network can see your Mac's name. Messages and emoji you send go straight to the other Mac over your local network and never pass through the internet or any server. Notch to Notch can't send files.
                    """),
            Section(heading: "4. What's saved",
                    body: "Your settings, pinned apps, clipboard history, today's Rewind (replaced each day), per‑app audio settings, NotchBrowse history and a random ID used by Notch to Notch are saved in Brimly's preferences on your Mac. NotchBrowse keeps website cookies and data on your Mac, like Safari does; you can clear them in Settings → General. Files you download in NotchBrowse are saved to your Downloads folder. Notch to Notch messages are never saved. Deleting Brimly and its preferences removes all of this."),
            Section(heading: "5. Children",
                    body: "Brimly doesn't collect personal information from anyone, including children."),
            Section(heading: "6. Changes",
                    body: "If this policy changes, the new version will appear here with a new date."),
        ])

    static let terms = Doc(
        title: "Terms of Service",
        intro: "These terms apply when you use Brimly. By using Brimly, you agree to them.",
        sections: [
            Section(heading: "1. Using Brimly",
                    body: "Brimly is a free app for your personal use on your own Mac. You may use it for any lawful purpose."),
            Section(heading: "2. Notch to Notch",
                    body: "You are responsible for what you send to other people through Notch to Notch. Don't send anything illegal or harmful, and don't use it to spam or harass anyone. Messages go to everyone running Brimly on the same Wi‑Fi."),
            Section(heading: "3. NotchBrowse",
                    body: "Websites you open in NotchBrowse are run by other people, and their own terms apply. Brimly doesn't control or check their content, and you're responsible for what you download."),
            Section(heading: "4. Other services",
                    body: "Some features rely on other services and apps, such as Open‑Meteo for weather, and Music or Spotify for media. Their own terms apply, and Brimly isn't responsible for them being available or accurate."),
            Section(heading: "5. Your Mac's settings",
                    body: "Brimly can change things like volume, audio output, EQ, media playback and whether your microphone is muted when you ask it to. Always check you're muted or unmuted before you speak on a call. Live captions are made automatically and may be wrong, so don't rely on them where accuracy matters. Weather, system stats and other information are provided for convenience and may not always be exact."),
            Section(heading: "6. No warranty",
                    body: "Brimly is provided “as is”, without warranties of any kind. It may have bugs, and features may change or stop working."),
            Section(heading: "7. Limitation of liability",
                    body: "To the fullest extent allowed by law, the developer of Brimly isn't liable for any loss or damage from using, or not being able to use, Brimly. This includes lost data, missed notifications or meetings, and files received from others."),
            Section(heading: "8. Changes and ending",
                    body: "These terms may be updated, and the new version will appear here with a new date. You can stop using Brimly at any time by quitting and deleting it."),
        ])
}
