using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Media;
using Windows.UI;

namespace Osmium.App.Services;

internal static class AccentResources
{
    public static Color FromArgb(uint argb) => Color.FromArgb(255, (byte)(argb >> 16), (byte)(argb >> 8), (byte)argb);

    public static uint ToArgb(Color color) => 0xff000000u | (uint)color.R << 16 | (uint)color.G << 8 | color.B;

    public static ResourceDictionary Create(Color seed)
    {
        var resources = new ResourceDictionary();
        resources.ThemeDictionaries["Light"] = Build(seed, dark: false);
        resources.ThemeDictionaries["Dark"] = Build(seed, dark: true);
        return resources;
    }

    private static ResourceDictionary Build(Color seed, bool dark)
    {
        var colors = new ResourceDictionary();
        Color accent = ReadableAccent(seed, dark);
        Color text = dark ? Microsoft.UI.Colors.Black : Microsoft.UI.Colors.White;
        colors["SystemAccentColor"] = seed;
        for (int i = 1; i <= 3; i++)
        {
            colors[$"SystemAccentColorLight{i}"] = Mix(seed, 255, 0.15 * i);
            colors[$"SystemAccentColorDark{i}"] = Mix(seed, 0, 0.15 * i);
        }
        colors["OsmiumAccentColor"] = accent;
        colors["OsmiumSidebarAccentColor"] = accent;

        void Brush(string key, Color color, double opacity = 1) =>
            colors[key] = new SolidColorBrush(color) { Opacity = opacity };

        Brush("OsmiumAccentBrush", accent);
        Brush("OsmiumBrandBrush", accent);
        Brush("AccentTextFillColorPrimaryBrush", accent);
        Brush("AccentTextFillColorSecondaryBrush", accent, 0.9);
        Brush("AccentTextFillColorTertiaryBrush", accent, 0.8);
        Brush("AccentFillColorSelectedTextBackgroundBrush", accent);
        Brush("TextOnAccentFillColorPrimaryBrush", text);
        Brush("TextOnAccentFillColorSecondaryBrush", text, 0.8);
        foreach (string role in new[] { "AccentFillColor", "AccentAAFillColor" })
        {
            Brush(role + "DefaultBrush", accent);
            Brush(role + "SecondaryBrush", accent, 0.9);
            Brush(role + "TertiaryBrush", accent, 0.8);
        }
        return colors;
    }

    private static Color Mix(Color source, byte target, double amount)
    {
        byte Channel(byte value) => (byte)Math.Round(value + (target - value) * amount);
        return Color.FromArgb(255, Channel(source.R), Channel(source.G), Channel(source.B));
    }

    private static Color ReadableAccent(Color seed, bool dark)
    {
        static double Linear(double channel)
        {
            double value = channel / 255;
            return value <= 0.04045 ? value / 12.92 : Math.Pow((value + 0.055) / 1.055, 2.4);
        }

        Color color = seed;
        for (int step = 1; step <= 32; step++)
        {
            double luminance = 0.2126 * Linear(color.R) + 0.7152 * Linear(color.G) + 0.0722 * Linear(color.B);
            if (dark ? luminance >= 0.36 : luminance <= 0.17) break;
            color = Mix(seed, dark ? (byte)255 : (byte)0, step / 32.0);
        }
        return color;
    }
}
