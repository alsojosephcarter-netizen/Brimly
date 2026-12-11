using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Brimly.Notch;
using Brimly.Services;
using static Brimly.Settings.Kit;

namespace Brimly.Settings;

/// Settings: the same six tabs as the Mac (General, Features, AI, Fun, Theme, Legal).
public sealed class SettingsWindow : Window
{
    static SettingsWindow? open;
    readonly NavigationView nav;
    readonly Grid root = new() { RequestedTheme = ElementTheme.Dark };

    public static void Show(string tab = "General")
    {
        try
        {
            if (open == null) { open = new SettingsWindow(); open.Closed += (_, _) => open = null; }
            open.Go(tab);
            open.Activate();
            Native.ForceForeground(WinRT.Interop.WindowNative.GetWindowHandle(open));
        }
        catch (Exception e) { Log.Error("Settings window: " + e); }
    }

    SettingsWindow()
    {
        Dress(this, "Brimly Settings", 760, 640);
        nav = new NavigationView
        {
            PaneDisplayMode = NavigationViewPaneDisplayMode.Left, IsBackButtonVisible = NavigationViewBackButtonVisible.Collapsed,
            IsSettingsVisible = false, OpenPaneLength = 190, IsPaneToggleButtonVisible = false,
        };
        foreach (var (name, glyph) in new[] { ("General", G.Settings), ("Features", G.Sliders), ("AI", G.Sparkle), ("Fun", G.Star), ("Theme", G.Display), ("Legal", G.Document) })
            nav.MenuItems.Add(new NavigationViewItem { Content = name, Tag = name, Icon = new FontIcon { Glyph = glyph, FontFamily = Ui.IconFont } });
        nav.SelectionChanged += (_, e) => { if (e.SelectedItem is NavigationViewItem i) Build((string)i.Tag); };
        root.Children.Add(nav);
        Content = root;
    }

    void Go(string tab)
    {
        foreach (var o in nav.MenuItems)
            if (o is NavigationViewItem i && (string)i.Tag == tab) { nav.SelectedItem = i; Build(tab); return; }
    }

    void Build(string tab)
    {
        try
        {
            nav.Content = tab switch
            {
                "Features" => FeaturesTab(), "AI" => AiTab(), "Fun" => FunTab(), "Theme" => ThemeTab(), "Legal" => LegalTab(), _ => GeneralTab(),
            };
        }
        catch (Exception e) { Log.Error($"Settings {tab}: {e}"); nav.Content = Page(Note("This tab failed to load: " + e.Message)); }
    }

    /// Redraws the AI tab after a change (connecting an agent, picking a model…).
    void Rebuild() => DispatcherQueue.TryEnqueue(() => Build("AI"));

    static Prefs P => Prefs.S;
    static void Save() => Prefs.Save();

    // ---------- General ----------
    FrameworkElement GeneralTab()
    {
        var widgetChoices = Enum.GetValues<WidgetKind>();
        string WName(WidgetKind k) => k switch { WidgetKind.Calendar => "Date", WidgetKind.Reminders => "Reminders (not on Windows)", WidgetKind.System => "System", WidgetKind.None => "None", _ => k.ToString() };
        var city = new TextBox { PlaceholderText = "Automatic", Text = P.WeatherCity, MinWidth = 200 };
        city.LostFocus += (_, _) => { P.WeatherCity = city.Text.Trim(); Save(); Services.Weather.Shared.Refresh(); };

        var parts = new List<FrameworkElement>
        {
            Section("Widgets",
                Row("Left widget", Choice(P.LeftWidget, widgetChoices, WName, v => { P.LeftWidget = v; Save(); })),
                Row("Right widget", Choice(P.RightWidget, widgetChoices, WName, v => { P.RightWidget = v; Save(); }))),
            Note("Shown beside the closed notch. Calendar and Reminders can't be read on Windows, so the calendar widget shows the date only."),
            Section("Weather",
                Row("Location", city),
                Row("Use °F", Switch(P.Fahrenheit, v => { P.Fahrenheit = v; Save(); }))),
            Section("NotchBrowse",
                Row("Search with", Choice(P.SearchEngine, Enum.GetValues<SearchEngine>(), e => e.ToString(), v => { P.SearchEngine = v; Save(); })),
                Row("Open in your default browser instead", Switch(P.BrowseInDefault, v => { P.BrowseInDefault = v; Save(); }))),
            Section("Rewind",
                Row("Keep a Rewind of today", Switch(P.Rewind, v => P.Set(Feature.Rewind, v)), "Songs, apps, downloads, screenshots and copies from today."),
                Row("Clear today's Rewind", Button("Clear", () => Services.Rewind.Shared.Clear()))),
            Section("App",
                Row("Open at login", Switch(Services.Startup.Enabled, v => { Services.Startup.Enabled = v; P.OpenAtLogin = v; Save(); })),
                Row("Show the notch on", Choice(P.Screen, Enum.GetValues<ScreenChoice>(), s => s == ScreenChoice.Main ? "Main screen" : "Screen with the mouse", v => { P.Screen = v; Save(); })),
                Row("Hide when a game or video is full screen", Switch(P.HideInFullScreen, v => { P.HideInFullScreen = v; Save(); })),
                Row("Run setup again", Button("Open setup", () => SetupWindow.Show()))),
        };

        parts.Add(Heading("Live activities"));
        parts.Add(Note("What can pop out of the notch. Greyed-out ones aren't possible on Windows.", 0.55));
        foreach (var (group, kinds) in Activities.Groups)
        {
            var rows = kinds.Select(k =>
            {
                var why = Activities.NotOnWindows(k);
                return (FrameworkElement)Row(Activities.Label(k), Switch(why == null && P.IsOn(k), v => P.Set(k, v), why == null), why, Activities.Icon(k), why == null ? C.Blue : C.Gray);
            }).ToArray();
            parts.Add(Section(group, rows));
        }

        var reportNote = Note("");
        parts.Add(Section("Testing",
            Row("Save report", Button("Save to Desktop", () =>
            {
                var path = Report.SaveToDesktop();
                reportNote.Text = path != null ? $"Saved {Path.GetFileName(path)} on your Desktop. Send that file back to the developer." : "Couldn't save the report. See the log folder.";
            }, accent: true), "Writes a text file with Brimly's version, Windows version, screens, settings switches and recent log. No personal data."),
            Row("Open the log folder", Button("Open", () => Services.Shell.Open(Log.Dir))),
            Row("Quit Brimly", Button("Quit", App.Quit))));
        parts.Add(reportNote);
        parts.Add(Note($"Brimly {Report.Version} for Windows (test build). {Report.WindowsVersion()}."));
        return Page(parts.ToArray());
    }

    // ---------- Features ----------
    FrameworkElement FeaturesTab()
    {
        var parts = new List<FrameworkElement>
        {
            Note("Turn off anything you don't use. Turning something off stops it, not just its button.", 0.7),
            Section(null,
                Row("Everything", new StackPanel
                {
                    Orientation = Orientation.Horizontal, Spacing = 8,
                    Children = { Button("All on", () => { P.SetAll(true); Build("Features"); }), Button("All off", () => { P.SetAll(false); Build("Features"); }) },
                })),
        };
        foreach (var (group, feats) in Features.Groups)
        {
            var rows = feats.Select(f =>
            {
                var why = Features.NotOnWindows(f);
                var sub = why ?? Features.Blurb(f);
                return (FrameworkElement)Row(Features.Label(f), Switch(why == null && P.IsOn(f), v => P.Set(f, v), why == null), sub, Features.Icon(f), why == null ? Features.Color(f) : C.Gray);
            }).ToArray();
            parts.Add(Section(group, rows));
        }
        return Page(parts.ToArray());
    }

    // ---------- AI ----------
    FrameworkElement AiTab()
    {
        var tools = Enum.GetValues<AITool>();
        return Page(
            Section("AI button",
                Row("Show the AI button", Switch(P.ShowAIButton, v => P.Set(Feature.Ai, v)), "On the home row of the open notch."),
                Row("The AI button opens", Choice(P.AiTool, tools, Names.Of, v => { P.AiTool = v; Save(); NotchModel.Shared?.Notify(); }))),
            ClaudeSection(),
            CursorSection(),
            Section("Codex",
                Row("Codex", null, ClaudeHub.FindTool("codex") == null ? "Not installed on this PC" : "Installed ✓ · the AI button can start Codex tasks in a terminal.")),
            WispSection());
    }

    FrameworkElement ClaudeSection()
    {
        var hub = ClaudeHub.Shared;
        return Section("Claude Code",
            Row("Show Claude Code sessions in the notch", Switch(hub.Installed, v => { hub.SetConnected(v); Rebuild(); }),
                "Adds a small hook to Claude Code's settings (.claude\\settings.json in your user folder); a backup is saved first. See what it's doing and tap Allow / Deny in the notch."),
            Row("Claude Code", null, ClaudeHub.FindTool("claude") == null ? "Not found on this PC (the hook still works once you install it)." : "Installed ✓"));
    }

    FrameworkElement CursorSection()
    {
        var hub = ClaudeHub.Shared;
        return Section("Cursor",
            Row("Show Cursor's agent in the notch", Switch(hub.CursorInstalled, v => { hub.SetCursorConnected(v); Rebuild(); }),
                "Adds a small hook to Cursor (.cursor\\hooks.json in your user folder); a backup is saved first. Restart Cursor afterwards."),
            Row("Ask me in the notch before Cursor runs commands", Switch(hub.CursorGate, v => hub.CursorGate = v, hub.CursorInstalled), null));
    }

    FrameworkElement WispSection()
    {
        var w = WispEngine.Shared;
        w.Prepare();
        var spec = w.Spec;
        var models = WispModel.All;
        string status = w.State switch
        {
            WispState.Ready => "Ready ✓", WispState.Loading => $"Loading {(int)(w.Progress * 100)}%", WispState.NotDownloaded => "Not downloaded yet",
            WispState.Failed => w.Problem, _ => "Checking…",
        };
        var buttons = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
        if (w.State is WispState.NotDownloaded or WispState.Failed) buttons.Children.Add(Button(w.State == WispState.Failed ? "Try again" : "Download", () => { w.Load(); Rebuild(); }));
        if (w.Downloaded.Contains(w.ModelId)) buttons.Children.Add(Button("Delete download", () => { w.Delete(w.ModelId); Ui.Delay(1, Rebuild); }));
        return Section("WispAI",
            Row("Model", Choice(spec, models, m => $"{m.Tier} · {m.Name}{(w.Downloaded.Contains(m.Id) ? "  ✓" : "")}", m => { w.ModelId = m.Id; Rebuild(); }), null),
            Row("About", null, spec.About + (spec.TooBig ? $" It may not fit this PC's {Math.Round(WispModel.PcMemoryGB)} GB of memory." : "")),
            Row("Size", null, $"Download {spec.Download} · needs {spec.Memory} of memory while it runs"),
            Row("Status", buttons, status),
            Row("Chats", Button("Clear all chats", () => { w.ClearChats(); }), "Chats are only saved on this PC."),
            Row("", null, "WispAI runs a language model on this PC's graphics card through WebGPU in Microsoft Edge WebView2, the same way the WispAI web app does. The model downloads once from Hugging Face; after that, chats work offline and never leave your PC."));
    }

    // ---------- Fun ----------
    FrameworkElement FunTab()
    {
        var why = Features.NotOnWindows(Feature.Gestures);
        return Page(
            Section("Notch",
                Row("Notch eyes", Switch(P.NotchEyes, v => P.Set(Feature.Eyes, v)), "Two little eyes in the closed notch follow your mouse."),
                Row("Notch pet", Switch(P.NotchPet, v => { P.NotchPet = v; Save(); }, P.IsOn(Feature.Pet)), P.IsOn(Feature.Pet) ? "A small friend who lives behind the notch." : "Turned off in Features.")),
            Section("Hand gestures",
                Row("Hand gestures", Switch(false, _ => { }, false), why ?? "Not available on Windows.")),
            Section("Live captions",
                Row("Live captions", Button("Open", Services.Captions.Open), Services.Captions.Available
                    ? "Opens Windows' own Live Captions: subtitles for anything your PC plays. Made on this PC; nothing is saved."
                    : "Needs Windows 11 (version 22H2 or later).")),
            BreakSection(),
            Note("Only counts time you're actually at your PC. Waits while the mic or camera is in use or something is full screen, and starts over after you've been away for 5 minutes. ✓ dismisses a reminder, ↻ snoozes it for 10 minutes."));
    }

    static FrameworkElement BreakSection()
    {
        if (!P.IsOn(Feature.Breaks)) return Section("Break reminders", Row("Break reminders", null, "Turned off in Features."));
        var b = Services.Breaks.Shared;
        var rows = Enum.GetValues<Services.BreakKind>().Select(k =>
        {
            var controls = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8 };
            controls.Children.Add(Choice(b.S[k].Minutes, Services.Breaks.Choices, m => m < 60 ? $"Every {m} min" : m == 60 ? "Every hour" : $"Every {m / 60.0:0.#} hours", m => b.Set(k, minutes: m)));
            controls.Children.Add(Switch(b.S[k].On, v => b.Set(k, on: v)));
            return (FrameworkElement)Row(Services.Breaks.Label(k), controls, null, Services.Breaks.Icon(k), Services.Breaks.Color(k));
        }).ToList();
        rows.Add(Row("Try one now", Button("Show", () => b.Remind(Services.BreakKind.Water))));
        return Section("Break reminders", rows.ToArray());
    }

    // ---------- Theme ----------
    FrameworkElement ThemeTab()
    {
        return Page(
            Section("Style",
                Row("Shape", Choice(P.Style, Enum.GetValues<NotchStyle>(), Names.Of, v => { P.Style = v; Save(); })),
                Row("Length", Choice(P.Length, Enum.GetValues<NotchLength>(), l => l.ToString(), v => { P.Length = v; Save(); }))),
            Note("Most Windows PCs have no camera notch, so Brimly draws one. Top Bar is a black bar across the top that windows sit below."),
            Section("Theme",
                Row("Look", Choice(P.Theme, Enum.GetValues<NotchTheme>(), Names.Of, v => { P.Theme = v; Save(); }))),
            Note("On Windows, Frosted and Liquid Glass are see-through tints. Windows can't blur what's behind the notch the way macOS does."),
            Section("Motion",
                Row("Reduce motion", Switch(P.ReduceMotion, v => { P.ReduceMotion = v; Save(); }), "Fewer bounces and slides.")));
    }

    // ---------- Legal ----------
    FrameworkElement LegalTab()
    {
        var body = new StackPanel { Spacing = 4 };
        void ShowDoc(Legal.Doc d)
        {
            body.Children.Clear();
            body.Children.Add(new TextBlock { Text = d.Title, FontSize = 22, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Margin = new Thickness(0, 12, 0, 2) });
            body.Children.Add(Note("Last updated " + Legal.Updated));
            body.Children.Add(new TextBlock { Text = d.Intro, TextWrapping = TextWrapping.Wrap, Margin = new Thickness(0, 12, 0, 0), IsTextSelectionEnabled = true });
            foreach (var s in d.Sections)
            {
                body.Children.Add(new TextBlock { Text = s.Heading, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold, Margin = new Thickness(0, 14, 0, 2) });
                body.Children.Add(new TextBlock { Text = s.Body, TextWrapping = TextWrapping.Wrap, Foreground = Ui.B(C.W(0.8)), IsTextSelectionEnabled = true });
            }
        }
        var picker = Choice(0, new[] { 0, 1 }, i => i == 0 ? "Privacy Policy" : "Terms of Service", i => ShowDoc(i == 0 ? Legal.Privacy : Legal.Terms));
        picker.Margin = new Thickness(0, 14, 0, 0);
        ShowDoc(Legal.Privacy);
        return Page(picker, body);
    }
}
