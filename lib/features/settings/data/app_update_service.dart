import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pub_semver/pub_semver.dart';

const _repository = 'KrocPDF/App';
const _channel = MethodChannel('com.krocpdf.app/updates');

class InstalledApp {
  const InstalledApp(this.version, this.abis);

  final String version;
  final List<String> abis;
}

class AppUpdate {
  const AppUpdate({
    required this.version,
    required this.notes,
    required this.downloadUrl,
    required this.size,
  });

  final Version version;
  final String notes;
  final Uri downloadUrl;
  final int size;

  static AppUpdate? fromRelease(
    Map<String, dynamic> release,
    InstalledApp installed,
  ) {
    if (release['draft'] == true || release['prerelease'] == true) return null;

    final tag = release['tag_name'] as String;
    final version = Version.parse(tag.startsWith('v') ? tag.substring(1) : tag);
    if (version.isPreRelease || version <= Version.parse(installed.version)) {
      return null;
    }

    final assets = (release['assets'] as List).cast<Map<String, dynamic>>();
    // Android reports supported ABIs in preference order.
    for (final abi in installed.abis) {
      final name = 'app-$abi-release.apk';
      for (final asset in assets) {
        if (asset['name'] != name) continue;
        final url = Uri.parse(asset['browser_download_url'] as String);
        final size = asset['size'] as int;
        if (url.scheme != 'https' ||
            url.host != 'github.com' ||
            url.userInfo.isNotEmpty ||
            url.pathSegments.join('/') !=
                '$_repository/releases/download/$tag/$name' ||
            size <= 0 ||
            size > 500 * 1024 * 1024) {
          throw const FormatException('Invalid update asset');
        }
        return AppUpdate(
          version: version,
          notes: release['body'] as String? ?? '',
          downloadUrl: url,
          size: size,
        );
      }
    }
    throw const FormatException('No compatible APK in the latest release');
  }
}

class AppUpdateService {
  Future<InstalledApp> installedApp() async {
    final info = await _channel.invokeMapMethod<String, dynamic>(
      'installedApp',
    );
    return InstalledApp(
      info!['version'] as String,
      (info['abis'] as List).cast<String>(),
    );
  }

  HttpClient _client() =>
      HttpClient()..connectionTimeout = const Duration(seconds: 15);

  Future<AppUpdate?> check(InstalledApp installed) async {
    final client = _client();
    try {
      final request = await client.getUrl(
        Uri.https('api.github.com', '/repos/$_repository/releases/latest'),
      );
      request.headers.set(
        HttpHeaders.acceptHeader,
        'application/vnd.github+json',
      );
      request.headers.set(HttpHeaders.userAgentHeader, 'KrocPDF');
      final response = await request.close().timeout(
        const Duration(seconds: 30),
      );
      if (response.statusCode == HttpStatus.notFound) return null;
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException('Update check failed: ${response.statusCode}');
      }
      final body = await response
          .timeout(const Duration(seconds: 30))
          .transform(utf8.decoder)
          .join();
      return AppUpdate.fromRelease(
        jsonDecode(body) as Map<String, dynamic>,
        installed,
      );
    } finally {
      client.close(force: true);
    }
  }

  Future<HttpClientResponse> _downloadResponse(
    HttpClient client,
    Uri url,
  ) async {
    for (var i = 0; i < 5; i++) {
      if (url.scheme != 'https' ||
          url.userInfo.isNotEmpty ||
          !const {
            'github.com',
            'release-assets.githubusercontent.com',
            'objects.githubusercontent.com',
          }.contains(url.host)) {
        throw const FormatException('Invalid download redirect');
      }
      final request = await client.getUrl(url);
      request.followRedirects = false;
      final response = await request.close().timeout(
        const Duration(seconds: 30),
      );
      if (!response.isRedirect) return response;
      final location = response.headers.value(HttpHeaders.locationHeader);
      await response.drain<void>().timeout(const Duration(seconds: 30));
      if (location == null) {
        throw const HttpException('Redirect response missing Location header');
      }
      url = url.resolve(location);
    }
    throw const HttpException('Too many download redirects');
  }

  Future<void> download(
    AppUpdate update,
    void Function(double fraction) onProgress,
  ) async {
    final cache = await getTemporaryDirectory();
    final directory = Directory('${cache.path}/updates');
    await directory.create(recursive: true);
    final partial = File('${directory.path}/update.part');
    final apk = File('${directory.path}/update.apk');
    final client = _client();

    try {
      if (await apk.exists()) await apk.delete();
      final response = await _downloadResponse(client, update.downloadUrl);
      if (response.statusCode != HttpStatus.ok) {
        throw HttpException('Download failed: ${response.statusCode}');
      }

      var received = 0;
      final deadline = Stopwatch()..start();
      final sink = await partial.open(mode: FileMode.write);
      try {
        await for (final chunk in response.timeout(
          const Duration(seconds: 30),
        )) {
          if (deadline.elapsed > const Duration(minutes: 10)) {
            throw TimeoutException('Download exceeded total time limit');
          }
          received += chunk.length;
          if (received > update.size) {
            throw const FormatException('Unexpected APK size');
          }
          await sink.writeFrom(chunk);
          onProgress(received / update.size);
        }
        if (received != update.size) {
          throw const FormatException('Incomplete APK download');
        }
      } finally {
        await sink.close();
      }
      await partial.rename(apk.path);
    } finally {
      client.close(force: true);
      if (await partial.exists()) await partial.delete();
    }
  }

  /// Returns false when Android requires permission to install unknown apps.
  Future<bool> install() async =>
      await _channel.invokeMethod<bool>('installUpdate') ?? false;
}
