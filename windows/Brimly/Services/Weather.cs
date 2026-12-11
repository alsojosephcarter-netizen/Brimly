using System.Globalization;
using System.Net.Http;
using System.Text.Json;
using Brimly.Notch;
using Windows.Devices.Geolocation;

namespace Brimly.Services;

/// Weather from Open-Meteo (free, no account), same as the Mac. The location comes from Windows
/// (rounded to about 1 km before it's sent) or from a city typed in Settings.
public sealed class Weather
{
    public static Weather Shared { get; } = new();
    public sealed record Current(double Temp, int Code, bool IsDay);
    public sealed record Hour(DateTime Time, double Temp, int Code);
    public sealed record Day(DateTime Date, double High, double Low, int Code);

    public Current? Now;
    public double? FeelsLike;
    public string Place = "";
    public double High, Low;
    public List<Hour> Hours = new();
    public List<Day> Days = new();
    public string? Error;
    DateTime? updated;
    bool loading;
    public static readonly HttpClient Http = new() { Timeout = TimeSpan.FromSeconds(20), DefaultRequestHeaders = { { "User-Agent", "Brimly-Windows" } } };

    public async void Refresh(bool force = false)
    {
        if (!force && updated is DateTime u && (DateTime.Now - u).TotalMinutes < 10) return;
        if (loading && !force) return;
        loading = true;
        try
        {
            double lat, lon;
            var city = Prefs.S.WeatherCity.Trim();
            if (city.Length > 0)
            {
                var url = "https://geocoding-api.open-meteo.com/v1/search?count=1&name=" + Uri.EscapeDataString(city);
                using var doc = JsonDocument.Parse(await Http.GetStringAsync(url));
                if (!doc.RootElement.TryGetProperty("results", out var res) || res.GetArrayLength() == 0) { Fail($"Couldn't find “{city}”"); return; }
                var first = res[0];
                lat = first.GetProperty("latitude").GetDouble(); lon = first.GetProperty("longitude").GetDouble();
                Place = first.TryGetProperty("name", out var n) ? n.GetString() ?? city : city;
            }
            else
            {
                var access = await Geolocator.RequestAccessAsync();
                if (access != GeolocationAccessStatus.Allowed) { Fail("Turn on location for desktop apps in Windows Settings, or type a city in Brimly Settings"); return; }
                var g = new Geolocator { DesiredAccuracy = PositionAccuracy.Default };
                var pos = await g.GetGeopositionAsync(TimeSpan.FromMinutes(30), TimeSpan.FromSeconds(15));
                lat = pos.Coordinate.Point.Position.Latitude; lon = pos.Coordinate.Point.Position.Longitude;
                Place = await PlaceName(lat, lon);
            }
            await Fetch(lat, lon);
            Checks.Set("Weather", "ok");
        }
        catch (Exception e) { Fail("Weather isn't available right now"); Log.Warn("Weather: " + e.Message); }
        finally { loading = false; }
    }

    void Fail(string msg)
    {
        Error = msg;
        loading = false;
        Checks.Set("Weather", msg);
        NotchModel.Shared?.Notify();
    }

    /// The Mac names your town with Apple's geocoder. Windows' equivalent needs a paid Maps key,
    /// so without a typed city the place just says "Near you" (and the location isn't sent anywhere else).
    static Task<string> PlaceName(double lat, double lon) => Task.FromResult("Near you");

    async Task Fetch(double lat, double lon)
    {
        string R(double v) => Math.Round(v, 2).ToString(CultureInfo.InvariantCulture);
        var url = "https://api.open-meteo.com/v1/forecast?latitude=" + R(lat) + "&longitude=" + R(lon) +
                  "&current=temperature_2m,apparent_temperature,weather_code,is_day&hourly=temperature_2m,weather_code" +
                  "&daily=temperature_2m_max,temperature_2m_min,weather_code&forecast_hours=12&forecast_days=7&timezone=auto" +
                  "&temperature_unit=" + (Prefs.S.Fahrenheit ? "fahrenheit" : "celsius");
        using var doc = JsonDocument.Parse(await Http.GetStringAsync(url));
        var root = doc.RootElement;
        var cur = root.GetProperty("current");
        var hours = new List<Hour>();
        if (root.TryGetProperty("hourly", out var h))
        {
            var t = h.GetProperty("time"); var tp = h.GetProperty("temperature_2m"); var c = h.GetProperty("weather_code");
            for (int i = 0; i < Math.Min(t.GetArrayLength(), Math.Min(tp.GetArrayLength(), c.GetArrayLength())); i++)
                if (DateTime.TryParse(t[i].GetString(), CultureInfo.InvariantCulture, DateTimeStyles.None, out var d) && tp[i].ValueKind == JsonValueKind.Number)
                    hours.Add(new Hour(d, tp[i].GetDouble(), c[i].GetInt32()));
        }
        var days = new List<Day>();
        if (root.TryGetProperty("daily", out var dd))
        {
            var t = dd.GetProperty("time"); var hi = dd.GetProperty("temperature_2m_max"); var lo = dd.GetProperty("temperature_2m_min"); var c = dd.GetProperty("weather_code");
            for (int i = 0; i < t.GetArrayLength(); i++)
                if (DateTime.TryParse(t[i].GetString(), CultureInfo.InvariantCulture, DateTimeStyles.None, out var d) && hi[i].ValueKind == JsonValueKind.Number)
                    days.Add(new Day(d, hi[i].GetDouble(), lo[i].GetDouble(), c[i].GetInt32()));
        }
        Now = new Current(cur.GetProperty("temperature_2m").GetDouble(), cur.GetProperty("weather_code").GetInt32(), cur.GetProperty("is_day").GetInt32() == 1);
        FeelsLike = cur.TryGetProperty("apparent_temperature", out var fl) && fl.ValueKind == JsonValueKind.Number ? fl.GetDouble() : null;
        Hours = hours; Days = days;
        if (days.Count > 0) { High = days[0].High; Low = days[0].Low; }
        Error = null;
        updated = DateTime.Now;
        NotchModel.Shared?.Notify();
    }

    /// WMO weather codes → icons, colours and words (WeatherService.symbol / words).
    public static string Symbol(int code, bool day) => code switch
    {
        0 => day ? "☀️" : "🌙", 1 or 2 => day ? "⛅" : "☁️", 3 => "☁️", 45 or 48 => "🌫️",
        >= 51 and <= 57 => "🌦️", >= 61 and <= 67 => "🌧️", (>= 71 and <= 77) or 85 or 86 => "🌨️",
        >= 80 and <= 82 => "🌧️", >= 95 and <= 99 => "⛈️", _ => "☁️",
    };
    public static Windows.UI.Color Tint(int code) => code switch { 0 => C.Yellow, 1 or 2 => C.Yellow, >= 95 => C.Purple, _ => C.Cyan };
    public static string Describe(int code) => code switch
    {
        0 => "Clear", 1 => "Mostly clear", 2 => "Partly cloudy", 3 => "Cloudy", 45 or 48 => "Fog",
        >= 51 and <= 57 => "Drizzle", >= 61 and <= 67 => "Rain", >= 71 and <= 77 => "Snow",
        >= 80 and <= 82 => "Showers", 85 or 86 => "Snow showers", >= 95 and <= 99 => "Thunderstorms", _ => "—",
    };
    public static string Deg(double? v) => v is double d ? $"{Math.Round(d)}°" : "--";
}
