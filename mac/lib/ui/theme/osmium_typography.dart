import 'package:flutter/widgets.dart';

abstract final class OsmiumTypography {
  static const lineHeight = 1.4;

  static TextStyle apply(TextStyle style) => style.copyWith(
    fontFamilyFallback: const ['OsmiumDesktop'],
    height: lineHeight,
    leadingDistribution: TextLeadingDistribution.even,
  );

  static StrutStyle strut(TextStyle style) => StrutStyle.fromTextStyle(
    style,
    fontSize: style.fontSize ?? 14,
    height: lineHeight,
    leadingDistribution: TextLeadingDistribution.even,
    leading: 0,
    forceStrutHeight: true,
  );
}

/// App labels use a line box based on the effective font size, independent
/// of which fallback fonts provide the glyphs in each line.
class OsmiumText extends StatelessWidget {
  const OsmiumText(
    this.data, {
    super.key,
    this.style,
    this.textAlign,
    this.maxLines,
    this.overflow,
  });

  final String data;
  final TextStyle? style;
  final TextAlign? textAlign;
  final int? maxLines;
  final TextOverflow? overflow;

  @override
  Widget build(BuildContext context) {
    final effectiveStyle = style?.inherit == false
        ? style!
        : DefaultTextStyle.of(context).style.merge(style);
    return Text(
      data,
      style: style,
      strutStyle: OsmiumTypography.strut(effectiveStyle),
      textAlign: textAlign,
      maxLines: maxLines,
      overflow: overflow,
    );
  }
}
