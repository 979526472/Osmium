using Windows.UI;

namespace Osmium.App.Services;

internal readonly record struct BackgroundPalette(Color? Accent, double Brightness)
{
    private sealed class HueGroup
    {
        public int Count;
        public int Flat;
        public double Red, Green, Blue, Weight, Saturation;

        public bool IsFill(double coverage) =>
            coverage >= 0.65 ||
            coverage >= 0.35 && Saturation < 0.22 * Count ||
            coverage >= 0.45 && Flat >= 0.35 * Count ||
            coverage >= 0.30 && Flat >= 0.55 * Count;

        public Color ToAccent()
        {
            var rgb = System.Drawing.Color.FromArgb((int)Math.Round(Red / Weight),
                (int)Math.Round(Green / Weight), (int)Math.Round(Blue / Weight));
            double hue = rgb.GetHue() / 30.0;
            double saturation = Math.Clamp(rgb.GetSaturation() * 1.1 + 0.1, 0.42, 0.82);
            double lightness = Math.Clamp(rgb.GetBrightness(), 0.38, 0.66);
            byte Channel(double offset)
            {
                double k = (hue + offset) % 12;
                double wave = Math.Clamp(Math.Min(k - 3, 9 - k), -1, 1);
                return (byte)Math.Round(255 * (lightness - saturation * Math.Min(lightness, 1 - lightness) * wave));
            }
            return Color.FromArgb(255, Channel(0), Channel(8), Channel(4));
        }
    }

    public static BackgroundPalette Analyze(byte[] bgra, int width, int height)
    {
        var groups = new HueGroup?[18];
        int stride = (Math.Max(width, height) + 159) / 160;
        int samples = 0;
        double brightness = 0;
        for (int y = 0; y < height; y += stride)
        for (int x = 0; x < width; x += stride)
        {
            int i = (y * width + x) * 4;
            int alpha = bgra[i + 3];
            if (alpha < 128) continue;
            int Channel(int offset) => Math.Min(255, (bgra[i + offset] * 255 + alpha / 2) / alpha);
            var rgb = System.Drawing.Color.FromArgb(Channel(2), Channel(1), Channel(0));
            samples++;
            brightness += (0.2126 * rgb.R + 0.7152 * rgb.G + 0.0722 * rgb.B) / 255;
            double saturation = rgb.GetSaturation();
            if (saturation < 0.1) continue;
            int bucket = Math.Min(17, (int)(rgb.GetHue() / 20));
            var group = groups[bucket] ??= new HueGroup();
            double t = Math.Clamp((saturation - 0.1) / 0.4, 0, 1);
            double quality = 1 - 0.65 * Math.Pow(Math.Abs(2 * rgb.GetBrightness() - 1), 2.2);
            double weight = Math.Max(0.001, t * t * (3 - 2 * t) * quality);
            group.Count++;
            group.Weight += weight;
            group.Red += rgb.R * weight;
            group.Green += rgb.G * weight;
            group.Blue += rgb.B * weight;
            group.Saturation += saturation;
            int difference = 0, neighbors = 0;
            void Compare(int other)
            {
                if (bgra[other + 3] < 128) return;
                difference += Math.Abs(bgra[i] - bgra[other]) + Math.Abs(bgra[i + 1] - bgra[other + 1]) +
                              Math.Abs(bgra[i + 2] - bgra[other + 2]);
                neighbors++;
            }
            if (x + stride < width) Compare(i + stride * 4);
            if (y + stride < height) Compare(i + stride * width * 4);
            if (neighbors > 0 && difference <= 32 * neighbors) group.Flat++;
        }

        double light = samples == 0 ? 0.5 : brightness / samples;
        var ranked = groups.OfType<HueGroup>()
            .Where(g => g.Count >= Math.Max(2, samples * 0.004))
            .Select(g => (Group: g, Share: (double)g.Count / samples))
            .Select(c => (c.Group, c.Share, Fill: c.Group.IsFill(c.Share),
                Score: Math.Pow(c.Share, 0.85) * c.Group.Weight / c.Group.Count))
            .OrderByDescending(c => c.Score).ToArray();
        if (ranked.Length == 0) return new(null, light);
        var best = ranked[0];
        if (best.Fill && ranked.Where(c => c.Fill).Sum(c => c.Share) <= 0.85)
        {
            foreach (var candidate in ranked)
            {
                if (candidate.Fill || candidate.Share < 0.03 || candidate.Score < best.Score * 0.30) continue;
                best = candidate;
                break;
            }
        }
        return new(best.Group.ToAccent(), light);
    }
}
