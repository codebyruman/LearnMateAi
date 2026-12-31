import 'package:flutter/material.dart';

import '../core/app_theme.dart';

/// Two-tone screen heading matching Option B ("My" charcoal + "Library" orange).
class LmTwoToneTitle extends StatelessWidget {
  final String leading;
  final String accent;
  final double fontSize;

  const LmTwoToneTitle({
    super.key,
    required this.leading,
    required this.accent,
    this.fontSize = 26,
  });

  @override
  Widget build(BuildContext context) {
    return Text.rich(
      TextSpan(
        style: TextStyle(
          color: AppTheme.textMain,
          fontSize: fontSize,
          fontWeight: FontWeight.w700,
          letterSpacing: -0.5,
          height: 1.18,
        ),
        children: [
          TextSpan(text: leading),
          TextSpan(
            text: accent,
            style: const TextStyle(color: AppTheme.primary),
          ),
        ],
      ),
    );
  }
}

/// Shared Option B rounded surface card with press feedback and keyboard focus.
class LmSurfaceCard extends StatefulWidget {
  final Widget child;
  final Color color;
  final Color borderColor;
  final double borderRadius;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final String? semanticLabel;

  const LmSurfaceCard({
    super.key,
    required this.child,
    this.color = AppTheme.surface,
    this.borderColor = AppTheme.border,
    this.borderRadius = 20,
    this.padding = const EdgeInsets.all(16),
    this.onTap,
    this.onLongPress,
    this.semanticLabel,
  });

  @override
  State<LmSurfaceCard> createState() => _LmSurfaceCardState();
}

class _LmSurfaceCardState extends State<LmSurfaceCard> {
  bool _pressed = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final interactive = widget.onTap != null || widget.onLongPress != null;
    final resolvedBorder = _focused
        ? AppTheme.secondary
        : (_pressed ? AppTheme.primary.withValues(alpha: 0.55) : widget.borderColor);

    final cardBody = Container(
      padding: widget.padding,
      decoration: BoxDecoration(
        color: widget.color,
        borderRadius: BorderRadius.circular(widget.borderRadius),
        border: Border.all(
          color: resolvedBorder,
          width: _focused ? 2.0 : 1.0,
        ),
      ),
      child: widget.child,
    );

    if (!interactive) return cardBody;

    return Semantics(
      button: true,
      label: widget.semanticLabel,
      child: AnimatedScale(
        scale: (_pressed && !reduceMotion) ? 0.985 : 1.0,
        duration: reduceMotion ? Duration.zero : const Duration(milliseconds: 120),
        curve: Curves.easeOut,
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(widget.borderRadius),
          child: InkWell(
            onTap: widget.onTap,
            onLongPress: widget.onLongPress,
            onHighlightChanged: (v) {
              if (_pressed != v) setState(() => _pressed = v);
            },
            onFocusChange: (v) {
              if (_focused != v) setState(() => _focused = v);
            },
            borderRadius: BorderRadius.circular(widget.borderRadius),
            child: ExcludeSemantics(
              excluding: widget.semanticLabel != null,
              child: cardBody,
            ),
          ),
        ),
      ),
    );
  }
}

/// Full-width warm peach segmented pill toggle ("All PDFs" / "Bookmarked").
class LmSegmentedPill extends StatelessWidget {
  final String firstLabel;
  final String secondLabel;
  final int selectedIndex;
  final ValueChanged<int> onChanged;

  const LmSegmentedPill({
    super.key,
    required this.firstLabel,
    required this.secondLabel,
    required this.selectedIndex,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: AppTheme.peachTrack,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        children: [
          for (final entry in [(0, firstLabel), (1, secondLabel)])
            Expanded(
              child: GestureDetector(
                onTap: () => onChanged(entry.$1),
                child: AnimatedContainer(
                  duration: reduceMotion
                      ? Duration.zero
                      : const Duration(milliseconds: 180),
                  curve: Curves.easeOutCubic,
                  constraints: const BoxConstraints(minHeight: 40),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: selectedIndex == entry.$1
                        ? AppTheme.primary
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    entry.$2,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: selectedIndex == entry.$1
                          ? Colors.white
                          : AppTheme.textMain,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Compact 2-column summary metric card ("12 PDFs Saved", "08 Notes Ready").
class LmStatTile extends StatelessWidget {
  final String value;
  final String label;
  final Color badgeColor;

  const LmStatTile({
    super.key,
    required this.value,
    required this.label,
    required this.badgeColor,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppTheme.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppTheme.border),
      ),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: badgeColor,
              borderRadius: BorderRadius.circular(11),
            ),
            child: Text(
              value,
              style: const TextStyle(
                color: AppTheme.textMain,
                fontSize: 15,
                fontWeight: FontWeight.w700,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: AppTheme.textMain,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                height: 1.25,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Shared empty-state view for Option B light surfaces.
class LmEmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;
  final String? actionLabel;
  final VoidCallback? onAction;
  final Color accentColor;
  final Color surfaceColor;

  const LmEmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.actionLabel,
    this.onAction,
    this.accentColor = AppTheme.primary,
    this.surfaceColor = AppTheme.pastelPeach,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: surfaceColor,
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 30, color: accentColor),
            ),
            const SizedBox(height: 16),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppTheme.textMain,
                fontSize: 18,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppTheme.textMuted,
                fontSize: 13.5,
                height: 1.45,
              ),
            ),
            if (actionLabel != null && onAction != null) ...[
              const SizedBox(height: 20),
              ElevatedButton.icon(
                onPressed: onAction,
                icon: const Icon(Icons.add_rounded, size: 18),
                label: Text(actionLabel!),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Shared retryable error-state view for Option B light surfaces.
class LmErrorState extends StatelessWidget {
  final String title;
  final String message;
  final VoidCallback onRetry;

  const LmErrorState({
    super.key,
    required this.title,
    required this.message,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 60,
              height: 60,
              decoration: BoxDecoration(
                color: AppTheme.danger.withValues(alpha: 0.1),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.error_outline_rounded,
                color: AppTheme.danger,
                size: 30,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppTheme.textMain,
                fontSize: 17,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppTheme.textMuted,
                fontSize: 13,
                height: 1.45,
              ),
            ),
            const SizedBox(height: 18),
            ElevatedButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('Retry'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Validates a custom quantity string within [min]..[max] (inclusive).
/// Returns null when valid, or a clear user-facing validation error otherwise.
String? validateQuantityInput(
  String raw, {
  int min = 1,
  int max = 50,
}) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty) {
    return 'Please enter a quantity between $min and $max.';
  }
  if (trimmed.contains('.') || trimmed.contains(',')) {
    return 'Decimal numbers are not allowed. Enter a whole number ($min–$max).';
  }
  final parsed = int.tryParse(trimmed);
  if (parsed == null) {
    return 'Enter digits only (whole number between $min and $max).';
  }
  if (parsed < min) {
    return 'Quantity must be at least $min.';
  }
  if (parsed > max) {
    return 'Maximum $max allowed per request.';
  }
  return null;
}

/// Reusable preset + custom quantity selector (1–50) for AI Quiz & Flashcards.
class LmQuantitySelector extends StatelessWidget {
  final String title;
  final String unitSingular;
  final String unitPlural;
  final List<int> presets;
  final int selectedCount;
  final bool isCustomSelected;
  final TextEditingController customController;
  final String? customError;
  final bool enabled;
  final ValueChanged<int> onPresetSelected;
  final VoidCallback onCustomSelected;
  final ValueChanged<String> onCustomChanged;

  const LmQuantitySelector({
    super.key,
    required this.title,
    required this.unitSingular,
    required this.unitPlural,
    this.presets = const [5, 10, 15, 20],
    required this.selectedCount,
    required this.isCustomSelected,
    required this.customController,
    required this.customError,
    this.enabled = true,
    required this.onPresetSelected,
    required this.onCustomSelected,
    required this.onCustomChanged,
  });

  @override
  Widget build(BuildContext context) {
    final unit = selectedCount == 1 ? unitSingular : unitPlural;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              title,
              style: const TextStyle(
                color: AppTheme.textMain,
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: AppTheme.pastelPeach,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: AppTheme.pastelPeachBorder),
              ),
              child: Text(
                customError == null
                    ? 'Selected: $selectedCount $unit'
                    : 'Invalid quantity',
                style: TextStyle(
                  color:
                      customError == null ? AppTheme.primary : AppTheme.danger,
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final count in presets)
              ChoiceChip(
                label: Text('$count $unitPlural'),
                selected: !isCustomSelected && selectedCount == count,
                selectedColor: AppTheme.primary,
                backgroundColor: AppTheme.peachTrack,
                side: const BorderSide(color: Colors.transparent),
                labelStyle: TextStyle(
                  color: (!isCustomSelected && selectedCount == count)
                      ? Colors.white
                      : AppTheme.textMain,
                  fontWeight: FontWeight.w600,
                ),
                onSelected: enabled ? (_) => onPresetSelected(count) : null,
              ),
            ChoiceChip(
              label: const Text('Custom'),
              selected: isCustomSelected,
              selectedColor: AppTheme.primary,
              backgroundColor: AppTheme.peachTrack,
              side: const BorderSide(color: Colors.transparent),
              labelStyle: TextStyle(
                color: isCustomSelected ? Colors.white : AppTheme.textMain,
                fontWeight: FontWeight.w600,
              ),
              onSelected: enabled ? (_) => onCustomSelected() : null,
            ),
          ],
        ),
        if (isCustomSelected) ...[
          const SizedBox(height: 12),
          TextField(
            key: const Key('custom_quantity_field'),
            controller: customController,
            enabled: enabled,
            keyboardType: TextInputType.number,
            textInputAction: TextInputAction.done,
            onChanged: onCustomChanged,
            style: const TextStyle(color: AppTheme.textMain, fontSize: 14),
            decoration: InputDecoration(
              labelText: 'Custom $unitPlural (1–50)',
              hintText: 'Enter number between 1 and 50',
              errorText: customError,
              prefixIcon: const Icon(
                Icons.numbers_rounded,
                color: AppTheme.textMuted,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// Lightweight, dependency-free Markdown text renderer supporting headings (`#`),
/// bullets (`*`, `-`), ordered lists (`1.`), rules (`---`), bold (`**`), italics (`*`),
/// and inline code (`` ` ``) cleanly with selectable text.
class LmMarkdownText extends StatelessWidget {
  final String data;
  final TextStyle? baseStyle;

  const LmMarkdownText({
    super.key,
    required this.data,
    this.baseStyle,
  });

  static final RegExp _headingRegex = RegExp(r'^(#{1,4})\s+(.+)$');
  static final RegExp _bulletRegex = RegExp(r'^\s*[-*•]\s+(.+)$');
  static final RegExp _orderedRegex = RegExp(r'^\s*(\d+\.)\s+(.+)$');
  static final RegExp _ruleRegex = RegExp(r'^\s*(-{3,}|\*{3,})\s*$');
  static final RegExp _inlineRegex = RegExp(
    r'\*\*(.+?)\*\*|`([^`]+)`|\*([^*]+)\*',
  );

  List<InlineSpan> _parseInline(String text, TextStyle style) {
    final spans = <InlineSpan>[];
    var cursor = 0;

    for (final match in _inlineRegex.allMatches(text)) {
      if (match.start > cursor) {
        spans.add(TextSpan(text: text.substring(cursor, match.start)));
      }
      if (match.group(1) != null) {
        spans.add(
          TextSpan(
            text: match.group(1),
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        );
      } else if (match.group(2) != null) {
        spans.add(
          TextSpan(
            text: match.group(2),
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: (style.fontSize ?? 14) - 1,
              backgroundColor: AppTheme.surfaceMuted,
            ),
          ),
        );
      } else if (match.group(3) != null) {
        spans.add(
          TextSpan(
            text: match.group(3),
            style: const TextStyle(fontStyle: FontStyle.italic),
          ),
        );
      }
      cursor = match.end;
    }

    if (cursor < text.length) {
      spans.add(TextSpan(text: text.substring(cursor)));
    }
    if (spans.isEmpty) {
      spans.add(TextSpan(text: text));
    }
    return spans;
  }

  @override
  Widget build(BuildContext context) {
    final defaultStyle = baseStyle ??
        const TextStyle(
          color: AppTheme.textMain,
          fontSize: 14,
          height: 1.5,
        );
    final lines = data.replaceAll('\r\n', '\n').split('\n');
    final children = <Widget>[];

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i];
      if (line.trim().isEmpty) {
        if (children.isNotEmpty) {
          children.add(const SizedBox(height: 6));
        }
        continue;
      }

      if (_ruleRegex.hasMatch(line)) {
        children.add(const Divider(color: AppTheme.border, height: 18));
        continue;
      }

      final headingMatch = _headingRegex.firstMatch(line.trim());
      if (headingMatch != null) {
        final level = headingMatch.group(1)!.length;
        final rawTitle = headingMatch.group(2)!.trim();
        final headingStyle = defaultStyle.copyWith(
          color: AppTheme.textMain,
          fontWeight: FontWeight.w700,
          fontSize: level <= 2
              ? (defaultStyle.fontSize ?? 14) + 2
              : (defaultStyle.fontSize ?? 14) + 1,
          height: 1.35,
        );
        children.add(
          Padding(
            padding: EdgeInsets.only(top: children.isEmpty ? 0 : 8, bottom: 2),
            child: SelectableText.rich(
              TextSpan(
                style: headingStyle,
                children: _parseInline(rawTitle, headingStyle),
              ),
            ),
          ),
        );
        continue;
      }

      final bulletMatch = _bulletRegex.firstMatch(line);
      if (bulletMatch != null) {
        final content = bulletMatch.group(1)!.trim();
        children.add(
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '• ',
                  style: defaultStyle.copyWith(
                    fontWeight: FontWeight.w700,
                    color: AppTheme.primary,
                  ),
                ),
                Expanded(
                  child: SelectableText.rich(
                    TextSpan(
                      style: defaultStyle,
                      children: _parseInline(content, defaultStyle),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
        continue;
      }

      final orderedMatch = _orderedRegex.firstMatch(line);
      if (orderedMatch != null) {
        final marker = orderedMatch.group(1)!;
        final content = orderedMatch.group(2)!.trim();
        children.add(
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '$marker ',
                  style: defaultStyle.copyWith(
                    fontWeight: FontWeight.w700,
                    color: AppTheme.textMain,
                  ),
                ),
                Expanded(
                  child: SelectableText.rich(
                    TextSpan(
                      style: defaultStyle,
                      children: _parseInline(content, defaultStyle),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
        continue;
      }

      children.add(
        Padding(
          padding: const EdgeInsets.only(bottom: 4),
          child: SelectableText.rich(
            TextSpan(
              style: defaultStyle,
              children: _parseInline(line.trimRight(), defaultStyle),
            ),
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: children,
    );
  }
}
