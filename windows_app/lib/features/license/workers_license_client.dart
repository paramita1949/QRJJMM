import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:jiemei_secure_backup/jiemei_secure_backup.dart';

import 'windows_credentials.dart';

typedef LicensePost = Future<LicenseHttpResponse> Function(
  Uri uri,
  Map<String, Object?> body,
);

class LicenseHttpResponse {
  const LicenseHttpResponse(this.statusCode, this.body);
  final int statusCode;
  final String body;
}

class WorkersLicenseClient {
  static final _uuid = RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
    caseSensitive: false,
  );
  static final _entitlement = RegExp(r'^[a-z][a-z0-9_]{1,63}$');

  WorkersLicenseClient({
    required NativeCrypto crypto,
    required this.publicKeySpki,
    required this.productId,
    this.urls = const [
      'https://jm2.019890311.xyz',
      'https://jm2.yongmu.com.cn',
    ],
    this.product = 'jiemei-qrscan-compare',
    this.issuer = 'workers-license-server-production',
    this.audience = 'licensed-app',
    LicenseCredentialStore? credentials,
    LicensePost? post,
    DateTime Function()? clock,
  })  : _crypto = crypto,
        _credentials = credentials ?? WindowsCredentials(),
        _post = post ?? _postJson,
        _clock = clock ?? DateTime.now {
    if (urls.isEmpty ||
        urls.length > 2 ||
        urls.any((value) => Uri.parse(value).scheme != 'https') ||
        _publicKey().length != 32) {
      throw const WorkersLicenseException('config');
    }
  }

  final NativeCrypto _crypto;
  final LicenseCredentialStore _credentials;
  final LicensePost _post;
  final DateTime Function() _clock;
  final List<String> urls;
  final String publicKeySpki;
  final String productId;
  final String product;
  final String issuer;
  final String audience;
  static const _clockTolerance = Duration(minutes: 5);
  DateTime? _lastObservedAt;
  DateTime? _clockAnchor;
  final _elapsed = Stopwatch()..start();

  Future<WorkersLicenseState> activate(
    String licenseKey, {
    String? deviceId,
  }) async {
    final stableDevice = deviceId ?? _read()?.deviceId ?? _newDeviceId();
    final data = await _request('/api/v1/licenses/activate', {
      'licenseKey': licenseKey.trim(),
      'product': product,
      'deviceId': stableDevice,
      'platform': 'windows',
    });
    final token = _string(data['token']);
    final claims = _verifyToken(token, stableDevice);
    final state =
        _state(claims, token, stableDevice, _int(data['revalidateAfterDays']));
    _save(state);
    return state;
  }

  Future<WorkersLicenseState> loadAndRefresh() async {
    final stored = _read();
    if (stored == null) {
      throw const WorkersLicenseException('activation_required');
    }
    final claims = _verifyToken(
      stored.token,
      stored.deviceId,
      allowOfflineExpired: true,
    );
    final dueAt = DateTime.parse(claims.issuedAt).add(
      Duration(days: stored.revalidateAfterDays),
    );
    // The unsigned refresh interval is only a network hint, never an access grant.
    final verified = _state(
        claims, stored.token, stored.deviceId, stored.revalidateAfterDays);
    _save(verified);
    final current = _now();
    if (current.isBefore(dueAt) &&
        current.isBefore(DateTime.parse(claims.offlineValidUntil))) {
      return checkCached();
    }
    try {
      final data = await _request('/api/v1/licenses/validate', {
        'activationToken': stored.token,
        'deviceId': stored.deviceId,
      });
      final replacement = _string(data['token']);
      final replacementClaims = _verifyToken(replacement, stored.deviceId);
      final state = _state(
        replacementClaims,
        replacement,
        stored.deviceId,
        _int(data['revalidateAfterDays']),
      );
      _save(state);
      return state;
    } on WorkersLicenseException catch (error) {
      if (error.code == 'network' || error.code == 'server_error') {
        // Recheck at the time of return, including time spent on the request.
        return checkCached();
      }
      rethrow;
    }
  }

  /// Validate local access synchronously, independently of refresh scheduling.
  WorkersLicenseState checkCached() {
    final stored = _read();
    if (stored == null) {
      throw const WorkersLicenseException('activation_required');
    }
    final claims = _verifyToken(stored.token, stored.deviceId);
    final state = _state(
        claims, stored.token, stored.deviceId, stored.revalidateAfterDays);
    _save(state);
    return state;
  }

  DateTime _now() {
    final wall = _clock().toUtc();
    var minimum = _lastObservedAt;
    final anchor = _clockAnchor;
    if (anchor != null) {
      final monotonic = anchor.add(_elapsed.elapsed);
      if (minimum == null || monotonic.isAfter(minimum)) minimum = monotonic;
    }
    if (minimum != null && wall.add(_clockTolerance).isBefore(minimum)) {
      throw const WorkersLicenseException('clock_rollback');
    }
    final current = minimum != null && wall.isBefore(minimum) ? minimum : wall;
    _lastObservedAt = current;
    _clockAnchor = current;
    _elapsed.reset();
    return current;
  }

  Future<void> deactivate() async {
    final stored = _read();
    if (stored == null) return;
    await _request('/api/v1/licenses/deactivate', {
      'activationToken': stored.token,
      'deviceId': stored.deviceId,
    });
    _credentials.delete();
  }

  _TokenClaims _verifyToken(
    String token,
    String deviceId, {
    bool allowOfflineExpired = false,
  }) {
    if (token.length > 10000) {
      throw const WorkersLicenseException('invalid_token');
    }
    final parts = token.split('.');
    if (parts.length != 3 || parts.any((part) => part.isEmpty)) {
      throw const WorkersLicenseException('invalid_token');
    }
    try {
      final header = _jsonObject(_base64Url(parts[0]));
      if (header['alg'] != 'EdDSA' ||
          header['typ'] != 'JWT' ||
          header['kid'] != 'default') {
        throw const WorkersLicenseException('token_mismatch');
      }
      final signature = _base64Url(parts[2]);
      final signed =
          Uint8List.fromList(ascii.encode('${parts[0]}.${parts[1]}'));
      if (!_crypto.sodium.crypto.sign.verifyDetached(
        message: signed,
        signature: signature,
        publicKey: _publicKey(),
      )) {
        throw const WorkersLicenseException('invalid_signature');
      }
      final claims = _jsonObject(_base64Url(parts[1]));
      const requiredClaims = {
        'version',
        'iss',
        'aud',
        'licenseId',
        'productId',
        'planId',
        'activationId',
        'deviceId',
        'issuedAt',
        'expiresAt',
        'offlineValidUntil',
        'entitlements',
      };
      const optionalClaims = {'activationVersion'};
      if (!requiredClaims.every(claims.containsKey) ||
          claims.keys.any(
            (key) =>
                !requiredClaims.contains(key) && !optionalClaims.contains(key),
          ) ||
          claims['version'] != 1 ||
          claims['iss'] != issuer ||
          claims['aud'] != audience ||
          claims['productId'] != productId ||
          claims['deviceId'] != deviceId) {
        throw const WorkersLicenseException('token_mismatch');
      }
      for (final id in [
        claims['licenseId'],
        claims['productId'],
        claims['planId'],
        claims['activationId'],
      ]) {
        if (!_uuid.hasMatch(_string(id))) {
          throw const WorkersLicenseException('token_mismatch');
        }
      }
      final generation = claims['activationVersion'];
      if (generation != null && (generation is! int || generation < 1)) {
        throw const WorkersLicenseException('token_mismatch');
      }
      final now = _now();
      final issued = _date(claims['issuedAt']);
      final offlineUntil = _date(claims['offlineValidUntil']);
      if (issued.isAfter(now.add(_clockTolerance))) {
        throw const WorkersLicenseException('clock_rollback');
      }
      if (offlineUntil.isBefore(issued)) {
        throw const WorkersLicenseException('token_mismatch');
      }
      final expiry = claims['expiresAt'];
      if (expiry != null && offlineUntil.isAfter(_date(expiry))) {
        throw const WorkersLicenseException('token_mismatch');
      }
      if (expiry != null && !_date(expiry).isAfter(now)) {
        throw const WorkersLicenseException('expired');
      }
      if (!allowOfflineExpired && !offlineUntil.isAfter(now)) {
        throw const WorkersLicenseException('offline_expired');
      }
      final entitlements = _stringList(claims['entitlements']);
      if (entitlements.length > 32 ||
          entitlements.any((right) => !_entitlement.hasMatch(right))) {
        throw const WorkersLicenseException('token_mismatch');
      }
      return _TokenClaims(
        _string(claims['licenseId']),
        _string(claims['issuedAt']),
        _string(claims['offlineValidUntil']),
        entitlements,
        expiry == null ? null : _string(expiry),
      );
    } on WorkersLicenseException {
      rethrow;
    } on FormatException {
      throw const WorkersLicenseException('invalid_token');
    } on Object {
      throw const WorkersLicenseException('invalid_signature');
    }
  }

  Uint8List _publicKey() {
    final der = base64.decode(publicKeySpki);
    const ed25519SpkiPrefix = [
      0x30,
      0x2a,
      0x30,
      0x05,
      0x06,
      0x03,
      0x2b,
      0x65,
      0x70,
      0x03,
      0x21,
      0x00,
    ];
    if (der.length != 44 ||
        !List<int>.generate(12, (index) => index).every(
          (index) => der[index] == ed25519SpkiPrefix[index],
        )) {
      throw const WorkersLicenseException('config');
    }
    return Uint8List.fromList(der.sublist(12));
  }

  Future<Map<String, Object?>> _request(
    String path,
    Map<String, Object?> body,
  ) async {
    WorkersLicenseException? failure;
    for (final base in urls) {
      try {
        final response = await _post(Uri.parse('$base$path'), body);
        if (response.statusCode >= 500) {
          failure = const WorkersLicenseException('server_error');
          continue;
        }
        final json = _jsonObject(utf8.encode(response.body));
        if (response.statusCode >= 200 && response.statusCode < 300) {
          return json;
        }
        final error = json['error'];
        final code = error is Map ? error['code'] : null;
        if (response.statusCode == 404 && code == 'NOT_FOUND') {
          failure = const WorkersLicenseException('server_error');
          continue;
        }
        throw WorkersLicenseException(
          code is String ? code.toLowerCase() : 'request_rejected',
        );
      } on WorkersLicenseException catch (error) {
        failure = error;
        if (error.code != 'server_error' && error.code != 'network') rethrow;
      } on Object {
        failure = const WorkersLicenseException('network');
      }
    }
    throw failure ?? const WorkersLicenseException('network');
  }

  WorkersLicenseState _state(
    _TokenClaims claims,
    String token,
    String deviceId,
    int revalidateAfterDays,
  ) =>
      WorkersLicenseState(
        licenseId: claims.licenseId,
        token: token,
        deviceId: deviceId,
        issuedAt: claims.issuedAt,
        offlineValidUntil: claims.offlineValidUntil,
        expiresAt: claims.expiresAt,
        entitlements: claims.entitlements,
        revalidateAfterDays: revalidateAfterDays,
        lastObservedAt: _now().toIso8601String(),
      );

  WorkersLicenseState? _read() {
    final value = _credentials.read();
    if (value == null || value.isEmpty) return null;
    try {
      final data = _jsonObject(utf8.encode(value));
      final observed = data['lastObservedAt'];
      if (observed != null) {
        final previous = _date(observed);
        if (_lastObservedAt == null || previous.isAfter(_lastObservedAt!)) {
          _lastObservedAt = previous;
        }
      }
      return WorkersLicenseState(
        licenseId: _string(data['licenseId']),
        token: _string(data['token']),
        deviceId: _string(data['deviceId']),
        issuedAt: _string(data['issuedAt']),
        offlineValidUntil: _string(data['offlineValidUntil']),
        expiresAt:
            data['expiresAt'] == null ? null : _string(data['expiresAt']),
        entitlements: _stringList(data['entitlements']),
        revalidateAfterDays: _int(data['revalidateAfterDays']),
        lastObservedAt: observed == null ? null : _string(observed),
      );
    } on Object {
      throw const WorkersLicenseException('stored_state');
    }
  }

  void _save(WorkersLicenseState state) {
    _credentials.write(jsonEncode(state.toJson()));
  }

  String _newDeviceId() =>
      'windows-${base64Url.encode(_crypto.sodium.randombytes.buf(32)).replaceAll('=', '')}';

  static Future<LicenseHttpResponse> _postJson(
    Uri uri,
    Map<String, Object?> body,
  ) async {
    final client = HttpClient()
      ..connectionTimeout = const Duration(seconds: 12)
      ..idleTimeout = const Duration(seconds: 12);
    try {
      final request = await client.postUrl(uri);
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(body));
      final response =
          await request.close().timeout(const Duration(seconds: 15));
      final text = await utf8.decoder.bind(response).join();
      return LicenseHttpResponse(response.statusCode, text);
    } on Object {
      rethrow;
    } finally {
      client.close(force: true);
    }
  }

  static DateTime _date(Object? value) =>
      DateTime.parse(_string(value)).toUtc();

  static Uint8List _base64Url(String input) =>
      Uint8List.fromList(base64Url.decode(base64Url.normalize(input)));

  static Map<String, Object?> _jsonObject(List<int> bytes) {
    final value = jsonDecode(utf8.decode(bytes));
    if (value is! Map<String, Object?>) {
      throw const FormatException('Expected a JSON object.');
    }
    return value;
  }

  static String _string(Object? value) {
    if (value is! String || value.isEmpty) {
      throw const WorkersLicenseException('invalid_response');
    }
    return value;
  }

  static int _int(Object? value) {
    if (value is! int || value < 0 || value > 365) {
      throw const WorkersLicenseException('invalid_response');
    }
    return value;
  }

  static List<String> _stringList(Object? value) {
    if (value is! List || value.any((entry) => entry is! String)) {
      throw const WorkersLicenseException('invalid_response');
    }
    return value.cast<String>();
  }
}

class WorkersLicenseState {
  const WorkersLicenseState({
    required this.licenseId,
    required this.token,
    required this.deviceId,
    required this.issuedAt,
    required this.offlineValidUntil,
    required this.expiresAt,
    required this.entitlements,
    required this.revalidateAfterDays,
    this.lastObservedAt,
  });

  final String licenseId;
  final String token;
  final String deviceId;
  final String issuedAt;
  final String offlineValidUntil;
  final String? expiresAt;
  final List<String> entitlements;
  final int revalidateAfterDays;
  final String? lastObservedAt;

  Map<String, Object?> toJson() => {
        'licenseId': licenseId,
        'token': token,
        'deviceId': deviceId,
        'issuedAt': issuedAt,
        'offlineValidUntil': offlineValidUntil,
        'expiresAt': expiresAt,
        'entitlements': entitlements,
        'revalidateAfterDays': revalidateAfterDays,
        if (lastObservedAt != null) 'lastObservedAt': lastObservedAt,
      };
}

class WorkersLicenseException implements Exception {
  const WorkersLicenseException(this.code);
  final String code;
  @override
  String toString() => 'WorkersLicenseException($code)';
}

class _TokenClaims {
  const _TokenClaims(
    this.licenseId,
    this.issuedAt,
    this.offlineValidUntil,
    this.entitlements,
    this.expiresAt,
  );

  final String licenseId;
  final String issuedAt;
  final String offlineValidUntil;
  final List<String> entitlements;
  final String? expiresAt;
}
