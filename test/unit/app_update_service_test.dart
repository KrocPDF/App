import 'package:flutter_test/flutter_test.dart';
import 'package:krocpdf/features/settings/data/app_update_service.dart';

Map<String, dynamic> release(String tag, List<String> abis) => {
  'tag_name': tag,
  'draft': false,
  'prerelease': false,
  'body': 'Changes',
  'assets': [
    for (final abi in abis)
      {
        'name': 'app-$abi-release.apk',
        'size': 1024,
        'browser_download_url':
            'https://github.com/roshancodespace/KrockPDF-App/releases/download/$tag/app-$abi-release.apk',
      },
  ],
};

void main() {
  const installed = InstalledApp('1.2.0', ['arm64-v8a', 'armeabi-v7a']);

  test('selects the preferred ABI regardless of release asset order', () {
    final update = AppUpdate.fromRelease(
      release('v1.10.0', ['armeabi-v7a', 'arm64-v8a']),
      installed,
    );

    expect(update?.version.toString(), '1.10.0');
    expect(update?.downloadUrl.path, endsWith('app-arm64-v8a-release.apk'));
    expect(update?.notes, 'Changes');
  });

  test('falls back to a supported secondary ABI', () {
    final update = AppUpdate.fromRelease(
      release('v1.3.0', ['armeabi-v7a']),
      installed,
    );
    expect(update?.downloadUrl.path, endsWith('app-armeabi-v7a-release.apk'));
  });

  test('ignores equal, older and prerelease versions', () {
    for (final tag in ['v1.2.0', 'v1.1.0', 'v1.3.0-beta.1']) {
      expect(
        AppUpdate.fromRelease(release(tag, ['arm64-v8a']), installed),
        isNull,
      );
    }
  });

  test('never returns an incompatible APK', () {
    expect(
      () => AppUpdate.fromRelease(release('v1.3.0', ['x86_64']), installed),
      throwsFormatException,
    );
  });

  test('rejects a download from another host', () {
    final data = release('v1.3.0', ['arm64-v8a']);
    (data['assets'] as List).first['browser_download_url'] =
        'https://example.com/app-arm64-v8a-release.apk';
    expect(
      () => AppUpdate.fromRelease(data, installed),
      throwsFormatException,
    );
  });
}
