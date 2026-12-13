import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';

class OsmiumTextField extends StatelessWidget {
  const OsmiumTextField({
    super.key,
    required this.controller,
    this.label,
    this.hintText,
    this.focusNode,
    this.enabled = true,
    this.autofocus = false,
    this.obscureText = false,
    this.maxLines = 1,
    this.keyboardType,
    this.textInputAction,
    this.onChanged,
    this.onSubmitted,
    this.trailingIcon,
    this.cornerRadius = MiuixTextFieldDefaults.cornerRadius,
    this.insideMargin = MiuixTextFieldDefaults.insideMargin,
  }) : assert(label == null || hintText == null);

  final TextEditingController controller;
  final String? label;
  final String? hintText;
  final FocusNode? focusNode;
  final bool enabled;
  final bool autofocus;
  final bool obscureText;
  final int maxLines;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final Widget? trailingIcon;
  final double cornerRadius;
  final EdgeInsets insideMargin;

  @override
  Widget build(BuildContext context) {
    final theme = MiuixTheme.of(context);
    final colors = MiuixTextFieldDefaults.textFieldColors(context);
    final style = theme.textStyles.main
        .copyWith(color: theme.colors.onBackground)
        .withMiuixWeight(theme.fontWeightAdjustment);
    final labelStyle = style.copyWith(color: colors.labelColor);
    final padding = label == null
        ? insideMargin
        : insideMargin.copyWith(
            top: insideMargin.top / 2,
            bottom: insideMargin.bottom / 2,
          );
    final field = TextField(
      controller: controller,
      focusNode: focusNode,
      enabled: enabled,
      autofocus: autofocus,
      obscureText: obscureText,
      maxLines: maxLines,
      keyboardType: keyboardType,
      textInputAction: textInputAction,
      onChanged: onChanged,
      onSubmitted: onSubmitted,
      style: style,
      cursorColor: colors.borderColor,
      textAlignVertical: TextAlignVertical.center,
      decoration: InputDecoration(
        isDense: true,
        border: InputBorder.none,
        contentPadding: padding,
        hintText: hintText,
        hintStyle: labelStyle,
        hintMaxLines: maxLines,
        labelText: label,
        labelStyle: labelStyle,
        floatingLabelStyle: labelStyle,
        suffixIconConstraints: const BoxConstraints(),
        suffixIcon: trailingIcon == null
            ? null
            : Padding(
                padding: EdgeInsets.only(
                  top: insideMargin.top,
                  bottom: insideMargin.bottom,
                ),
                child: trailingIcon,
              ),
      ),
    );
    return Focus(
      canRequestFocus: false,
      includeSemantics: false,
      child: Builder(
        builder: (context) => TweenAnimationBuilder<double>(
          tween: Tween(end: Focus.of(context).hasFocus ? 1.0 : 0.0),
          duration: const Duration(milliseconds: 150),
          child: field,
          builder: (context, progress, child) => DecoratedBox(
            decoration: ShapeDecoration(
              color: colors.backgroundColor,
              shape: MiuixSquircleBorder(
                cornerRadius: cornerRadius,
                side: progress == 0
                    ? BorderSide.none
                    : BorderSide(
                        color: colors.borderColor.withValues(alpha: progress),
                        width: MiuixTextFieldDefaults.borderWidth * progress,
                      ),
              ),
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}
