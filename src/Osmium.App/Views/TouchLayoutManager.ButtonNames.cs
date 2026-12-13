using System.Text.Json;
using System.Text.Json.Nodes;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Osmium.App.Services;

namespace Osmium.App.Views;

internal sealed partial class TouchLayoutManager
{
    private Func<JsonElement?> AddButtonNameEditor(StackPanel panel, JsonElement buttons)
    {
        if (buttons.ValueKind != JsonValueKind.Array || buttons.GetArrayLength() is 0 or > 100)
            return () => buttons;

        var picker = new ComboBox
        {
            Header = Tr("Layouts_SelectButton"),
            HorizontalAlignment = HorizontalAlignment.Stretch
        };
        var field = new TextBox { Header = Tr("Layouts_ButtonName"), MaxLength = 32 };
        var labels = new List<string>();
        foreach (var button in buttons.EnumerateArray())
        {
            if (button.ValueKind != JsonValueKind.Object) return () => buttons;
            var label = TextValue(button, "label");
            if (string.IsNullOrWhiteSpace(label)) label = TextValue(button, "keyLabel");
            labels.Add(label);
            picker.Items.Add(new ComboBoxItem
            {
                Content = LocalizationService.Format("Layouts_ButtonChoice", labels.Count, label)
            });
        }

        picker.SelectionChanged += (_, _) =>
        {
            if (picker.SelectedIndex >= 0) field.Text = labels[picker.SelectedIndex];
        };
        field.TextChanging += (_, _) =>
        {
            var index = picker.SelectedIndex;
            if (index < 0 || labels[index] == field.Text) return;
            labels[index] = field.Text;
            if (picker.SelectedItem is ComboBoxItem item)
                item.Content = LocalizationService.Format("Layouts_ButtonChoice", index + 1, field.Text);
        };
        picker.SelectedIndex = 0;
        panel.Children.Add(picker);
        panel.Children.Add(field);

        return () =>
        {
            var draft = JsonNode.Parse(buttons.GetRawText())!.AsArray();
            for (var index = 0; index < labels.Count; index++)
            {
                var label = labels[index].Trim();
                if (label.Length is 0 or > 32 || label.Any(char.IsControl))
                {
                    picker.SelectedIndex = index;
                    field.Focus(FocusState.Programmatic);
                    _status.Text = Tr("Layouts_ButtonNameInvalid");
                    return null;
                }
                draft[index]!["label"] = label;
            }
            using var document = JsonDocument.Parse(draft.ToJsonString());
            return document.RootElement.Clone();
        };
    }
}
