namespace Brimly.Settings;

/// The Privacy Policy and Terms of Service, adapted from Legal.swift to what the Windows version does.
public static class Legal
{
    public sealed record Section(string Heading, string Body);
    public sealed record Doc(string Title, string Intro, Section[] Sections);

    public const string Updated = "December 11, 2026";

    public static readonly Doc Privacy = new("Privacy Policy",
        "Brimly is built to keep your information on your PC. There are no accounts, no ads, no analytics and no tracking. This policy explains what Brimly uses, why, and where it goes.",
        new[]
        {
            new Section("1. What we collect", "Nothing. The developer of Brimly does not run any servers and never receives your data. Everything Brimly shows you is read on your PC and stays on your PC, except for the few cases listed under “What leaves your PC” below."),
            new Section("2. What Brimly uses on your PC", string.Join("\n", new[]
            {
                "• Camera: for Mirror. Video is shown live. Nothing is saved unless you press the photo or record button. Then it goes to Pictures › Brimly or Videos › Brimly, on your PC only.",
                "• Microphone and camera status: to show when they're in use. Brimly reads Windows' privacy records of which apps use them, not what they capture.",
                "• Microphone mute: when you tap the mute button, Brimly mutes every microphone on your PC, and unmutes them when you tap again or quit Brimly. It never listens to the microphone.",
                "• Live captions: Brimly opens Windows' own Live Captions. Brimly doesn't see the captions.",
                "• Media: to show and control what's playing, using Windows' media controls.",
                "• Clipboard: to keep a short history of things you copy. It's saved on your PC only, and you can clear it at any time.",
                "• Downloads and screenshots folders: to tell you when a download or screenshot is ready.",
                "• Rewind: a list of today's songs, apps you opened, downloads, screenshots, things you copied and websites you visited in NotchBrowse. You can turn it off or clear it in Settings → General.",
                "• Per‑app volume: Brimly changes each app's volume with Windows' audio mixer. Sound is never recorded.",
                "• Battery, CPU, memory, storage, Wi‑Fi, Bluetooth and drives: to show status and live activities.",
                "• Search: Brimly asks Windows Search for files and apps on your PC.",
                "• The report file: “Save report” writes a text file to your Desktop with Brimly's version, your Windows version, screen sizes, your settings switches and Brimly's log. It doesn't contain song titles, messages, clipboard text, notes or file names. It only leaves your PC if you send it to someone.",
            })),
            new Section("3. What leaves your PC", string.Join("\n", new[]
            {
                "• Weather: Brimly asks Open‑Meteo (open-meteo.com) for the forecast, sending either the city you type or your approximate location. Open‑Meteo's privacy policy applies.",
                "• Currency conversion in Search: Brimly downloads exchange rates from frankfurter.dev. It doesn't send what you typed.",
                "• Speed test: Brimly downloads and uploads test data with Cloudflare (speed.cloudflare.com). Cloudflare's privacy policy applies.",
                "• WispAI: the AI model is downloaded once from Hugging Face and then runs on your PC. What you type to WispAI never leaves your PC.",
                "• NotchBrowse: like any web browser, websites you visit receive your requests, and searches go to the search engine you chose. Their privacy policies apply.",
                "• Notch to Notch: other computers running Brimly on your local network can see your PC's name. Messages go straight to the other computer over your local network and never pass through the internet.",
            })),
            new Section("4. What's saved", "Your settings, pinned apps, clipboard history, today's Rewind, notes, NotchBrowse history and a random ID used by Notch to Notch are saved in %LOCALAPPDATA%\\Brimly on your PC. Uninstalling Brimly and deleting that folder removes them."),
            new Section("5. Children", "Brimly doesn't collect personal information from anyone, including children."),
            new Section("6. Changes", "If this policy changes, the new version will appear here with a new date."),
        });

    public static readonly Doc Terms = new("Terms of Service",
        "These terms apply when you use Brimly. By using Brimly, you agree to them.",
        new[]
        {
            new Section("1. Using Brimly", "Brimly is a free app for your personal use on your own PC. You may use it for any lawful purpose. It's open source under the GPL‑3.0 licence."),
            new Section("2. Notch to Notch", "You are responsible for what you send through Notch to Notch. Don't send anything illegal or harmful, and don't use it to spam or harass anyone. Messages go to everyone running Brimly on the same network."),
            new Section("3. NotchBrowse", "Websites you open in NotchBrowse are run by other people, and their own terms apply. Brimly doesn't control or check their content, and you're responsible for what you download."),
            new Section("4. Other services", "Some features rely on other services, such as Open‑Meteo for weather and Cloudflare for the speed test. Their own terms apply, and Brimly isn't responsible for them being available or accurate."),
            new Section("5. Your PC's settings", "Brimly can change things like volume, media playback and whether your microphone is muted when you ask it to. Always check you're muted or unmuted before you speak on a call."),
            new Section("6. Test builds", "The Windows version of Brimly is new and hasn't been fully tested on real PCs yet. Features may not work, or may work differently from the Mac version."),
            new Section("7. No warranty", "Brimly is provided “as is”, without warranties of any kind. It may have bugs, and features may change or stop working."),
            new Section("8. Limitation of liability", "To the fullest extent allowed by law, the developer of Brimly isn't liable for any loss or damage from using, or not being able to use, Brimly."),
            new Section("9. Changes and ending", "These terms may be updated, and the new version will appear here with a new date. You can stop using Brimly at any time by quitting and uninstalling it."),
        });
}
