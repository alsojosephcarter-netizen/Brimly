using Brimly.Notch;

namespace Brimly.Pages;

/// Which screen each page of the notch shows.
public static class Pages
{
    public static NotchPage Create(Page p, NotchModel m)
    {
        NotchPage page = p switch
        {
            Page.Home => new HomePage(),
            Page.Media => new MediaPage(),
            Page.Clipboard => new ClipboardPage(),
            Page.System => new SystemPage(),
            Page.Timer => new TimerPage(),
            Page.Apps => new AppsPage(),
            Page.Weather => new WeatherPage(),
            Page.Notes => new NotesPage(),
            Page.Colors => new ColorsPage(),
            Page.Rewind => new RewindPage(),
            Page.Volume => new VolumePage(),
            Page.Speed => new SpeedPage(),
            Page.Search => new SearchPage(),
            Page.Mirror => new MirrorPage(),
            Page.Browse => new BrowsePage(),
            Page.Nearby => new NearbyPage(),
            Page.Player => new PlayerPage(),
            Page.Claude => new ClaudePage(),
            _ => new MissingPage(Title(p)),
        };
        page.Attach(m);
        return page;
    }

    public static string Title(Page p) => p switch
    {
        Page.Browse => "NotchBrowse", Page.Player => "Notch Player", Page.Nearby => "Notch to Notch", Page.Claude => "AI",
        Page.Colors => "Colour picker", Page.Speed => "Speed test", Page.Volume => "Volume", _ => p.ToString(),
    };
}
