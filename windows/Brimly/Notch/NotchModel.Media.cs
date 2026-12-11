namespace Brimly.Notch;

public sealed partial class NotchModel
{
    public string? PlayerId;
    public double Volume = 50;

    /// While Notch Player has something loaded, the notch's media (pill, Media page, widgets) shows it.
    public void ApplyNotchPlayer()
    {
        var np = Services.NotchPlayer.Shared;
        if (np.Current is { } c)
        {
            Player = Services.NotchPlayer.Name; PlayerId = null;
            Title = c.Name; Artist = Services.NotchPlayer.Name;
            IsPlaying = np.Playing; Duration = c.Duration; Position = np.Position; PolledAt = DateTime.Now;
            Artwork = np.Artwork; CanSeek = true;
        }
        Notify();
    }
}
