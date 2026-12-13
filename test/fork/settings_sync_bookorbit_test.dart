import 'dart:convert';

import 'package:absorb/services/fork/settings_sync_bookorbit.dart';
import 'package:absorb/services/fork/settings_sync_copies.dart';
import 'package:absorb/services/settings_sync_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('settings device labels', () {
    test(
      'Android joins manufacturer and model without repeating the maker',
      () {
        const android = ForkSettingsPlatform.android;
        expect(
          ForkSettingsDevice.named(
            android,
            manufacturer: ' Google ',
            name: ' Pixel 9 Pro ',
          ).toJson(),
          {'name': 'Google Pixel 9 Pro', 'platform': 'android'},
        );
        expect(
          ForkSettingsDevice.named(
            android,
            manufacturer: 'google',
            name: 'Google Pixel 9 Pro',
          ).name,
          'Google Pixel 9 Pro',
        );
        expect(
          ForkSettingsDevice.named(
            android,
            manufacturer: 'Google',
            name: 'Google',
          ).name,
          'Google',
        );
        expect(
          ForkSettingsDevice.named(android, manufacturer: 'Samsung').name,
          'Samsung',
        );
      },
    );

    test(
      'all platforms preserve names and fall back to the platform label',
      () {
        const platforms = {
          'android': 'Android',
          'ios': 'iOS',
          'windows': 'Windows',
          'macos': 'macOS',
          'linux': 'Linux',
        };
        for (final entry in platforms.entries) {
          final platform = ForkSettingsPlatform.parse(entry.key)!;
          expect(
            ForkSettingsDevice.named(platform, name: ' Device ').toJson(),
            {'name': 'Device', 'platform': entry.key},
          );
          expect(
            ForkSettingsDevice.named(platform, name: ' ').name,
            entry.value,
          );
        }
      },
    );

    test('copy metadata from old or malformed labels can be absent', () {
      expect(ForkSettingsDevice.nameFromPayload('{"settings":{}}'), isNull);
      expect(
        ForkSettingsDevice.nameFromPayload('{"device":{"name":42}}'),
        isNull,
      );
      expect(
        ForkSettingsDevice.nameFromPayload('{"device":{"name":" Pixel "}}'),
        'Pixel',
      );
    });
  });

  group('settings copies', () {
    test('parses newest-first metadata, including missing device labels', () {
      final copies = ForkSettingsVersion.parseList('''
        {"versions":[
          {"id":8,"createdAt":"2026-12-09T21:40:00Z","deviceName":"Google Pixel",
            "devicePlatform":"android","appVersion":"1.15.1","bytes":4096},
          {"id":3,"createdAt":"2026-12-01T20:00:00Z","deviceName":null,
            "devicePlatform":null,"appVersion":null,"bytes":75}
        ]}
      ''');
      expect(copies.map((copy) => copy.id), [8, 3]);
      expect(copies.first.createdAt, DateTime.utc(2026, 12, 9, 21, 40));
      expect(copies.first.bytes, 4096);
      expect(copies.first.appVersion, '1.15.1');
      expect(copies.first.label, 'Google Pixel · Android');
      expect(copies.last.label, 'Unknown device · Unknown platform');
    });

    test('accepts an empty list', () {
      expect(ForkSettingsVersion.parseList('{"versions":[]}'), isEmpty);
    });

    test('rejects malformed responses instead of showing an empty timeline', () {
      for (final body in [
        'not JSON',
        '[]',
        '{"versions":{}}',
        '{"versions":[null]}',
        '{"versions":[{"id":1,"createdAt":"invalid","bytes":4}]}',
        '{"versions":[{"id":"1","createdAt":"2026-12-09T21:40:00Z","bytes":4}]}',
        '{"versions":[{"id":1,"createdAt":"2026-12-09T21:40:00Z","bytes":-1}]}',
      ]) {
        expect(
          () => ForkSettingsVersion.parseList(body),
          throwsFormatException,
        );
      }
    });
  });

  test(
    'sync summary distinguishes this device, another device and no label',
    () {
      expect(
        forkSettingsSyncSummary(
          lastDevice: 'Google Pixel 9 Pro',
          thisDevice: 'Google Pixel 9 Pro',
        ),
        'From Google Pixel 9 Pro (this device) · BookOrbit',
      );
      expect(
        forkSettingsSyncSummary(
          lastDevice: 'DESKTOP-ABC',
          thisDevice: 'Google Pixel 9 Pro',
        ),
        'From DESKTOP-ABC · BookOrbit',
      );
      expect(
        forkSettingsSyncSummary(host: 'books.example'),
        'BookOrbit  ·  books.example',
      );
      expect(forkSettingsSyncSummary(), 'BookOrbit');
    },
  );

  test('describes applied, unchanged and failed restores', () {
    expect(
      const ForkSettingsRestoreResult(
        ForkSettingsRestoreOutcome.applied,
      ).describe(),
      'Settings copy restored',
    );
    expect(
      const ForkSettingsRestoreResult(
        ForkSettingsRestoreOutcome.unchanged,
      ).describe(),
      'Nothing changed',
    );
    expect(
      const ForkSettingsRestoreResult(
        ForkSettingsRestoreOutcome.failed,
      ).describe(),
      'Could not restore this settings copy',
    );
    expect(
      const ForkSettingsRestoreResult(
        ForkSettingsRestoreOutcome.failed,
        problem: kForkBoCopyUploadFailed,
      ).describe(),
      'Settings restored on this device. Upload to BookOrbit failed.',
    );
  });

  group('isDisabledResponse', () {
    String body(Map<String, Object?> m) => jsonEncode(m);

    test('a 403 carrying the switch-off code', () {
      expect(
        ForkBoSettingsSync.isDisabledResponse(
          403,
          body({'code': kForkBoSyncDisabledCode}),
        ),
        isTrue,
      );
      expect(
        ForkBoSettingsSync.isDisabledResponse(
          403,
          body({'errorCode': kForkBoSyncDisabledCode}),
        ),
        isTrue,
      );
    });

    test('any other refusal is not the switch', () {
      expect(
        ForkBoSettingsSync.isDisabledResponse(
          403,
          body({'code': 'API_KEY_READ_ONLY'}),
        ),
        isFalse,
      );
      expect(ForkBoSettingsSync.isDisabledResponse(403, 'Forbidden'), isFalse);
      expect(
        ForkBoSettingsSync.isDisabledResponse(
          401,
          body({'code': kForkBoSyncDisabledCode}),
        ),
        isFalse,
      );
      expect(ForkBoSettingsSync.isDisabledResponse(200, ''), isFalse);
    });
  });

  group('describeFor', () {
    test('success keeps upstream wording', () {
      expect(ForkBoSettingsSync.describeFor(SyncStatus.ok), isNull);
      expect(ForkBoSettingsSync.describeFor(SyncStatus.noRemote), isNull);
    });

    test('switch off wins over the status it was filed under', () {
      expect(
        ForkBoSettingsSync.describeFor(
          SyncStatus.network,
          serverDisabled: true,
        ),
        kForkBoSyncDisabled,
      );
    });

    test('no WebDAV wording for BookOrbit failures', () {
      expect(
        ForkBoSettingsSync.describeFor(SyncStatus.notConfigured),
        kForkBoSyncNotReady,
      );
      expect(
        ForkBoSettingsSync.describeFor(SyncStatus.authFailed),
        kForkBoSyncSignedOut,
      );
      expect(
        ForkBoSettingsSync.describeFor(SyncStatus.network, lastStatus: 413),
        kForkBoSyncTooLarge,
      );
      expect(
        ForkBoSettingsSync.describeFor(SyncStatus.network, lastStatus: 500),
        isNull,
      );
    });
  });

  group('staysLocalFor', () {
    test('the mode stays off the payload on BookOrbit', () {
      expect(
        ForkBoSettingsSync.staysLocalFor('themeMode', active: true),
        isTrue,
      );
    });
    test('the notification check stays with the phone on BookOrbit', () {
      const key = 'episodeNotifIntervalMinutes';
      expect(ForkBoSettingsSync.staysLocalFor(key, active: true), isTrue);
      expect(ForkBoSettingsSync.staysLocalFor(key, active: false), isFalse);
      // Whatever the theme does.
      expect(
        ForkBoSettingsSync.staysLocalFor(
          key,
          active: true,
          followsTheme: false,
        ),
        isTrue,
      );
      expect(
        ForkBoSettingsSync.staysLocalFor(
          'themeMode',
          active: true,
          followsTheme: false,
        ),
        isFalse,
      );
    });
    test('WebDAV keeps carrying it, and other settings travel', () {
      expect(
        ForkBoSettingsSync.staysLocalFor('themeMode', active: false),
        isFalse,
      );
      expect(
        ForkBoSettingsSync.staysLocalFor('defaultSpeed', active: true),
        isFalse,
      );
    });
  });

  test('a WebDAV account keeps upstream banner heading', () {
    expect(ForkBoSettingsSync.problemTitle(), isNull);
  });

  test('signed out of everything, WebDAV stays in charge', () {
    expect(ForkBoSettingsSync.active, isFalse);
    expect(
      ForkBoSettingsSync.describe(const SyncResult(SyncStatus.authFailed)),
      isNull,
    );
  });
}
