using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media.Imaging;
using static Brimly.Settings.Kit;

namespace Brimly.Settings;

/// First-run setup: Welcome, What Brimly does, Pick your features, Privacy settings, Done.
/// Windows asks for camera and microphone access in its own Settings, so the permissions step
/// links there instead of walking through macOS prompts.
public sealed class SetupWindow : Window
{
    static SetupWindow? open;
    readonly Grid root = new() { RequestedTheme = ElementTheme.Dark, Padding = new Thickness(36, 24, 36, 24), RowSpacing = 16 };
    readonly ContentControl body = new() { HorizontalContentAlignment = HorizontalAlignment.Stretch, VerticalContentAlignment = VerticalAlignment.Stretch };
    readonly StackPanel buttons = new() { Orientation = Orientation.Horizontal, Spacing = 10, HorizontalAlignment = HorizontalAlignment.Right };
    int step;
    const int Steps = 5;

    public static void Show()
    {
        try
        {
            if (open == null) { open = new SetupWindow(); open.Closed += (_, _) => open = null; }
            open.Activate();
            Native.ForceForeground(WinRT.Interop.WindowNative.GetWindowHandle(open));
        }
        catch (Exception e) { Log.Error("Setup window: " + e); }
    }

    SetupWindow()
    {
        Dress(this, "Welcome to Brimly", 720, 600);
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.Children.Add(body);
        Grid.SetRow(buttons, 1);
        root.Children.Add(buttons);
        Content = root;
        Closed += (_, _) => Finish(closedEarly: true);
        Go(0);
        Log.Info("Setup opened");
    }

    void Go(int s)
    {
        step = Math.Clamp(s, 0, Steps - 1);
        body.Content = step switch { 0 => Welcome(), 1 => WhatItDoes(), 2 => PickFeatures(), 3 => Privacy(), _ => Done() };
        if (body.Content is UIElement el) Ui.PopIn(el);
        buttons.Children.Clear();
        if (step > 0 && step < Steps - 1) buttons.Children.Add(Button("Back", () => Go(step - 1)));
        if (step < Steps - 1) buttons.Children.Add(Button(step == 0 ? "Get started" : "Continue", () => Go(step + 1), accent: true));
        else buttons.Children.Add(Button("Done", () => { Finish(false); Close(); }, accent: true));
    }

    void Finish(bool closedEarly)
    {
        if (Prefs.S.SetupDone) return;
        Prefs.S.SetupDone = true;
        Prefs.Save();
        Log.Info(closedEarly ? "Setup closed early" : "Setup finished");
    }

    static TextBlock Big(string s) => new() { Text = s, FontSize = 30, FontWeight = FontWeights.Bold, TextWrapping = TextWrapping.Wrap, HorizontalAlignment = HorizontalAlignment.Center, TextAlignment = TextAlignment.Center };
    static TextBlock Say(string s) => new() { Text = s, FontSize = 15, Foreground = Ui.B(C.W(0.7)), TextWrapping = TextWrapping.Wrap, HorizontalAlignment = HorizontalAlignment.Center, TextAlignment = TextAlignment.Center, MaxWidth = 560 };

    FrameworkElement Welcome()
    {
        var img = new Image { Width = 112, Height = 112, Source = new BitmapImage(new Uri(Path.Combine(AppContext.BaseDirectory, "Assets", "Brimly.png"))) };
        var s = new StackPanel { Spacing = 14, VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Center };
        s.Children.Add(img);
        s.Children.Add(Big("Welcome to Brimly"));
        s.Children.Add(Say("A notch for the top of your screen that actually does things: music, timers, files, a mirror, a browser and more."));
        s.Children.Add(Note("This is an early test build for Windows. Some features may not work yet. If something looks wrong, right-click the notch and choose “Save report”.", 0.5));
        return s;
    }

    FrameworkElement WhatItDoes()
    {
        var s = new StackPanel { Spacing = 10 };
        s.Children.Add(Big("What Brimly does"));
        var items = new (string glyph, Windows.UI.Color c, string title, string text)[]
        {
            (G.Up, C.Blue, "Move to the top", "Put your pointer on the notch at the top-middle of your screen to open it."),
            (G.Music, C.Pink, "Live activities", "Music, timers, downloads, charging and more pop out of the notch while they happen."),
            (G.Apps, C.Green, "Tools", "Clipboard history, a timer, a mirror, search, a browser, notes and more, one tap away."),
            (G.Settings, C.Gray, "Make it yours", "Change the shape, the look and what shows up in Settings. Find Brimly in the tray by the clock."),
        };
        var rows = items.Select(i => (FrameworkElement)Row(i.title, null, i.text, i.glyph, i.c)).ToArray();
        s.Children.Add(Section(null, rows));
        return Ui.Scroll(s);
    }

    FrameworkElement PickFeatures()
    {
        var s = new StackPanel { Spacing = 6 };
        s.Children.Add(Big("Pick your features"));
        s.Children.Add(Say("Everything is on to start. Turn off what you don't need. You can change this later in Settings → Features."));
        foreach (var (group, feats) in Features.Groups)
        {
            var rows = feats.Where(f => Features.NotOnWindows(f) == null)
                .Select(f => (FrameworkElement)Row(Features.Label(f), Switch(Prefs.S.IsOn(f), v => Prefs.S.Set(f, v)), Features.Blurb(f), Features.Icon(f), Features.Color(f))).ToArray();
            if (rows.Length > 0) s.Children.Add(Section(group, rows));
        }
        return Ui.Scroll(s);
    }

    FrameworkElement Privacy()
    {
        var s = new StackPanel { Spacing = 10 };
        s.Children.Add(Big("Privacy settings"));
        s.Children.Add(Say("Windows decides which apps may use your camera and microphone. If the Mirror stays black, or the mic doesn't show as in use, check these. Everything stays on your PC."));
        s.Children.Add(Section(null,
            Row("Camera", Button("Open", () => Services.Shell.Open("ms-settings:privacy-webcam")), "For the Mirror. Turn on “Let desktop apps access your camera”.", G.Camera, C.Green),
            Row("Microphone", Button("Open", () => Services.Shell.Open("ms-settings:privacy-microphone")), "For recording video in the Mirror. Brimly's mute button works without it.", G.Mic, C.Orange),
            Row("Location", Button("Open", () => Services.Shell.Open("ms-settings:privacy-location")), "Optional, for local weather. You can type a city in Settings instead.", G.Globe, C.Blue)));
        s.Children.Add(Note("Brimly also has an icon in the system tray (by the clock). Right-click it for Settings, “Save report” and Quit."));
        return Ui.Scroll(s);
    }

    FrameworkElement Done()
    {
        var s = new StackPanel { Spacing = 14, VerticalAlignment = VerticalAlignment.Center, HorizontalAlignment = HorizontalAlignment.Center };
        s.Children.Add(Big("You're all set"));
        s.Children.Add(Say("Move your pointer to the notch at the top of your screen to open it. You can change anything later in Settings."));
        return s;
    }
}
