#!/usr/bin/env python3
"""Fork settings live on the Lectern page (AGENTS.md, "Fork settings").

Run by the commit-msg hook on the staged diff. Refuses a commit that adds a
settings row anywhere but the Lectern page or a page reached from it, or that
adds a ForkSettings setter without touching the Lectern page, unless the
message carries a `Settings-Placement: <reason>` trailer. Agents add the
trailer only after the user approved that placement in the conversation.

    python3 scripts/fork/settings_gate.py --gate MSGFILE
"""
import argparse
import re
import subprocess
import sys

LECTERN = 'lib/widgets/fork/fork_settings_screen.dart'

# The Lectern page and the pages it opens.
ALLOWED = {
    LECTERN,
    'lib/widgets/fork/watchlist_settings.dart',
    'lib/widgets/fork/tts_settings_screen.dart',
    'lib/widgets/fork/notification_settings_screen.dart',
    # The row widget itself, not a setting.
    'lib/widgets/fork/choice_tile.dart',
    'lib/widgets/fork/tts_voice_sheet.dart',
}

SETTINGS_STORE = 'lib/services/fork/fork_settings.dart'

ROW = re.compile(
    r'\b(SettingsSwitchTile|SettingsTile|SettingsGroup|SettingsSectionTile|'
    r'ForkChoiceTile|SwitchListTile|CheckboxListTile|RadioListTile)(\.adaptive)?\s*\('
)
SETTER = re.compile(r'static\s+Future<void>\s+set[A-Z]\w*\s*\(')
TRAILER = re.compile(r'^Settings-Placement:\s*\S', re.M)


def staged_diff():
    out = subprocess.run(
        ['git', 'diff', '--cached', '-U0', '--no-color', '--', 'lib'],
        capture_output=True, text=True, check=True,
    ).stdout
    added, removed = {}, {}
    path = None
    for line in out.splitlines():
        if line.startswith('+++ '):
            path = line[6:] if line.startswith('+++ b/') else None
        elif line.startswith('--- '):
            continue
        elif path and line.startswith('+'):
            added.setdefault(path, []).append(line[1:])
        elif path and line.startswith('-'):
            removed.setdefault(path, []).append(line[1:])
    return added, removed


def problems():
    added, removed = staged_diff()
    # A row moved within the commit is not a new one.
    gone = {l.strip() for lines in removed.values() for l in lines}
    found = []
    for path, lines in added.items():
        if path in ALLOWED:
            continue
        for l in lines:
            if ROW.search(l) and l.strip() not in gone:
                found.append(f'{path}: {l.strip()[:90]}')
    if LECTERN not in added and LECTERN not in removed:
        for l in added.get(SETTINGS_STORE, []):
            if SETTER.search(l) and l.strip() not in gone:
                found.append(
                    f'{SETTINGS_STORE}: new setting with no row on the '
                    f'Lectern page: {l.strip()[:70]}'
                )
    return found


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--gate', metavar='MSGFILE')
    args = ap.parse_args()
    found = problems()
    if not found:
        return 0
    if args.gate:
        with open(args.gate, encoding='utf-8') as f:
            msg = ''.join(l for l in f if not l.startswith('#'))
        if TRAILER.search(msg):
            return 0
    print('Fork settings belong on the Lectern page '
          f'({LECTERN}). This commit adds settings elsewhere:')
    for p in found:
        print(f'  {p}')
    print('Move them to the Lectern page, or, only if the user approved this '
          'placement, add a trailer:\n'
          '  Settings-Placement: <where, and why the user approved it>\n'
          "See AGENTS.md, 'Fork settings'.")
    return 1


if __name__ == '__main__':
    sys.exit(main())
