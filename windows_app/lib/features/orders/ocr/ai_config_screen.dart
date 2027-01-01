import 'package:qrscan_windows/shared/widgets/desktop_notice.dart';
import 'dart:async';
import '../../mcp/jiemei_controller.dart';
import '../../mcp/jiemei_settings.dart';
import '../../desktop/desktop_feedback.dart';

import 'package:flutter/material.dart';
import 'package:qrscan_windows/features/orders/ocr/ai_config_store.dart';
import 'package:qrscan_windows/shared/theme/app_theme.dart';
import 'package:qrscan_windows/shared/widgets/page_title.dart';

class AiConfigScreen extends StatefulWidget {
  const AiConfigScreen({
    super.key,
    this.configStore = const FileAiConfigStore(),
    this.desktop = false,
    this.mcp,
  });

  final FileAiConfigStore configStore;
  final bool desktop;
  final JiemeiController? mcp;

  @override
  State<AiConfigScreen> createState() => _AiConfigScreenState();
}

class _AiConfigScreenState extends State<AiConfigScreen> {
  final _formKey = GlobalKey<FormState>();
  final _apiKeyController = TextEditingController();
  final _modelController = TextEditingController();
  final _modelscopeTokenController = TextEditingController();
  final _modelscopeModelController = TextEditingController();
  final _paddleOcrTokenController = TextEditingController();
  final _paddleOcrModelController = TextEditingController();
  List<String> _geminiModelPresets = [];
  List<String> _modelScopeModelPresets = [];
  List<String> _paddleOcrModelPresets = [];
  late Future<void> _loadFuture;
  Timer? _autoSaveTimer;
  bool _saving = false;
  String? _desktopMessage;
  bool _desktopFailed = false;
  Future<void> _saveQueue = Future.value();
  int _saveRevision = 0;
  bool _autoSaveReady = false;
  String _provider = AiOcrConfig.defaultProvider;
  String _ocrPromptPreset = AiOcrConfig.defaultOcrPromptPreset;

  @override
  void initState() {
    super.initState();
    for (final controller in [
      _apiKeyController,
      _modelController,
      _modelscopeTokenController,
      _modelscopeModelController,
      _paddleOcrTokenController,
      _paddleOcrModelController,
    ]) {
      controller.addListener(_scheduleAutoSave);
    }
    _loadFuture = _load();
  }

  @override
  void dispose() {
    _autoSaveTimer?.cancel();
    if (_autoSaveReady && _selectedConfigError() == null) {
      _saveDraftSilently();
    }
    _apiKeyController.dispose();
    _modelController.dispose();
    _modelscopeTokenController.dispose();
    _modelscopeModelController.dispose();
    _paddleOcrTokenController.dispose();
    _paddleOcrModelController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final config = await widget.configStore.load();
    if (!mounted) {
      return;
    }
    setState(() {
      _provider = config.provider;
      _apiKeyController.text = config.geminiApiKey;
      _modelController.text = config.geminiModel;
      _modelscopeTokenController.text = config.modelscopeToken;
      _modelscopeModelController.text = config.modelscopeModel;
      _paddleOcrTokenController.text = config.paddleOcrToken;
      _paddleOcrModelController.text = config.paddleOcrModel;
      _geminiModelPresets = [...config.geminiModelPresets];
      _modelScopeModelPresets = [...config.modelScopeModelPresets];
      _paddleOcrModelPresets = [...config.paddleOcrModelPresets];
      _ocrPromptPreset = config.ocrPromptPreset;
      if (_provider != AiOcrConfig.defaultProvider &&
          _provider != AiOcrConfig.modelscopeProvider &&
          _provider != AiOcrConfig.paddleOcrProvider) {
        _provider = AiOcrConfig.defaultProvider;
      }
      _autoSaveReady = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    if (widget.desktop) return _desktopBody(context);
    final selectedMeta = _providerMeta(_provider);
    return Scaffold(
      bottomNavigationBar: SafeArea(
        child: Container(
          padding: const EdgeInsets.fromLTRB(18, 10, 18, 16),
          decoration: const BoxDecoration(
            color: Colors.white,
            border: Border(top: BorderSide(color: Color(0xFFE5EAF3))),
          ),
          child: FilledButton.icon(
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(52),
              textStyle: const TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w900,
              ),
            ),
            onPressed: _saving ? null : _save,
            icon: _saving
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.save_outlined),
            label: Text(
              _saving
                  ? '保存中'
                  : _provider == AiOcrConfig.modelscopeProvider &&
                          !_isSelectedProviderConfigured
                      ? '保存魔搭配置'
                      : '保存并启用 ${selectedMeta.name}',
            ),
          ),
        ),
      ),
      body: SafeArea(
        child: FutureBuilder<void>(
          future: _loadFuture,
          builder: (context, snapshot) {
            return Form(
              key: _formKey,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(18, 18, 18, 110),
                children: [
                  PageTitle(
                    icon: selectedMeta.icon,
                    title: 'AI配置',
                    subtitle: '拍照识别服务与接口凭据',
                  ),
                  const SizedBox(height: 14),
                  _StatusPanel(
                    meta: selectedMeta,
                    configured: _isSelectedProviderConfigured,
                  ),
                  const SizedBox(height: 14),
                  _SectionShell(
                    title: '默认使用',
                    subtitle: '',
                    child: Row(
                      key: const Key('providerHorizontalList'),
                      children: [
                        Expanded(
                          child: _ProviderCard(
                            key: const Key('providerCard-gemini'),
                            meta: _providerMeta(AiOcrConfig.defaultProvider),
                            selected: _provider == AiOcrConfig.defaultProvider,
                            onTap: () => _selectProvider(
                              AiOcrConfig.defaultProvider,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _ProviderCard(
                            key: const Key('providerCard-modelscope'),
                            meta: _providerMeta(AiOcrConfig.modelscopeProvider),
                            selected:
                                _provider == AiOcrConfig.modelscopeProvider,
                            onTap: () => _selectProvider(
                              AiOcrConfig.modelscopeProvider,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _ProviderCard(
                            key: const Key('providerCard-paddleocr'),
                            meta: _providerMeta(AiOcrConfig.paddleOcrProvider),
                            selected:
                                _provider == AiOcrConfig.paddleOcrProvider,
                            onTap: () => _selectProvider(
                              AiOcrConfig.paddleOcrProvider,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  _SectionShell(
                    title: '识别策略',
                    subtitle: '',
                    child: Row(
                      children: [
                        Expanded(
                          child: _PromptPresetCard(
                            key: const Key('promptPreset-waybill-v2'),
                            title: '增强(识别优化)',
                            selected: _ocrPromptPreset ==
                                AiOcrConfig.ocrPromptPresetWaybillTemplateV2,
                            onTap: () => _selectPromptPreset(
                              AiOcrConfig.ocrPromptPresetWaybillTemplateV2,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: _PromptPresetCard(
                            key: const Key('promptPreset-general'),
                            title: '通用',
                            selected: _ocrPromptPreset ==
                                AiOcrConfig.ocrPromptPresetGeneral,
                            onTap: () => _selectPromptPreset(
                              AiOcrConfig.ocrPromptPresetGeneral,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  _SectionShell(
                    title: '',
                    subtitle: '',
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 180),
                      switchInCurve: Curves.easeOut,
                      switchOutCurve: Curves.easeIn,
                      child: _providerFields(),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  bool get _isSelectedProviderConfigured {
    if (_provider == AiOcrConfig.modelscopeProvider) {
      return _modelscopeTokenController.text.trim().isNotEmpty &&
          _modelscopeModelController.text.trim().isNotEmpty;
    }
    if (_provider == AiOcrConfig.paddleOcrProvider) {
      return _paddleOcrTokenController.text.trim().isNotEmpty &&
          _paddleOcrModelController.text.trim().isNotEmpty;
    }
    return _apiKeyController.text.trim().isNotEmpty &&
        _modelController.text.trim().isNotEmpty;
  }

  Widget _providerFields() {
    if (_provider == AiOcrConfig.modelscopeProvider) {
      return _ModelScopeFields(
        key: const ValueKey('modelScopeFields'),
        apiKeyController: _modelscopeTokenController,
        modelController: _modelscopeModelController,
        presets: _modelScopeModelPresets,
        onApplyPreset: (model) =>
            _applyModelPreset(_modelscopeModelController, model),
        onAddPreset: (model) =>
            _addModelPreset(AiOcrConfig.modelscopeProvider, model),
        onRemovePreset: (model) => _deleteModelPreset(
          AiOcrConfig.modelscopeProvider,
          model,
        ),
      );
    }
    if (_provider == AiOcrConfig.paddleOcrProvider) {
      return _PaddleOcrFields(
        key: const ValueKey('paddleOcrFields'),
        tokenController: _paddleOcrTokenController,
        modelController: _paddleOcrModelController,
        presets: _paddleOcrModelPresets,
        onApplyPreset: (model) =>
            _applyModelPreset(_paddleOcrModelController, model),
        onAddPreset: (model) =>
            _addModelPreset(AiOcrConfig.paddleOcrProvider, model),
        onRemovePreset: (model) => _deleteModelPreset(
          AiOcrConfig.paddleOcrProvider,
          model,
        ),
      );
    }
    return _GeminiFields(
      key: const ValueKey('geminiFields'),
      apiKeyController: _apiKeyController,
      modelController: _modelController,
      presets: _geminiModelPresets,
      onApplyPreset: (model) => _applyModelPreset(_modelController, model),
      onAddPreset: (model) =>
          _addModelPreset(AiOcrConfig.defaultProvider, model),
      onRemovePreset: (model) => _deleteModelPreset(
        AiOcrConfig.defaultProvider,
        model,
      ),
    );
  }

  void _selectProvider(String provider) {
    if (_provider == provider) {
      return;
    }
    setState(() {
      _provider = provider;
      _showNativeKey = false;
      _showPresets = false;
    });
    _scheduleAutoSave();
  }

  void _selectPromptPreset(String preset) {
    if (_ocrPromptPreset == preset) {
      return;
    }
    setState(() => _ocrPromptPreset = preset);
    _scheduleAutoSave();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) {
      return;
    }
    final selectedError = _selectedConfigError();
    if (selectedError != null) {
      DesktopNotice.of(context).showSnackBar(
        SnackBar(content: Text(selectedError)),
      );
      return;
    }
    _autoSaveTimer?.cancel();
    final revision = ++_saveRevision;
    setState(() => _saving = true);
    try {
      final config = _currentConfig();
      final queued = _saveQueue.then((_) => widget.configStore.save(config));
      _saveQueue = queued.catchError((_) {});
      await queued;
      if (!mounted || revision != _saveRevision) return;
      setState(() {
        _desktopMessage = '配置已保存';
        _desktopFailed = false;
      });
      if (!widget.desktop) {
        DesktopNotice.of(context)
            .showSnackBar(const SnackBar(content: Text('AI配置已保存')));
      }
    } catch (_) {
      if (mounted && revision == _saveRevision) {
        setState(() {
          _desktopMessage = '保存失败，当前输入仍保留。请检查数据目录权限后重试';
          _desktopFailed = true;
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String? _selectedConfigError() {
    if (_provider == AiOcrConfig.modelscopeProvider) {
      // 允许保存空模型配置；实际识别时再校验密钥和模型。
      return null;
    }
    if (_provider == AiOcrConfig.paddleOcrProvider) {
      return _paddleOcrTokenController.text.trim().isNotEmpty &&
              _paddleOcrModelController.text.trim().isNotEmpty
          ? null
          : '请填写飞桨OCR Token 和模型';
    }
    return _apiKeyController.text.trim().isNotEmpty &&
            _modelController.text.trim().isNotEmpty
        ? null
        : '请填写 Gemini API Key 并选择模型';
  }

  AiOcrConfig _currentConfig() {
    return AiOcrConfig(
      provider: _provider,
      geminiApiKey: _apiKeyController.text.trim(),
      geminiModel: _modelController.text.trim(),
      tencentSecretId: '',
      tencentSecretKey: '',
      tencentRegion: AiOcrConfig.defaultTencentRegion,
      aliyunAccessKeyId: '',
      aliyunAccessKeySecret: '',
      aliyunEndpoint: AiOcrConfig.defaultAliyunEndpoint,
      baiduApiKey: '',
      baiduSecretKey: '',
      modelscopeToken: _modelscopeTokenController.text.trim(),
      modelscopeModel: _modelscopeModelController.text.trim(),
      paddleOcrToken: _paddleOcrTokenController.text.trim(),
      paddleOcrModel: _paddleOcrModelController.text.trim(),
      openRouterApiKey: '',
      openRouterModel: AiOcrConfig.defaultOpenRouterModel,
      geminiModelPresets: _geminiModelPresets,
      modelScopeModelPresets: _modelScopeModelPresets,
      paddleOcrModelPresets: _paddleOcrModelPresets,
      openRouterModelPresets: AiOcrConfig.defaultOpenRouterModelPresets,
      ocrPromptPreset: _ocrPromptPreset,
    );
  }

  void _applyModelPreset(TextEditingController controller, String model) {
    setState(() {
      controller.text = model;
    });
  }

  void _addModelPreset(String provider, String model) {
    final normalized = model.trim();
    if (normalized.isEmpty) {
      return;
    }
    final controller = _modelControllerByProvider(provider);
    controller.text = normalized;
    controller.selection = TextSelection.fromPosition(
      TextPosition(offset: normalized.length),
    );
    setState(() {
      final presets = _presetsByProvider(provider);
      if (!presets.contains(normalized)) {
        presets.add(normalized);
      }
    });
    _scheduleAutoSave();
  }

  void _deleteModelPreset(String provider, String model) {
    final controller = _modelControllerByProvider(provider);
    final removeTarget = model.trim();
    final shouldReset = controller.text.trim() == removeTarget;
    final nextModel = _presetsByProvider(provider).firstWhere(
      (item) => item.trim() != removeTarget,
      orElse: () => '',
    );
    setState(() {
      _presetsByProvider(provider).remove(model);
      if (shouldReset && !widget.desktop) {
        controller.text = nextModel.trim();
      }
    });
    _scheduleAutoSave();
  }

  List<String> _presetsByProvider(String provider) {
    if (provider == AiOcrConfig.modelscopeProvider) {
      return _modelScopeModelPresets;
    }
    if (provider == AiOcrConfig.paddleOcrProvider) {
      return _paddleOcrModelPresets;
    }
    return _geminiModelPresets;
  }

  TextEditingController _modelControllerByProvider(String provider) {
    if (provider == AiOcrConfig.modelscopeProvider) {
      return _modelscopeModelController;
    }
    if (provider == AiOcrConfig.paddleOcrProvider) {
      return _paddleOcrModelController;
    }
    return _modelController;
  }

  void _scheduleAutoSave() {
    if (!_autoSaveReady) return;
    if (widget.desktop) {
      _saveRevision++;
      setState(() => _desktopMessage = null);
    }
    _autoSaveTimer?.cancel();
    if (_selectedConfigError() != null) {
      return;
    }
    _autoSaveTimer = Timer(const Duration(milliseconds: 450), () {
      _saveDraftSilently();
    });
  }

  void _saveDraftSilently() {
    final revision = ++_saveRevision, config = _currentConfig();
    final queued = _saveQueue.then((_) => widget.configStore.save(config));
    _saveQueue = queued.catchError((_) {});
    unawaited(queued.then((_) {
      if (mounted && revision == _saveRevision) {
        setState(() {
          _desktopMessage = '已自动保存';
          _desktopFailed = false;
        });
      }
    }).catchError((_) {
      if (mounted && revision == _saveRevision) {
        setState(() {
          _desktopMessage = '自动保存失败，输入保留；请重试保存';
          _desktopFailed = true;
        });
      }
    }));
  }

  bool _showNativeKey = false;
  Widget _nativeProviderFields() {
    final key = _provider == AiOcrConfig.modelscopeProvider
        ? _modelscopeTokenController
        : _provider == AiOcrConfig.paddleOcrProvider
            ? _paddleOcrTokenController
            : _apiKeyController;
    final model = _modelControllerByProvider(_provider);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      TextField(
          controller: key,
          obscureText: !_showNativeKey,
          enableSuggestions: false,
          autocorrect: false,
          decoration: InputDecoration(
              labelText: _provider == AiOcrConfig.paddleOcrProvider
                  ? 'Token'
                  : 'API Key',
              suffixIcon: IconButton(
                  tooltip: _showNativeKey ? '隐藏凭据' : '显示凭据',
                  onPressed: () =>
                      setState(() => _showNativeKey = !_showNativeKey),
                  icon: Icon(_showNativeKey
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined)))),
      const SizedBox(height: 16),
      TextField(
          controller: model,
          decoration:
              const InputDecoration(labelText: '模型 ID', hintText: '输入完整模型名称…')),
    ]);
  }

  bool _showPresets = false;
  Widget _desktopBody(BuildContext context) {
    final mcp = widget.mcp;
    final recognition = FutureBuilder<void>(
        future: _loadFuture,
        builder: (context, snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snap.hasError) {
            return Center(
                child: TextButton(
                    onPressed: () => setState(() => _loadFuture = _load()),
                    child: const Text('配置读取失败 · 重试')));
          }
          return Form(
              key: _formKey,
              child: LayoutBuilder(builder: (context, box) {
                final wide = AiSettingsColumns.fits(context, box.maxWidth);
                final theme = Theme.of(context);
                final model = _modelControllerByProvider(_provider);
                final active = model.text.trim();
                final presets = _presetsByProvider(_provider).toSet().toList()
                  ..sort((a, b) => a == b
                      ? 0
                      : a == active
                          ? -1
                          : b == active
                              ? 1
                              : a.compareTo(b));
                final saved = presets.contains(active);
                final error = _selectedConfigError();
                final selection = AiSettingsPanel('识别服务', [
                  Wrap(spacing: 8, runSpacing: 6, children: [
                    for (final p in [
                      AiOcrConfig.defaultProvider,
                      AiOcrConfig.modelscopeProvider,
                      AiOcrConfig.paddleOcrProvider
                    ])
                      if (wide)
                        ListTile(
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8)),
                            leading: Icon(_providerMeta(p).icon, size: 20),
                            title: Text(_providerMeta(p).name),
                            selected: p == _provider,
                            selectedTileColor:
                                theme.colorScheme.primaryContainer,
                            trailing: p == _provider
                                ? const Icon(Icons.check, size: 18)
                                : null,
                            onTap: () => _selectProvider(p))
                      else
                        ChoiceChip(
                            label: Text(_providerMeta(p).name),
                            selected: p == _provider,
                            onSelected: (_) => _selectProvider(p))
                  ]),
                  const Divider(height: 22),
                  Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        SizedBox(
                            width: wide ? double.infinity : null,
                            child: Text('识别策略',
                                style: theme.textTheme.titleSmall)),
                        for (final (preset, title) in [
                          (
                            AiOcrConfig.ocrPromptPresetWaybillTemplateV2,
                            '增强识别'
                          ),
                          (AiOcrConfig.ocrPromptPresetGeneral, '通用识别')
                        ])
                          ChoiceChip(
                              label: Text(title),
                              selected: preset == _ocrPromptPreset,
                              onSelected: (_) => _selectPromptPreset(preset))
                      ])
                ]);
                return AiSettingsColumns(
                    leading: selection,
                    detail: AiSettingsPanel(
                        '${_providerMeta(_provider).name} · 接口与模型',
                        key: const ValueKey('ai-model'),
                        [
                          Text(
                              _isSelectedProviderConfigured
                                  ? '凭据已填写，尚未验证连接。'
                                  : '识别前请填写凭据和模型 ID。',
                              style: theme.textTheme.bodySmall),
                          const SizedBox(height: 18),
                          _nativeProviderFields(),
                          const SizedBox(height: 8),
                          Wrap(
                              alignment: WrapAlignment.spaceBetween,
                              spacing: 8,
                              runSpacing: 4,
                              children: [
                                TextButton.icon(
                                    onPressed: presets.isEmpty
                                        ? null
                                        : () => setState(
                                            () => _showPresets = !_showPresets),
                                    icon: Icon(
                                        _showPresets
                                            ? Icons.expand_less
                                            : Icons.expand_more,
                                        size: 18),
                                    label: Text('收藏模型（${presets.length}）')),
                                TextButton.icon(
                                    onPressed: active.isEmpty || saved
                                        ? null
                                        : () =>
                                            _addModelPreset(_provider, active),
                                    icon: Icon(
                                        saved ? Icons.star : Icons.star_border,
                                        size: 18),
                                    label: Text(saved ? '已收藏' : '收藏当前模型'))
                              ]),
                          if (_showPresets)
                            for (final item in presets)
                              Row(children: [
                                Expanded(
                                    child: TextButton.icon(
                                        style: TextButton.styleFrom(
                                            alignment: Alignment.centerLeft,
                                            foregroundColor: item == active
                                                ? theme.colorScheme.primary
                                                : theme.colorScheme.onSurface),
                                        onPressed: () =>
                                            _applyModelPreset(model, item),
                                        icon: Icon(
                                            item == active
                                                ? Icons.check_circle
                                                : Icons.circle_outlined,
                                            size: 16),
                                        label: Text(item))),
                                IconButton(
                                    tooltip: '移出收藏',
                                    onPressed: () =>
                                        _deleteModelPreset(_provider, item),
                                    icon: const Icon(Icons.star, size: 18))
                              ]),
                          const Divider(height: 20),
                          if (error != null)
                            Text(error,
                                style:
                                    TextStyle(color: theme.colorScheme.error)),
                          Wrap(
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                if (_desktopMessage != null)
                                  DesktopFeedback(
                                      message: _desktopMessage!,
                                      kind: _desktopFailed
                                          ? DesktopFeedbackKind.error
                                          : DesktopFeedbackKind.success)
                                else
                                  Text('有效配置自动保存',
                                      style: theme.textTheme.bodySmall),
                                FilledButton.icon(
                                    onPressed: _saving ? null : _save,
                                    icon: Icon(
                                        _saving
                                            ? Icons.hourglass_top
                                            : Icons.save_outlined,
                                        size: 18),
                                    label: Text(_saving ? '保存中…' : '立即保存'))
                              ])
                        ]));
              }));
        });
    return Padding(
        key: const ValueKey('desktop-ai-workspace'),
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
        child: mcp == null
            ? recognition
            : DefaultTabController(
                length: 3,
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 976),
                          child: TabBar(
                              isScrollable: true,
                              tabAlignment: TabAlignment.start,
                              onTap: (index) {
                                FocusScope.of(context).unfocus();
                                if (index != 0 && _showNativeKey) {
                                  setState(() => _showNativeKey = false);
                                }
                              },
                              tabs: const [
                                Tab(text: '图片识别'),
                                Tab(text: 'MCP 连接'),
                                Tab(text: '内置技能')
                              ])),
                      const SizedBox(height: 12),
                      Expanded(child: Builder(builder: (context) {
                        final tabs = DefaultTabController.of(context);
                        return ListenableBuilder(
                            listenable: tabs,
                            builder: (context, _) => IndexedStack(
                                    index: tabs.index,
                                    sizing: StackFit.expand,
                                    children: [
                                      recognition,
                                      JiemeiSettings(mcp),
                                      JiemeiSkillSettings(mcp)
                                    ]));
                      }))
                    ])));
  }
}

_ProviderMeta _providerMeta(String provider) {
  if (provider == AiOcrConfig.modelscopeProvider) {
    return const _ProviderMeta(
      provider: AiOcrConfig.modelscopeProvider,
      name: '魔搭',
      formHint: '填写魔搭 API KEY 和模型（Model ID）。',
      icon: Icons.document_scanner_outlined,
      color: Color(0xFF2563EB),
    );
  }
  if (provider == AiOcrConfig.paddleOcrProvider) {
    return const _ProviderMeta(
      provider: AiOcrConfig.paddleOcrProvider,
      name: '飞桨OCR',
      formHint: '填写飞桨OCR Token 和模型，模型可自定义新增或删除。',
      icon: Icons.document_scanner_outlined,
      color: Color(0xFF0891B2),
    );
  }
  return const _ProviderMeta(
    provider: AiOcrConfig.defaultProvider,
    name: '谷歌',
    formHint: '填写 Gemini Key 和模型名称，保存后拍照识别立即使用。',
    icon: Icons.auto_awesome_outlined,
    color: AppTheme.primary,
  );
}

class _ProviderMeta {
  const _ProviderMeta({
    required this.provider,
    required this.name,
    required this.formHint,
    required this.icon,
    required this.color,
  });

  final String provider;
  final String name;
  final String formHint;
  final IconData icon;
  final Color color;
}

class _StatusPanel extends StatelessWidget {
  const _StatusPanel({
    required this.meta,
    required this.configured,
  });

  final _ProviderMeta meta;
  final bool configured;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF101827),
        borderRadius: BorderRadius.circular(18),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF0F172A).withValues(alpha: 0.12),
            blurRadius: 24,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: meta.color.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: meta.color.withValues(alpha: 0.45)),
            ),
            child: Icon(meta.icon, color: Colors.white, size: 25),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '当前启用',
                  style: TextStyle(
                    color: Color(0xFF94A3B8),
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  meta.name,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ],
            ),
          ),
          _StatePill(
            text: configured ? '已配置' : '待填写',
            color:
                configured ? const Color(0xFF22C55E) : const Color(0xFFF59E0B),
          ),
        ],
      ),
    );
  }
}

class _SectionShell extends StatelessWidget {
  const _SectionShell({
    required this.title,
    required this.subtitle,
    required this.child,
  });

  final String title;
  final String subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: const Color(0xFFE3E8F2)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (title.isNotEmpty)
            Text(
              title,
              style: const TextStyle(
                color: AppTheme.textPrimary,
                fontSize: 16,
                fontWeight: FontWeight.w900,
              ),
            ),
          if (title.isNotEmpty) const SizedBox(height: 4),
          if (subtitle.isNotEmpty)
            Text(
              subtitle,
              style: const TextStyle(
                color: AppTheme.textSecondary,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          if (subtitle.isNotEmpty) const SizedBox(height: 14),
          child,
        ],
      ),
    );
  }
}

class _ProviderCard extends StatelessWidget {
  const _ProviderCard({
    super.key,
    required this.meta,
    required this.selected,
    required this.onTap,
  });

  final _ProviderMeta meta;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          height: 40,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: selected
                ? meta.color.withValues(alpha: 0.12)
                : const Color(0xFFF7F9FC),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: selected ? meta.color : const Color(0xFFE1E7F0),
              width: selected ? 1.4 : 1,
            ),
          ),
          child: Text(
            meta.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: selected ? meta.color : AppTheme.textSecondary,
              fontSize: 14,
              fontWeight: FontWeight.w900,
              height: 1.15,
            ),
          ),
        ),
      ),
    );
  }
}

class _PromptPresetCard extends StatelessWidget {
  const _PromptPresetCard({
    super.key,
    required this.title,
    required this.selected,
    required this.onTap,
  });

  final String title;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final borderColor = selected ? AppTheme.primary : const Color(0xFFD9E1EE);
    final backgroundColor =
        selected ? const Color(0xFFEFF6FF) : const Color(0xFFF8FAFC);
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        height: 38,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: backgroundColor,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: borderColor, width: selected ? 1.4 : 1),
        ),
        child: Text(
          title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: selected ? AppTheme.primary : AppTheme.textSecondary,
            fontSize: 13,
            fontWeight: selected ? FontWeight.w900 : FontWeight.w800,
            height: 1.15,
          ),
        ),
      ),
    );
  }
}

class _GeminiFields extends StatelessWidget {
  const _GeminiFields({
    super.key,
    required this.apiKeyController,
    required this.modelController,
    required this.presets,
    required this.onApplyPreset,
    required this.onAddPreset,
    required this.onRemovePreset,
  });

  final TextEditingController apiKeyController;
  final TextEditingController modelController;
  final List<String> presets;
  final ValueChanged<String> onApplyPreset;
  final ValueChanged<String> onAddPreset;
  final ValueChanged<String> onRemovePreset;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _ConfigField(
          key: const Key('geminiApiKeyField'),
          controller: apiKeyController,
          label: 'Gemini API Key',
          icon: Icons.key_outlined,
          obscureText: true,
        ),
        const SizedBox(height: 8),
        _ModelPresetEditor(
          providerName: 'Gemini',
          selectedModel: modelController.text.trim(),
          presets: presets,
          onApplyPreset: onApplyPreset,
          onAddPreset: onAddPreset,
          onRemovePreset: onRemovePreset,
        ),
      ],
    );
  }
}

class _ModelScopeFields extends StatelessWidget {
  const _ModelScopeFields({
    super.key,
    required this.apiKeyController,
    required this.modelController,
    required this.presets,
    required this.onApplyPreset,
    required this.onAddPreset,
    required this.onRemovePreset,
  });

  final TextEditingController apiKeyController;
  final TextEditingController modelController;
  final List<String> presets;
  final ValueChanged<String> onApplyPreset;
  final ValueChanged<String> onAddPreset;
  final ValueChanged<String> onRemovePreset;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _ConfigField(
          key: const Key('modelscopeApiKeyField'),
          controller: apiKeyController,
          label: '魔搭 API KEY',
          icon: Icons.key_outlined,
          obscureText: true,
        ),
        const SizedBox(height: 8),
        _ModelPresetEditor(
          providerName: '魔搭',
          selectedModel: modelController.text.trim(),
          presets: presets,
          onApplyPreset: onApplyPreset,
          onAddPreset: onAddPreset,
          onRemovePreset: onRemovePreset,
        ),
      ],
    );
  }
}

class _PaddleOcrFields extends StatelessWidget {
  const _PaddleOcrFields({
    super.key,
    required this.tokenController,
    required this.modelController,
    required this.presets,
    required this.onApplyPreset,
    required this.onAddPreset,
    required this.onRemovePreset,
  });

  final TextEditingController tokenController;
  final TextEditingController modelController;
  final List<String> presets;
  final ValueChanged<String> onApplyPreset;
  final ValueChanged<String> onAddPreset;
  final ValueChanged<String> onRemovePreset;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _ConfigField(
          key: const Key('paddleOcrTokenField'),
          controller: tokenController,
          label: '飞桨OCR Token',
          icon: Icons.key_outlined,
          obscureText: true,
        ),
        const SizedBox(height: 8),
        _ModelPresetEditor(
          providerName: '飞桨OCR',
          selectedModel: modelController.text.trim(),
          presets: presets,
          onApplyPreset: onApplyPreset,
          onAddPreset: onAddPreset,
          onRemovePreset: onRemovePreset,
        ),
      ],
    );
  }
}

class _ModelPresetEditor extends StatefulWidget {
  const _ModelPresetEditor({
    required this.providerName,
    required this.selectedModel,
    required this.presets,
    required this.onApplyPreset,
    required this.onAddPreset,
    required this.onRemovePreset,
  });

  final String providerName;
  final String selectedModel;
  final List<String> presets;
  final ValueChanged<String> onApplyPreset;
  final ValueChanged<String> onAddPreset;
  final ValueChanged<String> onRemovePreset;

  @override
  State<_ModelPresetEditor> createState() => _ModelPresetEditorState();
}

class _ModelPresetEditorState extends State<_ModelPresetEditor> {
  @override
  Widget build(BuildContext context) {
    final selected = widget.selectedModel.trim();
    final models = _dropdownModels(selected);

    return Row(
      children: [
        Expanded(
          child: InkWell(
            key: Key('${widget.providerName}ModelDropdown'),
            borderRadius: BorderRadius.circular(14),
            onTap: () => _showModelSelectorDialog(models, selected),
            child: InputDecorator(
              decoration: _fieldDecoration(
                label: '${widget.providerName} 模型',
                icon: Icons.memory_outlined,
                hintText: '请选择模型',
              ).copyWith(
                suffixIcon: const Icon(
                  Icons.keyboard_arrow_down_rounded,
                  color: Color(0xFF64748B),
                ),
              ),
              child: Text(
                selected.isEmpty ? '请选择模型' : selected,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: selected.isEmpty
                      ? const Color(0xFF94A3B8)
                      : AppTheme.textPrimary,
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  List<String> _dropdownModels(String selected) {
    final values = widget.presets
        .map((item) => item.trim())
        .where((item) => item.isNotEmpty)
        .toSet()
        .toList();
    if (selected.isNotEmpty && !values.contains(selected)) {
      values.insert(0, selected);
    }
    return values;
  }

  Future<void> _confirmDeleteModel(String model) async {
    final confirmed = await showDialog<bool>(
      context: context,
      useRootNavigator: true,
      builder: (context) => AlertDialog(
        title: const Text('删除模型'),
        content: Text('确认删除当前模型？\n$model'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('删除'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) {
      return;
    }
    widget.onRemovePreset(model);
  }

  Future<void> _showModelSelectorDialog(
    List<String> models,
    String selected,
  ) async {
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      showDragHandle: true,
      backgroundColor: Colors.white,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (sheetContext) {
        final listed = [...models];
        return StatefulBuilder(
          builder: (context, setModalState) {
            return SafeArea(
              child: Padding(
                padding: EdgeInsets.only(
                  left: 14,
                  right: 14,
                  top: 6,
                  bottom: MediaQuery.of(context).viewInsets.bottom + 14,
                ),
                child: SizedBox(
                  height: MediaQuery.of(context).size.height * 0.68,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        '选择模型',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w900,
                          color: AppTheme.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: ListView.separated(
                            itemCount: listed.length,
                            separatorBuilder: (context, index) =>
                                const Divider(height: 1),
                            itemBuilder: (context, index) {
                              final model = listed[index];
                              final isSelected = model == selected;
                              return ListTile(
                                tileColor: isSelected
                                    ? const Color(0xFFEFF4FF)
                                    : Colors.white,
                                selected: isSelected,
                                leading: Icon(
                                  isSelected
                                      ? Icons.check_circle
                                      : Icons.memory_outlined,
                                  color: isSelected
                                      ? AppTheme.primary
                                      : const Color(0xFF64748B),
                                ),
                                title: Text(
                                  model,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                onTap: () {
                                  widget.onApplyPreset(model);
                                  Navigator.of(sheetContext).pop();
                                },
                                trailing: IconButton(
                                  key: Key(
                                    '${widget.providerName}DeleteModelButton_$index',
                                  ),
                                  tooltip: '删除模型',
                                  onPressed: () async {
                                    Navigator.of(sheetContext).pop();
                                    await _confirmDeleteModel(model);
                                  },
                                  icon: const Icon(
                                    Icons.delete_outline_rounded,
                                    color: Color(0xFFDC2626),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        child: OutlinedButton.icon(
                          onPressed: () async {
                            Navigator.of(sheetContext).pop();
                            await _showAddModelDialog();
                          },
                          icon: const Icon(Icons.add),
                          label: const Text('新增模型'),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _showAddModelDialog() async {
    var draftValue = '';
    final model = await showDialog<String>(
      context: context,
      useRootNavigator: true,
      builder: (context) => AlertDialog(
        title: const Text('新增模型'),
        content: TextField(
          autofocus: true,
          onChanged: (value) => draftValue = value,
          onSubmitted: (value) => Navigator.of(context).pop(value.trim()),
          decoration: const InputDecoration(
            hintText: '输入模型标识（Model ID）',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(draftValue.trim()),
            child: const Text('添加'),
          ),
        ],
      ),
    );
    if (!mounted) {
      return;
    }
    final value = model?.trim() ?? '';
    if (value.isEmpty) {
      return;
    }
    widget.onAddPreset(value);
  }
}

class _ConfigField extends StatelessWidget {
  const _ConfigField({
    super.key,
    required this.controller,
    required this.label,
    required this.icon,
    this.obscureText = false,
  });

  final TextEditingController controller;
  final String label;
  final IconData icon;
  final bool obscureText;

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: controller,
      obscureText: obscureText,
      decoration: _fieldDecoration(label: label, icon: icon),
    );
  }
}

InputDecoration _fieldDecoration({
  required String label,
  required IconData icon,
  String? hintText,
}) {
  return InputDecoration(
    labelText: label,
    hintText: hintText,
    prefixIcon: Icon(icon),
    filled: true,
    fillColor: const Color(0xFFF7F9FC),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: const BorderSide(color: Color(0xFFDDE5F0)),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: const BorderSide(color: Color(0xFFDDE5F0)),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: const BorderSide(color: AppTheme.primary, width: 1.4),
    ),
  );
}

class _StatePill extends StatelessWidget {
  const _StatePill({
    required this.text,
    required this.color,
  });

  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color.withValues(alpha: 0.28)),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: color,
          fontSize: 11,
          fontWeight: FontWeight.w900,
        ),
      ),
    );
  }
}
