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
