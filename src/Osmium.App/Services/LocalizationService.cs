using System.Collections.Concurrent;
using System.Globalization;
using System.Xml.Linq;
using Microsoft.UI.Xaml.Controls;
using Microsoft.Windows.ApplicationModel.Resources;

namespace Osmium.App.Services;

public static class LocalizationService
{
    private static readonly string SystemDefaultLanguage =
        CultureInfo.CurrentUICulture.Name.StartsWith("zh", StringComparison.OrdinalIgnoreCase)
            ? "zh-CN"
            : "en-US";

    private static ResourceManager? _manager;
    private static ResourceContext? _context;
    private static volatile ConcurrentDictionary<string, string> _strings = new(StringComparer.Ordinal);
    private static string _activeLanguage = SystemDefaultLanguage;
    private static readonly Lazy<Dictionary<string, string>> EmbeddedChinese = new(() => LoadEmbeddedStrings("zh-CN"));
    private static readonly Lazy<Dictionary<string, string>> EmbeddedEnglish = new(() => LoadEmbeddedStrings("en-US"));

    public static event Action? LanguageChanged;

    public static string ActiveLanguage => _activeLanguage;

    public static string ResolveLanguage(string? preferredLanguage) => preferredLanguage switch
    {
        "en-US" => "en-US",
        "zh-CN" => "zh-CN",
        _ => SystemDefaultLanguage
    };

    public static void Initialize(string preferredLanguage)
    {
        try
        {
            _manager ??= new ResourceManager();
            _context ??= _manager.CreateResourceContext();
        }
        catch
        {
            _manager = null;
            _context = null;
        }

        SetLanguage(ResolveLanguage(preferredLanguage));
    }

    public static void ApplyLanguage(string preferredLanguage)
    {
        string resolved = ResolveLanguage(preferredLanguage);
        bool changed = !string.Equals(_activeLanguage, resolved, StringComparison.OrdinalIgnoreCase);
        SetLanguage(resolved);
        if (changed)
        {
            LanguageChanged?.Invoke();
        }
    }

    private static void SetLanguage(string resolved)
    {
        _activeLanguage = resolved;
        if (_context != null)
        {
            try
            {
                _context.QualifierValues["Language"] = resolved;
            }
            catch
            {
            }
        }

        try
        {
            var culture = CultureInfo.GetCultureInfo(resolved);
            CultureInfo.DefaultThreadCurrentUICulture = culture;
        }
        catch
        {
        }

        _strings = new(StringComparer.Ordinal);
    }

    public static string GetString(string key)
    {
        var strings = _strings;
        if (strings.TryGetValue(key, out var cached)) return cached;
        try
        {
            if (_manager == null || _context == null)
            {
                Initialize(_activeLanguage);
                strings = _strings;
            }

            if (_manager != null && _context != null)
            {
                var candidate = _manager.MainResourceMap.TryGetValue($"Resources/{key}", _context);
                if (candidate != null)
                {
                    string value = candidate.ValueAsString;
                    strings.TryAdd(key, value);
                    return value;
                }
            }
        }
        catch
        {
        }

        var embedded = _activeLanguage == "zh-CN" ? EmbeddedChinese.Value : EmbeddedEnglish.Value;
        return embedded.GetValueOrDefault(key, key);
    }

    private static Dictionary<string, string> LoadEmbeddedStrings(string language)
    {
        try
        {
            using var stream = typeof(LocalizationService).Assembly.GetManifestResourceStream($"Osmium.Strings.{language}");
            if (stream == null) return [];

            return XDocument.Load(stream).Root!.Elements("data")
                .ToDictionary(element => (string)element.Attribute("name")!, element => (string?)element.Element("value") ?? "");
        }
        catch
        {
            return [];
        }
    }

    public static string Format(string key, params object[] args)
    {
        string template = GetString(key);
        try
        {
            return string.Format(CultureInfo.CurrentUICulture, template, args);
        }
        catch
        {
            return template;
        }
    }

    public static void SetComboItems(ComboBox combo, params (string resKey, string tag)[] items)
    {
        string? selectedTag = (combo.SelectedItem as ComboBoxItem)?.Tag?.ToString();
        combo.Items.Clear();
        int matchIdx = 0;
        for (int i = 0; i < items.Length; i++)
        {
            combo.Items.Add(new ComboBoxItem
            {
                Content = GetString(items[i].resKey),
                Tag = items[i].tag
            });
            if (items[i].tag == selectedTag)
            {
                matchIdx = i;
            }
        }

        if (combo.Items.Count > 0)
        {
            combo.SelectedIndex = matchIdx;
        }
    }
}
