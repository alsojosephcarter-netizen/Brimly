using Windows.UI;

namespace Brimly;

/// The Mac app's SwiftUI colours, in their dark-mode shades (the notch is always dark).
public static class C
{
    static Color Rgb(byte r, byte g, byte b, byte a = 255) => Color.FromArgb(a, r, g, b);
    public static readonly Color Black = Rgb(0, 0, 0);
    public static readonly Color White = Rgb(255, 255, 255);
    public static readonly Color Red = Rgb(255, 69, 58);
    public static readonly Color Orange = Rgb(255, 159, 10);
    public static readonly Color Yellow = Rgb(255, 214, 10);
    public static readonly Color Green = Rgb(48, 209, 88);
    public static readonly Color Mint = Rgb(99, 230, 226);
    public static readonly Color Teal = Rgb(64, 200, 224);
    public static readonly Color Cyan = Rgb(100, 210, 255);
    public static readonly Color Blue = Rgb(10, 132, 255);
    public static readonly Color Indigo = Rgb(94, 92, 230);
    public static readonly Color Purple = Rgb(191, 90, 242);
    public static readonly Color Pink = Rgb(255, 55, 95);
    public static readonly Color Gray = Rgb(142, 142, 147);
    public static readonly Color ClaudeOrange = Rgb(217, 120, 87);
    public static readonly Color WispPurple = Rgb(158, 133, 255);
    public static readonly Color Clear = Rgb(0, 0, 0, 0);

    public static Color A(Color c, double opacity) => Color.FromArgb((byte)Math.Clamp(c.A * opacity, 0, 255), c.R, c.G, c.B);
    public static Color W(double opacity) => A(White, opacity);
    public static Color Hex(string hex)
    {
        hex = hex.TrimStart('#');
        if (hex.Length != 6) return White;
        return Rgb(Convert.ToByte(hex[..2], 16), Convert.ToByte(hex.Substring(2, 2), 16), Convert.ToByte(hex.Substring(4, 2), 16));
    }
    public static string ToHex(Color c) => $"#{c.R:X2}{c.G:X2}{c.B:X2}";
}

/// Segoe Fluent Icons (Windows 11) / Segoe MDL2 Assets (Windows 10) glyphs standing in for the
/// Mac's SF Symbols. Where Windows has no matching icon, an emoji is used instead (see Ui.Icon).
public static class G
{
    public const string Play = "", Pause = "", Next = "", Previous = "";
    public const string Settings = "", Search = "", Globe = "", Clipboard = "";
    public const string Timer = "", Clock = "", Apps = "", Mic = "", MicOff = "";
    public const string Camera = "", Video = "", Volume = "", Mute = "", Volume1 = "";
    public const string Brightness = "", Battery = "", Charging = "", Plug = "";
    public const string Wifi = "", WifiOff = "", Ethernet = "", Bluetooth = "", Headphones = "";
    public const string Usb = "", Eject = "", Download = "", Screenshot = "", Copy = "";
    public const string Display = "", Moon = "", Calendar = "", Checklist = "", Bell = "";
    public const string Phone = "", Lock = "", Unlock = "", Sparkle = "", Note = "";
    public const string Eyedropper = "", Speed = "", History = "", Captions = "", Cloud = "";
    public const string Sliders = "", Cpu = "", Back = "", Forward = "", Up = "", Down = "";
    public const string Close = "", Check = "", Add = "", Delete = "", Send = "", Refresh = "";
    public const string Pin = "", Unpin = "", Link = "", Open = "", Folder = "", Music = "";
    public const string Radio = "", Warning = "", Stop = "", Record = "", Chat = "", Code = "";
    public const string Cursor = "", Hand = "", Stopwatch = "", Drop = "", Coffee = "", Star = "";
    public const string Document = "", Photo = "", Film = "", Save = "", Info = "", Power = "";
    public const string Library = "", Shuffle = "", Fullscreen = "", Expand = "", Shrink = "";
}
