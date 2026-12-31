import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/bean/settings/settings_large_app_bar.dart';
import 'package:kazumi/bean/widget/empty_state_widget.dart';
import 'package:kazumi/bean/widget/fab_menu.dart';
import 'package:kazumi/bean/widget/floating_toolbar.dart';
import 'package:kazumi/bean/widget/loading_indicator.dart';
import 'package:kazumi/bean/widget/split_list_row.dart';
import 'package:kazumi/bean/widget/state_presentation.dart';
import 'package:kazumi/bean/widget/two_pane_layout.dart';
import 'package:kazumi/pages/plugin_editor/plugin_detail_view.dart';
import 'package:kazumi/pages/plugin_editor/plugin_update_actions.dart';
import 'package:kazumi/pages/plugin_editor/rule_dialogs.dart';
import 'package:kazumi/pages/plugin_editor/rule_management_widgets.dart';
import 'package:kazumi/plugins/plugins.dart';
import 'package:kazumi/plugins/plugins_controller.dart';
import 'package:kazumi/services/logging/logger.dart';
import 'package:kazumi/services/plugin/plugin_import_parser.dart';
import 'package:material_new_shapes/material_new_shapes.dart';

enum _RuleHealthStatus { ok, fixable, broken }

class _RuleHealth {
  const _RuleHealth(this.status, this.reason);
  final _RuleHealthStatus status;
  final String reason;
}

class PluginViewPage extends StatefulWidget {
  const PluginViewPage({super.key, required this.controller});
  final PluginsController controller;

  @override
  State<PluginViewPage> createState() => _PluginViewPageState();
}

class _PluginViewPageState extends State<PluginViewPage> {
  PluginsController get _controller => widget.controller;
  final _search = TextEditingController();
  final Set<String> _selectedKeys = {};
  bool _searching = false;
  bool _selecting = false;
  bool _updating = false;
  bool _deleting = false;
  bool _catalogFailed = false;
  bool _checking = false;
  bool _hideBroken = false;
  Map<String, _RuleHealth> _health = {};
  String? _detailName;

  @override
  void initState() {
    super.initState();
    unawaited(_loadUpdateStatus());
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _loadUpdateStatus() async {
    try {
      await _controller.ensurePluginCatalog();
      if (mounted) setState(() => _catalogFailed = false);
    } catch (_) {
      if (mounted) setState(() => _catalogFailed = true);
    }
  }

  Future<void> _updateAll() async {
    if (_updating) return;
    setState(() => _updating = true);
    await updateAllPluginsWithFeedback(_controller, ensureCatalog: true);
    if (mounted) {
      setState(() {
        _updating = false;
        _catalogFailed = !_controller.isPluginCatalogFresh;
      });
    }
  }

  /// 通用规则体检：只查用户已装规则的结构、站点连通和仓库版本，
  /// 不内置任何片源规则，也不实际搜片。
  Future<void> _checkHealth() async {
    final plugins = _controller.pluginList.toList();
    if (_checking || plugins.isEmpty) return;
    setState(() => _checking = true);
    try {
      await _controller.ensurePluginCatalog();
      if (mounted) setState(() => _catalogFailed = false);
    } catch (_) {
      if (mounted) setState(() => _catalogFailed = true);
    }
    final keyCounts = <String, int>{};
    for (final plugin in plugins) {
      final key = pluginNameKey(plugin.name);
      keyCounts[key] = (keyCounts[key] ?? 0) + 1;
    }
    final results = <String, _RuleHealth>{};
    var nextIndex = 0;
    Future<void> worker() async {
      while (nextIndex < plugins.length) {
        final plugin = plugins[nextIndex++];
        results[pluginNameKey(plugin.name)] =
            await _checkOne(plugin, (keyCounts[pluginNameKey(plugin.name)] ?? 0) > 1);
      }
    }
    final workerCount = plugins.length < 4 ? plugins.length : 4;
    await Future.wait(List.generate(workerCount, (_) => worker()));
    if (!mounted) return;
    final broken =
        results.values.where((h) => h.status == _RuleHealthStatus.broken).length;
    final fixable =
        results.values.where((h) => h.status == _RuleHealthStatus.fixable).length;
    setState(() {
      _health = results;
      _checking = false;
      // 体检出失效规则先在列表里隐藏，可在结果卡里切回显示或一键清理。
      _hideBroken = broken > 0;
    });
    KazumiDialog.showToast(
        message: '体检完成：正常 ${results.length - broken - fixable} 条，'
            '可更新修复 $fixable 条，失效 $broken 条');
  }

  Future<_RuleHealth> _checkOne(Plugin plugin, bool duplicate) async {
    final updatable = _controller.pluginUpdateStatus(plugin) ==
        PluginUpdateAvailability.updatable;
    _RuleHealth verdict(String reason) => _RuleHealth(
        updatable ? _RuleHealthStatus.fixable : _RuleHealthStatus.broken,
        updatable ? '$reason，可更新修复' : reason);
    final problems = <String>[];
    if (plugin.name.trim().isEmpty) problems.add('规则名为空');
    if (duplicate) problems.add('规则名重复');
    final apiLevel = int.tryParse(plugin.api);
    if (apiLevel == null) {
      problems.add('接口版本无效');
    } else if (plugin.requiresNewerClient) {
      problems.add('需要更高版本客户端');
    }
    final uri = Uri.tryParse(plugin.baseUrl.trim());
    if (uri == null ||
        !(uri.scheme == 'http' || uri.scheme == 'https') ||
        uri.host.isEmpty) {
      problems.add('站点地址无效');
    }
    if (plugin.usesApiSearch) {
      if (plugin.searchApiConfig.request.url.trim().isEmpty) {
        problems.add('搜索接口为空');
      }
    } else if (plugin.searchURL.trim().isEmpty ||
        plugin.searchList.trim().isEmpty ||
        plugin.searchName.trim().isEmpty ||
        plugin.searchResult.trim().isEmpty) {
      problems.add('搜索规则不完整');
    }
    if (plugin.chapterMode == 'api') {
      if (plugin.chapterApiConfig.request.url.trim().isEmpty) {
        problems.add('选集接口为空');
      }
    } else if (plugin.chapterRoads.trim().isEmpty ||
        plugin.chapterResult.trim().isEmpty) {
      problems.add('选集规则不完整');
    }
    if (problems.isNotEmpty) return verdict(problems.join('、'));
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final request = await client.getUrl(uri!).timeout(const Duration(seconds: 6));
      request.followRedirects = true;
      request.headers.set(HttpHeaders.userAgentHeader,
          plugin.userAgent.isEmpty ? 'Mozilla/5.0' : plugin.userAgent);
      final response = await request.close().timeout(const Duration(seconds: 6));
      final status = response.statusCode;
      await response.drain<void>().timeout(const Duration(seconds: 3),
          onTimeout: () {});
      if (status == 404 || status == 410 || status >= 500) {
        return verdict('站点返回 $status');
      }
      // 401/403/429 等说明站点还活着（可能有人机验证），不算失效。
      return updatable
          ? const _RuleHealth(_RuleHealthStatus.fixable, '有新版可更新')
          : const _RuleHealth(_RuleHealthStatus.ok, '站点可达');
    } catch (_) {
      return verdict('站点连不上');
    } finally {
      client.close(force: true);
    }
  }

  List<Plugin> _pluginsWithHealth(_RuleHealthStatus status) => [
        for (final plugin in _controller.pluginList)
          if (_health[pluginNameKey(plugin.name)]?.status == status) plugin,
      ];

  /// 能通过规则仓库更新修复的，走仓库更新，修完自动复检。
  Future<void> _repairFixable() async {
    final fixable = _pluginsWithHealth(_RuleHealthStatus.fixable);
    if (fixable.isEmpty || _checking || _updating) return;
    setState(() => _updating = true);
    for (final plugin in fixable) {
      await updatePluginWithFeedback(_controller, plugin.name,
          installing: false);
    }
    if (!mounted) return;
    setState(() => _updating = false);
    await _checkHealth();
  }

  Future<void> _cleanBroken() async {
    final broken = _pluginsWithHealth(_RuleHealthStatus.broken);
    if (broken.isEmpty || _deleting) return;
    final names = broken.map((plugin) => plugin.name).toSet();
    if (!await confirmRuleDeletion(context, names) || !mounted) return;
    setState(() => _deleting = true);
    final removed = await removePluginsWithFeedback(_controller, names);
    if (!mounted) return;
    setState(() {
      _deleting = false;
      if (removed) {
        _health = Map.of(_health)
          ..removeWhere((key, _) => names.map(pluginNameKey).contains(key));
        if (_pluginsWithHealth(_RuleHealthStatus.broken).isEmpty) {
          _hideBroken = false;
        }
      }
    });
  }

  Future<void> _importFromClipboard() async {
    String? initialValue;
    try {
      initialValue = (await Clipboard.getData(Clipboard.kTextPlain))?.text;
    } catch (_) {
      initialValue = null;
    }
    if (mounted) {
      await showRuleImportDialog(context, _controller,
          initialValue: initialValue ?? '');
    }
  }

  Future<void> _importFromFile() async {
    try {
      final result = await FilePicker.platform.pickFiles(
          type: FileType.custom,
          allowedExtensions: const ['json'],
          withData: true);
      if (result == null) return;
      final file = result.files.single;
      final bytes = file.bytes ??
          (file.path == null ? null : await File(file.path!).readAsBytes());
      if (bytes == null) throw const FileSystemException('无法读取所选文件');
      final parsed = PluginImportParser.parse(utf8.decode(bytes));
      if (parsed.plugins.isEmpty) {
        KazumiDialog.showToast(
            message: parsed.failures.isEmpty
                ? '文件中没有可导入的规则'
                : parsed.failures.first);
        return;
      }
      await _controller.updatePlugins(parsed.plugins);
      KazumiDialog.showToast(
          message: '已导入 ${parsed.plugins.length} 条规则，'
              '跳过重复 ${parsed.duplicateCount} 条，失败 ${parsed.failureCount} 条');
    } catch (error, stackTrace) {
      KazumiLogger().e('Plugin: failed to import rules from file',
          error: error, stackTrace: stackTrace);
      KazumiDialog.showToast(message: '导入规则文件失败：$error');
    }
  }

  void _leaveSelection() => setState(() {
        _selecting = false;
        _selectedKeys.clear();
      });

  bool _isSelected(Plugin plugin) =>
      _selectedKeys.contains(pluginNameKey(plugin.name));

  Set<String> get _selectedNames => {
        for (final plugin in _controller.pluginList)
          if (_isSelected(plugin)) plugin.name,
      };

  void _toggleSelection(Plugin plugin) => setState(() {
        final key = pluginNameKey(plugin.name);
        if (!_selectedKeys.add(key)) _selectedKeys.remove(key);
      });

  Future<void> _deleteSelected() async {
    final names = _selectedNames;
    if (!await confirmRuleDeletion(context, names) || !mounted) return;
    setState(() => _deleting = true);
    final removed = await removePluginsWithFeedback(_controller, names);
    if (!mounted) return;
    setState(() => _deleting = false);
    if (removed) _leaveSelection();
  }

  void _toggleSelectAll(List<Plugin> visible) => setState(() {
        final keys = visible.map((plugin) => pluginNameKey(plugin.name));
        if (_selectedKeys.containsAll(keys)) {
          _selectedKeys.removeAll(keys);
        } else {
          _selectedKeys.addAll(keys);
        }
      });

  void _leaveSearch() => setState(() {
        _searching = false;
        _search.clear();
      });

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !_selecting && !_searching,
        onPopInvokedWithResult: (didPop, _) {
          if (didPop) return;
          _selecting ? _leaveSelection() : _leaveSearch();
        },
        child: LayoutBuilder(
          builder: (context, constraints) => Observer(builder: (context) {
            final all = _controller.pluginList.toList();
            if (all.isEmpty || !TwoPaneLayout.fits(constraints)) {
              return _buildList(all);
            }
            final current = _controller.pluginNamed(_detailName ?? '')?.name ??
                all.first.name;
            return TwoPaneLayout(
              leading: _buildList(all, current: current),
              detail: SingleChildScrollView(
                key: ValueKey(current),
                child: PluginDetailView(name: current, controller: _controller),
              ),
            );
          }),
        ),
      );

  /// [current] is the rule in the detail pane, null without one.
  Widget _buildList(List<Plugin> all, {String? current}) {
    final colors = Theme.of(context).colorScheme;
    final updates = all
        .where((plugin) =>
            _controller.pluginUpdateStatus(plugin) ==
            PluginUpdateAvailability.updatable)
        .toList();
    final query = _search.text.trim().toLowerCase();
    final visible = all
        .where((plugin) =>
            (plugin.name.toLowerCase().contains(query) ||
                pluginDisplayName(plugin.name).contains(query) ||
                plugin.baseUrl.toLowerCase().contains(query)) &&
            !(_hideBroken &&
                _health[pluginNameKey(plugin.name)]?.status ==
                    _RuleHealthStatus.broken))
        .toList();
    final canReorder =
        query.isEmpty && !_selecting && visible.length == all.length;
    return Scaffold(
      floatingActionButtonLocation: _selecting
          ? FloatingActionButtonLocation.centerFloat
          : FloatingActionButtonLocation.endFloat,
      floatingActionButton: _selecting
          ? _buildSelectionToolbar(visible)
          : FabMenu(tooltip: '添加规则', items: [
              FabMenuItem(
                icon: Icons.edit_note_rounded,
                label: '新建规则',
                onPressed: () => context.pushNamed('/settings/plugin/editor',
                    arguments: Plugin.fromTemplate()),
              ),
              FabMenuItem(
                icon: Icons.file_open_rounded,
                label: '从文件导入',
                onPressed: _importFromFile,
              ),
              FabMenuItem(
                icon: Icons.content_paste_rounded,
                label: '从剪贴板导入',
                onPressed: _importFromClipboard,
              ),
              FabMenuItem(
                icon: Icons.storefront_rounded,
                label: '规则仓库',
                onPressed: () => context.pushNamed('/settings/plugin/shop'),
              ),
            ]),
      body: CustomScrollView(slivers: [
        SettingsLargeAppBar(
          title: '规则',
          subtitle: all.isEmpty
              ? null
              : [
                  '${all.length} 个播放来源',
                  if (updates.isNotEmpty) '${updates.length} 个可更新',
                ].join(' · '),
          searchField: _searching
              ? RuleSearchField(
                  controller: _search,
                  hint: '搜索规则',
                  onChanged: (_) => setState(() {}),
                  onClose: _leaveSearch,
                )
              : null,
          actions: [
            if (!_searching && all.isNotEmpty) ...[
              IconButton(
                tooltip: '规则体检',
                onPressed: _checking ? null : _checkHealth,
                icon: _checking
                    ? const LoadingIndicator(size: 20)
                    : const Icon(Icons.monitor_heart_rounded),
              ),
              IconButton(
                tooltip: '搜索规则',
                onPressed: () => setState(() => _searching = true),
                icon: const Icon(Icons.search_rounded),
              ),
              IconButton(
                tooltip: '批量选择',
                onPressed:
                    _selecting ? null : () => setState(() => _selecting = true),
                icon: const Icon(Icons.checklist_rounded),
              ),
            ],
          ],
        ),
        SliverToBoxAdapter(
          child: AnimatedSize(
            duration: MediaQuery.disableAnimationsOf(context)
                ? Duration.zero
                : const Duration(milliseconds: 300),
            curve: Curves.easeInOutCubicEmphasized,
            alignment: Alignment.topCenter,
            child: _searching || (updates.isEmpty && !_catalogFailed)
                ? const SizedBox(width: double.infinity, height: 8)
                : Padding(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                    child: _buildUpdateRow(updates, primary: current == null),
                  ),
          ),
        ),
        if (_health.isNotEmpty && !_searching)
          SliverToBoxAdapter(child: _buildHealthCard()),
        if (visible.isEmpty)
          SliverFillRemaining(
            hasScrollBody: false,
            child: all.isEmpty
                ? GeneralEmptyState(
                    icon: Icons.extension_rounded,
                    title: '还没有安装规则',
                    actions: [
                      StateActionButton(
                        onPressed: () =>
                            context.pushNamed('/settings/plugin/shop'),
                        icon: Icons.storefront_rounded,
                        text: '浏览规则仓库',
                      ),
                    ],
                  )
                : _hideBroken && query.isEmpty
                    ? GeneralEmptyState(
                        icon: Icons.visibility_off_rounded,
                        title: '失效规则已隐藏',
                        actions: [
                          StateActionButton(
                            onPressed: () =>
                                setState(() => _hideBroken = false),
                            icon: Icons.visibility_rounded,
                            text: '显示失效规则',
                          ),
                        ],
                      )
                    : const GeneralEmptyState(
                        icon: Icons.search_off_rounded, title: '没有匹配的规则'),
          )
        else
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 104),
            sliver: SliverReorderableList(
              itemCount: visible.length,
              proxyDecorator: (child, index, animation) => Material(
                elevation: 8,
                color: colors.surfaceContainerHigh,
                borderRadius: BorderRadius.circular(16),
                clipBehavior: Clip.antiAlias,
                child: child,
              ),
              onReorderItem: (oldIndex, newIndex) => unawaited(
                  reorderPluginWithFeedback(_controller, oldIndex, newIndex)),
              itemBuilder: (context, index) => Padding(
                key: ValueKey(visible[index].name),
                padding: const EdgeInsets.only(bottom: splitListRowGap),
                child: _buildRow(
                  visible[index],
                  index: index,
                  last: index == visible.length - 1,
                  canReorder: canReorder,
                  current: current,
                ),
              ),
            ),
          ),
      ]),
    );
  }

  Widget _buildUpdateRow(List<Plugin> updates, {required bool primary}) {
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final failed = updates.isEmpty;
    return Row(spacing: 16, children: [
      StateIconBadge(
        icon: failed ? Icons.cloud_off_rounded : Icons.sync_rounded,
        shape: MaterialShapes.sunny,
        size: 56,
        iconSize: 24,
        backgroundColor:
            failed ? colors.surfaceContainerHighest : colors.primaryContainer,
        foregroundColor:
            failed ? colors.onSurfaceVariant : colors.onPrimaryContainer,
      ),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              failed ? '无法检查更新' : '${updates.length} 条规则可更新',
              style: text.titleMedium?.copyWith(fontWeight: FontWeight.w600),
            ),
            Text(
              failed
                  ? '已安装的规则仍可使用'
                  : updates.map((plugin) => pluginDisplayName(plugin.name)).join('、'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: text.bodyMedium?.copyWith(color: colors.onSurfaceVariant),
            ),
          ],
        ),
      ),
      if (failed)
        StateActionButton.tonal(onPressed: _loadUpdateStatus, text: '重试')
      else
        (primary ? FilledButton.new : FilledButton.tonal)(
          style: StateActionButton.styleOf(context),
          onPressed: _updating ? null : _updateAll,
          child:
              _updating ? const LoadingIndicator(size: 24) : const Text('更新'),
        ),
    ]);
  }

  Widget _buildHealthCard() {
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;
    final broken = _pluginsWithHealth(_RuleHealthStatus.broken).length;
    final fixable = _pluginsWithHealth(_RuleHealthStatus.fixable).length;
    final ok = _health.length - broken - fixable;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: colors.surfaceContainerLow,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('规则体检：正常 $ok 条 · 可更新修复 $fixable 条 · 失效 $broken 条',
              style: text.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          Text('只查已装规则的结构、站点连通和仓库版本，不内置片源规则。',
              style: text.bodySmall?.copyWith(color: colors.onSurfaceVariant)),
          const SizedBox(height: 12),
          Wrap(spacing: 8, runSpacing: 8, children: [
            if (fixable > 0)
              FilledButton.tonal(
                onPressed: _checking || _updating ? null : _repairFixable,
                child: Text('一键更新修复 $fixable 条'),
              ),
            if (broken > 0) ...[
              FilledButton.tonal(
                onPressed: () => setState(() => _hideBroken = !_hideBroken),
                child: Text(_hideBroken ? '显示失效规则' : '隐藏失效规则'),
              ),
              FilledButton(
                onPressed: _deleting ? null : _cleanBroken,
                child: Text('一键清理失效 $broken 条'),
              ),
            ],
            TextButton(
              onPressed: _checking ? null : _checkHealth,
              child: const Text('重新体检'),
            ),
          ]),
        ]),
      ),
    );
  }

  Widget _buildRow(
    Plugin plugin, {
    required int index,
    required bool last,
    required bool canReorder,
    required String? current,
  }) {
    final colors = Theme.of(context).colorScheme;
    final name = plugin.name;
    final checked = _isSelected(plugin);
    final highlighted = _selecting ? checked : name == current;
    return SplitListRow(
      first: index == 0,
      last: last,
      selected: highlighted,
      onTap: _selecting
          ? () => _toggleSelection(plugin)
          : current != null
              ? () => setState(() => _detailName = name)
              : () =>
                  context.pushNamed('/settings/plugin/detail', arguments: name),
      onLongPress: _selecting
          ? null
          : () => setState(() {
                _selecting = true;
                _selectedKeys.add(pluginNameKey(name));
              }),
      child: Semantics(
        selected: highlighted,
        child: Padding(
          padding:
              EdgeInsetsDirectional.fromSTEB(16, 12, canReorder ? 4 : 16, 12),
          child: Row(children: [
            checked
                ? StateIconBadge(
                    icon: Icons.check_rounded,
                    shape: RuleAvatar.shapeOf(name),
                    size: 48,
                    iconSize: 24,
                    backgroundColor: colors.primary,
                    foregroundColor: colors.onPrimary,
                  )
                : RuleAvatar(
                    name: pluginDisplayName(name),
                    size: 48,
                    color: highlighted ? colors.primary : null,
                    foreground: highlighted ? colors.onPrimary : null,
                  ),
            const SizedBox(width: 16),
            Expanded(
              child: RuleRowTitle(
                  name: pluginDisplayName(name),
                  subtitle: [
                    ruleHostOf(plugin.baseUrl),
                    if (_health[pluginNameKey(name)] != null &&
                        _health[pluginNameKey(name)]!.status !=
                            _RuleHealthStatus.ok)
                      _health[pluginNameKey(name)]!.reason,
                  ].where((part) => part.isNotEmpty).join(' · ')),
            ),
            if (_health[pluginNameKey(name)]?.status ==
                _RuleHealthStatus.broken)
              Tooltip(
                message: '规则失效',
                child: Icon(Icons.error_outline_rounded,
                    size: 20, color: colors.error),
              )
            else if (_health[pluginNameKey(name)]?.status ==
                _RuleHealthStatus.fixable)
              Tooltip(
                message: '可更新修复',
                child: Icon(Icons.sync_rounded,
                    size: 20, color: colors.primary),
              ),
            if (_controller.validityTracker.isSearchValid(name))
              Tooltip(
                message: '搜索通过',
                child: Icon(Icons.verified_rounded,
                    size: 20, color: colors.tertiary),
              ),
            if (canReorder)
              Tooltip(
                message: '拖动排序',
                child: ReorderableDragStartListener(
                  index: index,
                  child: SizedBox.square(
                    dimension: 48,
                    child: Icon(Icons.drag_handle_rounded,
                        color: colors.onSurfaceVariant),
                  ),
                ),
              ),
          ]),
        ),
      ),
    );
  }

  Widget _buildSelectionToolbar(List<Plugin> visible) {
    final count = _selectedNames.length;
    return SelectionToolbar(
      label: '已选 $count 条',
      allSelected: visible.every(_isSelected),
      onClose: _leaveSelection,
      onToggleAll: visible.isEmpty ? null : () => _toggleSelectAll(visible),
      onDelete: count == 0 || _deleting ? null : _deleteSelected,
    );
  }
}
