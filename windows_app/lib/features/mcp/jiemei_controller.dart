import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import '../license/windows_credentials.dart';
import 'jiemei_server.dart';
import 'jiemei_skills.dart';
import 'jiemei_tools.dart';

class JiemeiController extends ChangeNotifier {
  JiemeiController(this.store, this.createTools,
      {this.port = 17689, JiemeiSkills? skills})
      : skills = skills ?? JiemeiSkills();
  final JiemeiSkills skills;
  bool savingSkill = false;
  String? skillError;

  Future<void> toggleSkill(JiemeiSkill skill, bool enabled) async {
    if (_disposed || savingSkill || busy) return;
    savingSkill = true;
    skillError = null;
    notifyListeners();
    try {
      await skills.setEnabled(skill, enabled);
    } catch (_) {
      skillError = '技能设置保存失败，已保留原设置。请重试。';
    } finally {
      savingSkill = false;
      if (!_disposed) notifyListeners();
    }
  }

  final LicenseCredentialStore store;
  final JiemeiTools Function(
      bool canCreate, JiemeiSkills skills, bool canReadDatabase) createTools;
  final int port;
  JiemeiServer? _server;
  bool enabled = false,
      allowCreate = false,
      allowDatabase = false,
      busy = false;
  bool _disposed = false, _suspended = false;
  String? error;
  DateTime? lastHandshake;
  String _token = '';
  int _generation = 0;
  Future<void> _queue = Future.value();
  bool get running => _server != null && !busy;
  String? get url => _server?.url;

  String get jsonConfig => _jsonConfig(_token);
  String _jsonConfig(String token) =>
      const JsonEncoder.withIndent('  ').convert({
        'mcpServers': {
          'JIEMEI': {
            'type': 'http',
            'url': url,
            'headers': {'Authorization': 'Bearer $token'}
          }
        }
      });
  String get codexConfig =>
      '[mcp_servers.JIEMEI]\nurl = "$url"\nhttp_headers = { Authorization = "Bearer $_token" }\ntool_timeout_sec = 120';
  // The chat template never includes the local client credential.
  String get prompt => [
        '请帮我在当前 AI 客户端连接本机的 JIEMEI MCP。若已有同名连接，请优先复用，保留其他服务配置。',
        '传输：Streamable HTTP；地址：$url。请按客户端支持的格式适配以下 JSON 模板：',
        _jsonConfig('<JIEMEI_TOKEN>'),
        '占位符不是密钥。请提示我在本机 MCP 设置中填写凭据，或使用洁美「MCP 连接」中复制的 JSON / TOML。不要在聊天中索取或输出密钥。',
        '连接后调用 system.get_context 验证，再用 skills.get 查看内置技能。若客户端不支持直接配置，请给出手动步骤。只按我的要求执行业务操作，建单前须在洁美电脑端复核。'
      ].join('\n');

  Future<void> load() async {
    busy = true;
    try {
      await skills.load();
    } catch (_) {
      skillError = '读取技能偏好失败，当前使用默认设置。';
    }
    if (_disposed) return;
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
        allowDatabase = data['database'] == true;
      }
    } catch (_) {
      error = '读取 MCP 凭据失败，请重新启用。';
    }
    return _restart();
  }

  Future<void> configure(
      {bool? enable, bool? create, bool? database, bool rotate = false}) {
    if (busy || _disposed) return _queue;
    error = null;
    try {
      enabled = enable ?? enabled;
      allowCreate = enabled && (create ?? allowCreate);
      allowDatabase = enabled && (database ?? allowDatabase);
      if (enabled) {
        if (rotate || _token.isEmpty) _token = randomKey();
        store.write(jsonEncode({
          'token': _token,
          'create': allowCreate,
          'database': allowDatabase
        }));
      } else {
        store.delete();
        _token = '';
      }
    } catch (_) {
      enabled = allowCreate = allowDatabase = false;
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
            createTools(allowCreate, skills, allowDatabase), _token,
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
