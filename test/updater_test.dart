import 'package:financial_app/data/updater.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> release(String tag, List<String> assets) => {
  'tag_name': tag,
  'draft': false,
  'prerelease': false,
  'assets': [
    for (final name in assets)
      {
        'name': name,
        'browser_download_url': 'https://example.com/$name',
        'size': 1234,
        'digest': 'sha256:ABCDEF',
      },
  ],
};

void main() {
  test('compares versions component by component', () {
    expect(isNewerVersion('v1.2.2', 'v1.2.1'), isTrue);
    expect(isNewerVersion('v1.3.0', 'v1.2.9'), isTrue);
    expect(isNewerVersion('v2.0.0', 'v1.9.9'), isTrue);
    expect(isNewerVersion('v1.2.1', 'v1.2.1'), isFalse);
    expect(isNewerVersion('v1.2.0', 'v1.2.1'), isFalse);
    expect(isNewerVersion('latest', 'v1.2.1'), isFalse);
  });

  test('picks the file for the platform from a newer release', () {
    final json = release('v1.2.2', [
      'FinancialApp-v1.2.2-windows.zip',
      'FinancialApp-v1.2.2.apk',
    ]);
    final windows = selectUpdate(json, UpdatePlatform.windows, 'v1.2.1')!;
    expect(windows.name, 'FinancialApp-v1.2.2-windows.zip');
    expect(windows.version, 'v1.2.2');
    expect(windows.size, 1234);
    expect(windows.sha256, 'abcdef');
    final android = selectUpdate(json, UpdatePlatform.android, 'v1.2.1')!;
    expect(android.name, 'FinancialApp-v1.2.2.apk');
  });

  test('ignores old releases, missing files and drafts', () {
    final windowsOnly = release('v1.2.2', ['FinancialApp-v1.2.2-windows.zip']);
    expect(selectUpdate(windowsOnly, UpdatePlatform.android, 'v1.2.1'), isNull);
    expect(selectUpdate(windowsOnly, UpdatePlatform.windows, 'v1.2.2'), isNull);
    expect(
      selectUpdate(
        {...windowsOnly, 'draft': true},
        UpdatePlatform.windows,
        'v1.2.1',
      ),
      isNull,
    );
    // A file of another version attached by mistake.
    final mismatched = release('v1.2.3', ['FinancialApp-v1.2.2-windows.zip']);
    expect(selectUpdate(mismatched, UpdatePlatform.windows, 'v1.2.1'), isNull);
  });
}
