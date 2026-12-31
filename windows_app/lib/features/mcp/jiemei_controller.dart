import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import '../license/windows_credentials.dart';
import 'jiemei_server.dart';
import 'jiemei_tools.dart';

class JiemeiController extends ChangeNotifier {
  JiemeiController(this.store, this.createTools, {this.port = 17689});
  final LicenseCredentialStore store;
  final JiemeiTools Function(bool canCreate) createTools;
  final int port;
  JiemeiServer? _server;
  bool enabled = false, allowCreate = false, busy = false;
  bool _disposed = false, _suspended = false;
  String? error;
  DateTime? lastHandshake;
  String _token = '';
  int _generation = 0;
  Future<void> _queue = Future.value();
  bool get running => _server != null && !busy;
  String? get url => _server?.url;

  String get jsonConfig => const JsonEncoder.withIndent('  ').convert({
        'mcpServers': {
          'JIEMEI': {
            'type': 'http',
            'url': url,
            'headers': {'Authorization': 'Bearer $_token'}
          }
        }
      });
  String get codexConfig =>
      '[mcp_servers.JIEMEI]\nurl = "$url"\nhttp_headers = { Authorization = "Bearer $_token" }\ntool_timeout_sec = 120';
  String get prompt =>
      '请使用本机已配置的 JIEMEI MCP（$url），先调用 system.get_context 验证连接，再按需查询库存、订单、出库和工作台。'
      '如需截图建单，先核对识别结果和箱数，再调用 orders.prepare_create；仅在我要求建单时调用 orders.commit_create，等待我在洁美电脑端确认并回读结果。';

  Future<void> load() {
    try {
      final raw = store.read();
      if (raw != null) {
        final data = jsonDecode(raw);
        final token = data['token'];
        if (token is! String ||
            !RegExp(r'^[A-Za-z0-9_-]{43}=$').hasMatch(token)) {
          throw const FormatException();
        }
        _token = token;
        enabled = true;
        allowCreate = data['create'] == true;
      }
    } catch (_) {
      error = '读取 MCP 凭据失败，请重新启用。';
    }
    return _restart();
  }

  Future<void> configure({bool? enable, bool? create, bool rotate = false}) {
    if (busy || _disposed) return _queue;
    error = null;
    try {
      enabled = enable ?? enabled;
      allowCreate = enabled && (create ?? allowCreate);
      if (enabled) {
        if (rotate || _token.isEmpty) _token = randomKey();
        store.write(jsonEncode({'token': _token, 'create': allowCreate}));
      } else {
        store.delete();
        _token = '';
      }
    } catch (_) {
      enabled = allowCreate = false;
      _token = '';
      error = '保存 MCP 设置失败，本次服务已停止。请检查 Windows 凭据管理器后重试。';
    }
    return _restart();
  }

  Future<void> suspend(bool value) {
    _suspended = value;
    return _restart();
  }

  Future<void> _restart() {
    final revision = ++_generation;
    _server?.tools.invalidate();
    busy = true;
    lastHandshake = null;
    if (!_disposed) {
      scheduleMicrotask(() {
        if (!_disposed) notifyListeners();
      });
    }
    _queue = _queue.then((_) async {
      try {
        final old = _server;
        _server = null;
        await old?.stop();
        if (_disposed || _suspended || !enabled || revision != _generation) {
          return;
        }
        error = null;
        final server = await JiemeiServer.start(
            createTools(allowCreate), _token,
            port: port);
        if (_disposed || revision != _generation) {
          await server.stop();
          return;
        }
        _server = server;
        server.onInitialized = () {
          if (_disposed || revision != _generation) return;
          lastHandshake = DateTime.now();
          notifyListeners();
        };
      } on SocketException {
        error = '本机端口 $port 启动失败。请检查是否有其他洁美实例在运行，再重试。';
      } catch (_) {
        error = 'MCP 启动失败，请重试。';
      } finally {
        if (!_disposed && revision == _generation) {
          busy = false;
          notifyListeners();
        }
      }
    });
    return _queue;
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(suspend(true));
    super.dispose();
  }
}
