// Fork-owned: the Watchlist entry on the Lectern settings page, shown for
// BookOrbit servers only. See FORK_NOTES.md.
import 'package:flutter/material.dart';

import '../../services/player_settings.dart';
import '../settings_tiles.dart';

const _formats = [
  ('both', 'Both', 'Ebook and audiobook'),
  ('ebook', 'Ebook only', 'Leave audiobooks alone'),
  ('audiobook', 'Audiobook only', 'Leave ebooks alone'),
];

class WatchlistSettingsTile extends StatefulWidget {
  const WatchlistSettingsTile({super.key});

  @override
  State<WatchlistSettingsTile> createState() => _WatchlistSettingsTileState();
}

class _WatchlistSettingsTileState extends State<WatchlistSettingsTile> {
  String _format = 'both';

  @override
  void initState() {
    super.initState();
    PlayerSettings.getWatchlistRequestFormat().then((v) {
      if (mounted && v != _format) setState(() => _format = v);
    });
  }

  Future<void> _openSheet() async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) {
        final cs = Theme.of(context).colorScheme;
        final tt = Theme.of(context).textTheme;
        return SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
              child: Text('Request formats', style: tt.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: Text('What "Request missing" and new release notifications ask BookOrbit for.',
                  style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
            ),
            for (final f in _formats)
              ListTile(
                leading: Icon(
                  f.$1 == _format ? Icons.radio_button_checked_rounded : Icons.radio_button_off_rounded,
                  color: f.$1 == _format ? cs.primary : cs.onSurfaceVariant,
                ),
                title: Text(f.$2),
                subtitle: Text(f.$3, style: tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
                onTap: () => Navigator.of(context).pop(f.$1),
              ),
            const SizedBox(height: 8),
          ]),
        );
      },
    );
    if (picked == null || picked == _format || !mounted) return;
    setState(() => _format = picked);
    await PlayerSettings.setWatchlistRequestFormat(picked);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return SettingsTile(
      icon: Icons.visibility_rounded,
      title: 'Watchlist',
      subtitle: switch (_format) {
        'ebook' => 'Requests ebooks only',
        'audiobook' => 'Requests audiobooks only',
        _ => 'Requests ebooks and audiobooks',
      },
      trailing: Icon(
        Icons.chevron_right_rounded,
        color: cs.onSurfaceVariant.withValues(alpha: 0.5),
      ),
      onTap: _openSheet,
    );
  }
}
