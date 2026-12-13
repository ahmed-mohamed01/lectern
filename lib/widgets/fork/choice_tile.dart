// Fork-owned: a settings row that picks one value from a short list, in place
// of Flutter's old DropdownButton, whose square menu covers the row. Tapping
// anywhere on the row opens a menu under its value, in the theme's menu colour
// and corners, with the current choice tinted and ticked. See FORK_NOTES.md.
import 'package:flutter/material.dart';

import '../../services/fork/haptics.dart';
import '../../services/player_settings.dart';
import '../settings_tiles.dart';
import 'home_edit.dart' show forkControlRadius;

class ForkChoiceTile<T> extends StatelessWidget {
  final String title;
  final String? subtitle;
  final T value;
  final List<T> choices;
  final String Function(T) label;

  /// Also called when the value it already had is picked again.
  final ValueChanged<T> onChanged;

  const ForkChoiceTile({
    super.key,
    required this.title,
    this.subtitle,
    required this.value,
    required this.choices,
    required this.label,
    required this.onChanged,
  });

  Future<void> _open(BuildContext context) async {
    final row = context.findRenderObject() as RenderBox?;
    final overlay =
        Navigator.of(context).overlay?.context.findRenderObject() as RenderBox?;
    if (row == null || overlay == null || !row.hasSize) return;
    final at = row.localToGlobal(Offset.zero, ancestor: overlay) & row.size;
    final rtl = Directionality.of(context) == TextDirection.rtl;
    // Under the value, a little over the row's foot, its outer edge 8 in from
    // the row's. The menu's route keeps it on screen and closes it on Back.
    final top = at.bottom - 10;
    final picked = await showMenu<T>(
      context: context,
      position: RelativeRect.fromLTRB(
        rtl ? at.left + 8 : at.right,
        top,
        rtl ? overlay.size.width - at.left : overlay.size.width - at.right + 8,
        overlay.size.height - top,
      ),
      clipBehavior: Clip.antiAlias,
      menuPadding: const EdgeInsets.symmetric(vertical: 6),
      constraints: const BoxConstraints(minWidth: 168, maxWidth: 280),
      popUpAnimationStyle: PlayerSettings.einkMode
          ? AnimationStyle.noAnimation
          : null,
      items: [
        for (final c in choices)
          PopupMenuItem<T>(
            value: c,
            height: 48,
            padding: EdgeInsets.zero,
            child: _Choice(label: label(c), selected: c == value),
          ),
      ],
    );
    if (picked == null) return;
    ForkHaptics.segmentTick();
    onChanged(picked);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    return Semantics(
      button: true,
      child: SettingsTile(
        title: title,
        subtitle: subtitle,
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              label(value),
              style: tt.bodyMedium?.copyWith(
                color: cs.primary,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(width: 4),
            Icon(
              Icons.unfold_more_rounded,
              size: 20,
              color: cs.onSurfaceVariant,
            ),
          ],
        ),
        onTap: () => _open(context),
      ),
    );
  }
}

class _Choice extends StatelessWidget {
  final String label;
  final bool selected;

  const _Choice({required this.label, required this.selected});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ink = selected ? cs.primary : cs.onSurface;
    return Semantics(
      selected: selected,
      child: Container(
        height: 44,
        margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: selected ? cs.primary.withValues(alpha: 0.12) : null,
          borderRadius: BorderRadius.circular(forkControlRadius(context)),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                  color: ink,
                  fontWeight: selected ? FontWeight.w600 : null,
                ),
              ),
            ),
            if (selected) ...[
              const SizedBox(width: 12),
              Icon(Icons.check_rounded, size: 20, color: ink),
            ],
          ],
        ),
      ),
    );
  }
}
