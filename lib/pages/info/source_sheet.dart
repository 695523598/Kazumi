import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:kazumi/bean/dialog/destructive_confirm_dialog.dart';
import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/bean/dialog/material_bottom_sheet.dart';
import 'package:kazumi/bean/widget/kazumi_menu.dart';
import 'package:kazumi/bean/widget/loading_indicator.dart';
import 'package:kazumi/bean/widget/empty_state_widget.dart';
import 'package:kazumi/bean/widget/split_list_row.dart';
import 'package:kazumi/bean/widget/state_presentation.dart';
import 'package:kazumi/modules/roads/road_module.dart';
import 'package:kazumi/modules/search/plugin_search_module.dart';
import 'package:kazumi/pages/collect/collect_controller.dart';
import 'package:kazumi/pages/info/info_controller.dart';
import 'package:kazumi/pages/video/video_playback_args.dart';
import 'package:kazumi/plugins/anti_crawler_config.dart';
import 'package:kazumi/plugins/plugins.dart';
import 'package:kazumi/plugins/plugins_controller.dart';
import 'package:kazumi/services/logging/logger.dart';
import 'package:kazumi/services/plugin/captcha_verification_service.dart';
import 'package:kazumi/services/plugin/plugin_search_service.dart';
import 'package:kazumi/services/storage/storage.dart';
import 'package:kazumi/services/plugin/rule_engine_models.dart'
    show RuleCancelToken;
import 'package:kazumi/utils/device.dart';
import 'package:url_launcher/url_launcher.dart';

part 'source_alias_dialog.dart';
part 'source_captcha_flow.dart';
part 'source_sheet_view.dart';

class SourceSheet extends StatefulWidget {
  const SourceSheet(
      {super.key, required this.infoController, this.directPlay = false});

  final InfoController infoController;

  /// 按播放直接播：不选线路，固定/自动选好直接进播放；
  /// 只有播不了或用户点「手动选择」才露出规则列表。
  final bool directPlay;

  @override
  State<SourceSheet> createState() => _SourceSheetState();
}

class _SourceSheetState extends State<SourceSheet> with KazumiDialogOwner {
  final CollectController _collectController = inject<CollectController>();
  final PluginsController _pluginsController = inject<PluginsController>();
  final Map<String, String> _sourceKeywords = {};

  late final String _keyword;
  bool _autoPickCancelled = false;
  bool _autoPickDone = false;
  late bool _showManualList = !widget.directPlay;

  String get _pinnedPlugin =>
      GStorage.getSetting<String>(SettingsKeys.pinnedPluginName);
  late final PluginSearchService _searchService;
  late final _SourceCaptchaFlow _captchaFlow;

  @override
  void initState() {
    super.initState();
    final item = widget.infoController.bangumiItem;
    _keyword = item.nameCn.isEmpty ? item.name : item.nameCn;
    _searchService = PluginSearchService(
      infoController: widget.infoController,
      pluginsController: _pluginsController,
    );
    _captchaFlow = _SourceCaptchaFlow(
      onVerified: _showVerifiedResult,
      onCancelled: (plugin) => _retry(plugin.name),
    );
    unawaited(_autoPickBestSource(_searchService.queryAllSource(_keyword)));
  }

  /// 星漫：播放时自动选择最合适的源。
  /// 等各规则搜完（最多等 8 秒，出现片名完全对上的提前选），
  /// 按片名匹配度/季号/是否特典剧场版/返回速度打分，选最高分直接播；
  /// 打开失败自动换下一个候选（最多试 3 个），都不行就留在列表手动选。
  Future<void> _autoPickBestSource(Future<void> searchDone) async {
    final pinned = _pinnedPlugin;
    if (pinned.isNotEmpty &&
        !_pluginsController.pluginList
            .any((plugin) => plugin.name == pinned)) {
      // 固定规则不在了：不擅自换别的，露出列表让用户自己选。
      KazumiDialog.showToast(
          message: '固定规则 ${pluginDisplayName(pinned)} 不在了，请手动选一个');
      if (mounted) setState(() => _showManualList = true);
      return;
    }
    var settled = false;
    unawaited(searchDone.whenComplete(() => settled = true));
    final startedAt = DateTime.now();
    while (mounted && !_autoPickCancelled && !_autoPickDone) {
      final elapsed = DateTime.now().difference(startedAt);
      final best = _rankedCandidates();
      final allSettled = settled ||
          (pinned.isNotEmpty
              ? (widget.infoController.pluginSearchStatus[pinned] ??
                      PluginSearchStatus.pending) !=
                  PluginSearchStatus.pending
              : _pluginsController.pluginList.every((plugin) =>
                  (widget.infoController.pluginSearchStatus[plugin.name] ??
                          PluginSearchStatus.pending) !=
                      PluginSearchStatus.pending));
      if (allSettled ||
          elapsed > const Duration(seconds: 8) ||
          (elapsed > const Duration(milliseconds: 2500) &&
              best.isNotEmpty &&
              best.first.score >= 95)) {
        break;
      }
      await Future<void>.delayed(const Duration(milliseconds: 400));
    }
    if (!mounted || _autoPickCancelled || _autoPickDone) return;
    final candidates = _rankedCandidates()
        .where((candidate) =>
            candidate.score >= 45 &&
            (pinned.isEmpty || candidate.pluginName == pinned))
        .take(3)
        .toList();
    if (candidates.isEmpty) {
      if (pinned.isNotEmpty) {
        // 固定规则没找到：自动选择不覆盖固定，露出列表手动选。
        KazumiDialog.showToast(
            message: '固定规则 ${pluginDisplayName(pinned)} 没找到，请手动选一个');
      }
      if (mounted) setState(() => _showManualList = true);
      return;
    }
    _autoPickDone = true;
    for (final candidate in candidates) {
      if (!mounted || _autoPickCancelled) return;
      KazumiDialog.showToast(
          message: pinned.isNotEmpty
              ? '已用固定规则：${pluginDisplayName(candidate.pluginName)}'
              : '已自动选择最合适的源：${pluginDisplayName(candidate.pluginName)}');
      final opened = await _openSearchItem(
          candidate.pluginName, candidate.item,
          auto: true);
      if (opened) return;
    }
    _autoPickDone = false;
    if (mounted) {
      setState(() => _showManualList = true);
      KazumiDialog.showToast(message: '这个源打不开，请手动选一个');
    }
  }

  List<({String pluginName, SearchItem item, double score})>
      _rankedCandidates() {
    final item = widget.infoController.bangumiItem;
    final targets = <String>{
      item.nameCn,
      item.name,
      ...item.alias,
    }.where((name) => name.trim().isNotEmpty).toList();
    final pluginOrder = <String, int>{
      for (var i = 0; i < _pluginsController.pluginList.length; i++)
        _pluginsController.pluginList[i].name: i,
    };
    final seen = <String>{};
    final ranked =
        <({String pluginName, SearchItem item, double score})>[];
    final responses = widget.infoController.pluginSearchResponseList;
    for (var r = 0; r < responses.length; r++) {
      final response = responses[r];
      for (final result in response.data) {
        if (!seen.add('${response.pluginName}|${result.src}')) continue;
        var score = _titleScore(result.name, targets);
        // 先返回的源通常更快；规则顺序靠前的优先。
        score += (responses.length - r).clamp(0, 10) * 0.6;
        score += ((pluginOrder.length -
                    (pluginOrder[response.pluginName] ?? pluginOrder.length))
                .clamp(0, 10)) *
            0.4;
        ranked.add(
            (pluginName: response.pluginName, item: result, score: score));
      }
    }
    ranked.sort((a, b) => b.score.compareTo(a.score));
    return ranked;
  }

  String _normalizeTitle(String text) => text
      .toLowerCase()
      .replaceAll(RegExp(r'[\s\-_:：·・.,，。!！?？~～/\|()（）\[\]【】「」『』《》<>]'), '');

  int? _seasonOf(String normalized) {
    final cn = RegExp(r'第([一二三四五六七八九十0-9]+)季').firstMatch(normalized);
    if (cn != null) {
      const digits = {
        '一': 1, '二': 2, '三': 3, '四': 4, '五': 5,
        '六': 6, '七': 7, '八': 8, '九': 9, '十': 10,
      };
      return digits[cn.group(1)] ?? int.tryParse(cn.group(1)!);
    }
    final en = RegExp(r'(?:season|s)([0-9]+)').firstMatch(normalized);
    return en == null ? null : int.tryParse(en.group(1)!);
  }

  double _titleScore(String candidate, List<String> targets) {
    final name = _normalizeTitle(candidate);
    if (name.isEmpty) return -100;
    var best = 0.0;
    for (final target in targets) {
      final wanted = _normalizeTitle(target);
      if (wanted.isEmpty) continue;
      double score;
      if (name == wanted) {
        score = 100;
      } else if (name.startsWith(wanted)) {
        score = 86;
      } else if (name.contains(wanted)) {
        score = 76;
      } else if (wanted.contains(name) && name.length >= 3) {
        score = 55;
      } else {
        // 逐字重合率兜底，避免完全对不上还被选中。
        final wantedChars = wanted.split('').toSet();
        final hit = name.split('').where(wantedChars.contains).length;
        score = name.isEmpty ? 0 : hit / name.length * 40;
      }
      // 名字越接近目标长度越好，长尾巴多半是别的版本。
      score -= (name.length - wanted.length).abs().clamp(0, 20) * 0.5;
      if (score > best) best = score;
    }
    final targetText = targets.map(_normalizeTitle).join('|');
    for (final marker in const [
      '剧场版', '电影', '特典', '花絮', '预告', 'ova', 'oad', 'sp', '合集', '解说',
    ]) {
      if (name.contains(marker) && !targetText.contains(marker)) {
        best -= 35;
      }
    }
    final candidateSeason = _seasonOf(name);
    final targetSeason = _seasonOf(targetText);
    if (candidateSeason != null && targetSeason != null) {
      if (candidateSeason != targetSeason) best -= 45;
    } else if (candidateSeason != null && candidateSeason > 1) {
      best -= 15;
    }
    return best;
  }

  /// 星漫：线路自动选最合适的——集数全、清晰度高、正片优先。
  int _bestRoadIndex(List<Road> roads) {
    var bestIndex = 0;
    var bestScore = double.negativeInfinity;
    for (var i = 0; i < roads.length; i++) {
      final road = roads[i];
      if (road.data.isEmpty) continue;
      final name = road.name.toLowerCase();
      var score = road.data.length.clamp(0, 60) * 2.0;
      for (final good in const ['1080', '蓝光', '原画', '高清', '正片', '官方', 'hd']) {
        if (name.contains(good)) score += 18;
      }
      if (name.contains('720')) score += 8;
      for (final bad in const ['预告', '特典', '花絮', '标清', '流畅', '解说']) {
        if (name.contains(bad)) score -= 50;
      }
      if (road.identifier.any((label) => label.contains('集'))) score += 6;
      score -= i * 0.5;
      if (score > bestScore) {
        bestScore = score;
        bestIndex = i;
      }
    }
    return bestIndex;
  }

  @override
  void dispose() {
    _searchService.cancel();
    _captchaFlow.dispose();
    super.dispose();
  }

  String _keywordFor(String name) => _sourceKeywords[name] ?? _keyword;

  Plugin _pluginFor(String name) =>
      _pluginsController.pluginList.firstWhere((plugin) => plugin.name == name);

  void _querySource(String keyword, String pluginName) {
    final trimmed = keyword.trim();
    if (!mounted || trimmed.isEmpty) return;
    setState(() => _sourceKeywords[pluginName] = trimmed);
    _searchService.querySource(trimmed, pluginName);
  }

  void _retry(String name) => _querySource(_keywordFor(name), name);

  void _showVerifiedResult(Plugin plugin, String pageHtml) {
    if (!mounted) return;
    if (_searchService.applyHarvestedSearchResult(plugin.name, pageHtml)) {
      KazumiDialog.showToast(message: '验证成功');
      return;
    }
    _captchaFlow.showSuccess(
      plugin.name,
      onComplete: () => _retry(plugin.name),
    );
  }

  Future<void> _openInBrowser(String name) async {
    final plugin = _pluginFor(name);
    final targetUrl = plugin.usesApiSearch
        ? plugin.baseUrl
        : plugin.searchURL.replaceAll(
            '@keyword',
            Uri.encodeQueryComponent(_keywordFor(name)),
          );
    try {
      if (await launchUrl(Uri.parse(targetUrl),
          mode: LaunchMode.externalApplication)) {
        return;
      }
    } catch (error) {
      KazumiLogger().w('SourceSheet: failed to open browser', error: error);
    }
    if (mounted) KazumiDialog.showToast(message: '无法打开浏览器，请稍后重试');
  }

  Future<bool> _openSearchItem(String name, SearchItem searchItem,
      {bool auto = false}) async {
    if (!auto) _autoPickCancelled = true;
    if (dialogs.isRunning) return false;
    var opened = false;
    final plugin = _pluginFor(name);
    await dialogs.run((task) async {
      final cancelToken = RuleCancelToken();
      final roads = await task.loading(
        message: '正在获取播放列表',
        barrierDismissible: isDesktop(),
        onCancel: cancelToken.cancel,
        action: () =>
            plugin.queryChapterRoads(searchItem.src, cancelToken: cancelToken),
      );
      if (roads.isEmpty) throw ChapterErrorException(plugin.name);
      final bestRoad = _roadIndexFor(plugin.name, roads);
      opened = true;
      task.withContext((context) => context.pushNamed(
            '/video/',
            arguments: OnlineVideoPlaybackArgs(
              bangumiItem: widget.infoController.bangumiItem,
              plugin: plugin,
              title: searchItem.name,
              src: searchItem.src,
              roads: roads,
              initialRoad: bestRoad,
            ),
          ));
    }, onError: (error, stackTrace) {
      KazumiLogger().w('SourceSheet: failed to query playlist', error: error);
      if (!auto) {
        KazumiDialog.showToast(message: '未能获取播放列表，请重试或选择其他结果');
      }
    });
    return opened;
  }

  /// 固定线路优先：按记住的线路名对上，其次按第几条；
  /// 对不上才自动选最合适的。手动换了别的规则时不套固定线路。
  int _roadIndexFor(String pluginName, List<Road> roads) {
    final pinned = _pinnedPlugin;
    if (pinned.isNotEmpty && pinned != pluginName) {
      return _bestRoadIndex(roads);
    }
    final pinnedRoadName =
        GStorage.getSetting<String>(SettingsKeys.pinnedRoadName);
    final pinnedRoadIndex =
        GStorage.getSetting<int>(SettingsKeys.pinnedRoadIndex);
    int? chosen;
    if (pinnedRoadName.isNotEmpty) {
      final wanted = _normalizeTitle(pinnedRoadName);
      for (var i = 0; i < roads.length; i++) {
        if (roads[i].data.isEmpty) continue;
        final name = _normalizeTitle(roads[i].name);
        if (name.isNotEmpty &&
            (name == wanted || name.contains(wanted) || wanted.contains(name))) {
          chosen = i;
          break;
        }
      }
    }
    if (chosen == null &&
        pinnedRoadIndex >= 0 &&
        pinnedRoadIndex < roads.length &&
        roads[pinnedRoadIndex].data.isNotEmpty) {
      chosen = pinnedRoadIndex;
    }
    if (chosen == null) return _bestRoadIndex(roads);
    // 记住这条线路的真名，下次详情页直接显示、按名对上。
    if (roads[chosen].name.trim().isNotEmpty) {
      GStorage.putSetting<String>(
          SettingsKeys.pinnedRoadName, roads[chosen].name.trim());
      GStorage.putSetting<int>(SettingsKeys.pinnedRoadIndex, chosen);
    }
    return chosen;
  }

  void _showAliasPicker(String pluginName) {
    if (widget.infoController.bangumiItem.alias.isEmpty) {
      KazumiDialog.showToast(message: '无可用别名，试试修改检索关键词');
      return;
    }
    _showAliasPickerDialog(
      sourceName: pluginName,
      aliases: widget.infoController.bangumiItem.alias,
      onAliasSelected: (alias) => _querySource(alias, pluginName),
      onAliasesChanged: () => _collectController
          .updateLocalCollect(widget.infoController.bangumiItem),
    );
  }

  void _showCustomKeyword(String pluginName) => _showCustomKeywordDialog(
        initialKeyword: _keywordFor(pluginName),
        sourceName: pluginName,
        onSubmit: (keyword) {
          final item = widget.infoController.bangumiItem;
          if (!item.alias.contains(keyword)) {
            item.alias.add(keyword);
            _collectController.updateLocalCollect(item);
          }
          _querySource(keyword, pluginName);
        },
      );

  @override
  Widget build(BuildContext context) {
    if (widget.directPlay && !_showManualList) {
      final pinned = _pinnedPlugin;
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(),
              const SizedBox(height: 16),
              Text(
                pinned.isNotEmpty
                    ? '正在用固定规则 ${pluginDisplayName(pinned)} 直接播放…'
                    : '正在自动选择最合适的规则直接播放…',
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 15),
              ),
              const SizedBox(height: 8),
              const Text('不用选线路，播不了会自动换别的线路',
                  style: TextStyle(fontSize: 13)),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  TextButton(
                    onPressed: () {
                      _autoPickCancelled = true;
                      setState(() => _showManualList = true);
                    },
                    child: const Text('手动选择'),
                  ),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('取消'),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }
    return Observer(
        builder: (context) {
          // Snapshot observable values here; lazy list builders are not tracked.
          final groupsByName = {
            for (final plugin in _pluginsController.pluginList)
              plugin.name: _SourceSearchGroup(
                name: plugin.name,
                keyword: _keywordFor(plugin.name),
                status: widget.infoController.pluginSearchStatus[plugin.name] ??
                    PluginSearchStatus.pending,
                results: <SearchItem>[],
              ),
          };
          final seenBySource = <String, Set<String>>{};
          String? firstResultSource;
          // Responses follow completion order; groups keep configured order.
          for (final response
              in widget.infoController.pluginSearchResponseList) {
            final group = groupsByName[response.pluginName];
            if (group == null) continue;
            final seen = seenBySource.putIfAbsent(group.name, () => <String>{});
            for (final result in response.data) {
              if (seen.add(result.src)) group.results.add(result);
            }
            if (group.hasResults) firstResultSource ??= group.name;
          }
          return _SourceSheetView(
            keyword: _keyword,
            groups: groupsByName.values.toList(),
            firstResultSource: firstResultSource,
            onSourceSearch: _showCustomKeyword,
            onSourceAliasSearch: _showAliasPicker,
            onRetry: _retry,
            onVerify: (name) =>
                _captchaFlow.start(_pluginFor(name), _keywordFor(name)),
            onOpenBrowser: _openInBrowser,
            onPlay: _openSearchItem,
            onClose: () => Navigator.of(context).pop(),
          );
        },
      );
  }
}
