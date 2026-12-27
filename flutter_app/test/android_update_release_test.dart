// ignore_for_file: avoid_print
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:qrscan_flutter/features/update/app_update_service.dart';

class ReleaseClient implements HttpClient {
  ReleaseClient(this.payload);
  final Object payload;
  Uri? requested;
  bool closed = false;
  @override
  Future<HttpClientRequest> getUrl(Uri uri) async {
    requested = uri;
    return ReleaseRequest(payload);
  }

  @override
  void close({bool force = false}) {
    closed = true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class ReleaseRequest implements HttpClientRequest {
  ReleaseRequest(this.payload);
  final Object payload;
  @override
  final HttpHeaders headers = ReleaseHeaders();
  @override
  Future<HttpClientResponse> close() async => ReleaseResponse(payload);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class ReleaseHeaders implements HttpHeaders {
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class ReleaseResponse extends Stream<List<int>> implements HttpClientResponse {
  ReleaseResponse(this.payload);
  final Object payload;
  @override
  int get statusCode => 200;
  @override
  StreamSubscription<List<int>> listen(void Function(List<int>)? onData,
          {Function? onError, void Function()? onDone, bool? cancelOnError}) =>
      Stream<List<int>>.value(utf8.encode(jsonEncode(payload))).listen(onData,
          onError: onError, onDone: onDone, cancelOnError: cancelOnError);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Map<String, Object?> android(String version,
        {bool draft = false, bool prerelease = false}) =>
    {
      'tag_name': 'auto-v$version-r356',
      'name': '洁美 Android v$version',
      'body': '改善手机端更新检查。',
      'draft': draft,
      'prerelease': prerelease,
      'assets': [
        {
          'name': 'jiemei-android-v$version-fixture.apk',
          'browser_download_url':
              'https://github.com/Booyong/JIEMEI/releases/download/auto-v$version-r356/app.apk'
        }
      ]
    };
const windows = {
  'tag_name': 'windows-v4.7.54',
  'name': '洁美 Windows 4.7.54',
  'assets': [
    {
      'name': 'Jiemei-Windows-v4.7.54-x64.zip',
      'browser_download_url':
          'https://github.com/Booyong/JIEMEI/releases/download/windows-v4.7.54/package.zip'
    }
  ]
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    PackageInfo.setMockInitialValues(
        appName: '洁美',
        packageName: 'com.jiemei.hualushui',
        version: '4.7.30',
        buildNumber: '30',
        buildSignature: 'fixture');
  });
  tearDown(() => debugDefaultTargetPlatformOverride = null);
  Future<AppUpdateInfo> check(ReleaseClient client) =>
      HttpOverrides.runZoned(() => const AppUpdateService().checkLatest(),
          createHttpClient: (_) => client);
  void current(String version) => PackageInfo.setMockInitialValues(
      appName: '洁美',
      packageName: 'com.jiemei.hualushui',
      version: version,
      buildNumber: '383',
      buildSignature: 'fixture');

  for (final versions in [
    ['4.9.9', '4.10.0', '4.10.1'],
    ['4.9.9', '4.10.1', '4.10.0'],
    ['4.10.0', '4.9.9', '4.10.1'],
    ['4.10.0', '4.10.1', '4.9.9'],
    ['4.10.1', '4.9.9', '4.10.0'],
    ['4.10.1', '4.10.0', '4.9.9'],
  ]) {
    test('highest stable APK is independent of order $versions', () async {
      current('4.9.9');
      final client = ReleaseClient([windows, ...versions.map(android)]);
      final info = await check(client);
      print(
          'ORDER=$versions SELECTED=${info.latestVersion} UPDATE=${info.hasUpdate}');
      expect(info.latestVersion, '4.10.1');
      expect(info.hasUpdate, isTrue);
      expect(info.apkName, 'jiemei-android-v4.10.1-fixture.apk');
      expect(info.apkUrl, contains('/auto-v4.10.1-r356/'));
      expect(info.releasePageUrl, endsWith('/auto-v4.10.1-r356'));
      expect(client.closed, isTrue);
    });
  }

  for (final scenario in [
    ('4.9.9', '4.10.0', true),
    ('4.9.9', '4.9.10', true),
    ('4.10.9', '4.11.0', true),
    ('4.99.9', '5.0.0', true),
    ('4.10.0', '4.10.0', false),
    ('4.10.1', '4.10.0', false),
  ]) {
    test('numeric version boundary ${scenario.$1} to ${scenario.$2}', () async {
      current(scenario.$1);
      final info = await check(ReleaseClient([
        android('4.8.9'),
        android(scenario.$2),
        android('4.9.0'),
      ]));
      print(
          'CURRENT=${scenario.$1} SELECTED=${info.latestVersion} UPDATE=${info.hasUpdate}');
      expect(info.latestVersion, scenario.$2);
      expect(info.hasUpdate, scenario.$3);
    });
  }

  test('real 4.9.9 then 4.10.0 release order detects the minor upgrade',
      () async {
    current('4.9.9');
    final info = await check(ReleaseClient([
      {...android('4.9.9'), 'published_at': '2026-12-27T10:41:15Z'},
      {...android('4.10.0'), 'published_at': '2026-12-27T11:14:06Z'},
      windows,
    ]));
    expect(info.latestVersion, '4.10.0');
    expect(info.hasUpdate, isTrue);
  });

  test('unusable newer releases never mask a valid stable APK', () async {
    current('4.9.9');
    final info = await check(ReleaseClient([
      android('99.0.0', draft: true),
      android('98.0.0', prerelease: true),
      {...android('97.0.0'), 'assets': <Object>[]},
      {
        ...android('96.0.0'),
        'assets': [
          {'name': 'empty.apk', 'browser_download_url': ''}
        ]
      },
      {...android('95.0.0'), 'tag_name': 'nightly', 'name': 'nightly'},
      windows,
      android('4.9.9'),
      android('4.10.0'),
    ]));
    expect(info.latestVersion, '4.10.0');
    expect(info.hasUpdate, isTrue);
  });

  test('invalid APK version gives a clear error instead of a false latest',
      () async {
    final client = ReleaseClient([
      {...android('99.0.0'), 'tag_name': 'nightly', 'name': 'nightly'},
    ]);
    await expectLater(check(client), throwsA(isA<AppUpdateException>()));
    expect(client.closed, isTrue);
  });

  test('mixed repository selects Android APK and exact release page', () async {
    final client =
        ReleaseClient([windows, android('4.7.31'), android('4.7.30')]);
    final info = await check(client);
    expect(client.requested!.path, '/repos/Booyong/JIEMEI/releases');
    expect(client.requested!.queryParameters['per_page'], '100');
    expect(info.currentVersion, '4.7.30');
    expect(info.latestVersion, '4.7.31');
    expect(info.hasUpdate, isTrue);
    expect(info.apkName, endsWith('.apk'));
    expect(info.apkUrl, contains('/auto-v4.7.31-r356/'));
    expect(info.releasePageUrl,
        'https://github.com/Booyong/JIEMEI/releases/tag/auto-v4.7.31-r356');
    expect(client.closed, isTrue);
    print(
        'ANDROID_UPDATE current4.7.30 latest4.7.31 WindowsZIPIgnored=true exactAPKPage=true update=true');
  });
  test('draft and prerelease APKs never replace stable Android update',
      () async {
    final info = await check(ReleaseClient([
      android('4.9.0', draft: true),
      android('4.8.0', prerelease: true),
      windows,
      android('4.7.31')
    ]));
    expect(info.latestVersion, '4.7.31');
    expect(info.hasUpdate, isTrue);
  });
  test('Windows-only release list does not advertise an Android update',
      () async {
    final client = ReleaseClient([windows]);
    await expectLater(check(client), throwsA(isA<AppUpdateException>()));
    expect(client.closed, isTrue);
  });
  test('same Android version is not an update despite newer Windows ZIP',
      () async {
    final info = await check(ReleaseClient([windows, android('4.7.30')]));
    expect(info.latestVersion, '4.7.30');
    expect(info.hasUpdate, isFalse);
    expect(info.apkName, endsWith('.apk'));
  });
}
