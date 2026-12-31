import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:window_manager/window_manager.dart';

import 'package:kazumi/bean/card/network_img_layer.dart';
import 'package:kazumi/bean/dialog/adaptive_bottom_sheet.dart';
import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/bean/widget/collect_button.dart';
import 'package:kazumi/bean/widget/embedded_native_control_area.dart';
import 'package:kazumi/modules/bangumi/bangumi_item.dart';
import 'package:kazumi/modules/characters/character_item.dart';
import 'package:kazumi/pages/info/info_actions_menu.dart';
import 'package:kazumi/pages/info/info_controller.dart';
import 'package:kazumi/pages/info/info_tabview.dart';
import 'package:kazumi/pages/info/rating_review_dialog.dart';
import 'package:kazumi/modules/roads/road_module.dart';
import 'package:kazumi/pages/info/source_sheet.dart';
import 'package:kazumi/pages/video/video_playback_args.dart';
import 'package:kazumi/services/plugin/plugin_search_service.dart';
import 'package:kazumi/plugins/plugins.dart';
import 'package:kazumi/plugins/plugins_controller.dart';
import 'package:kazumi/services/logging/logger.dart';
import 'package:kazumi/services/platform/desktop_window_config.dart';
import 'package:kazumi/services/storage/storage.dart';
import 'package:kazumi/utils/device.dart';

class InfoPage extends StatefulWidget {
  const InfoPage({
    super.key,
    required this.inputBangumiItem,
    required this.infoController,
    required this.pluginsController,
  });

  final BangumiItem inputBangumiItem;
  final InfoController infoController;
  final PluginsController pluginsController;

  @override
  State<InfoPage> createState() => _InfoPageState();
}

class _InfoPageState extends State<InfoPage>
    with SingleTickerProviderStateMixin, KazumiDialogOwner {
  static const List<String> _infoTabs = <String>[
    '概览',
    '吐槽',
    '角色',
    '关联',
    '制作人员',
  ];
  static const Duration _minimumBangumiInfoLoadingDuration =
      Duration(milliseconds: 600);

  InfoController get infoController => widget.infoController;
  late final TabController infoTabController;
  late final bool showRating;

  bool commentsIsLoading = false;
  bool charactersIsLoading = false;
  bool commentsQueryTimeout = false;
  bool commentsHasLoaded = false;
  bool charactersQueryTimeout = false;
  bool charactersIsEmpty = false;
  bool staffIsLoading = false;
  bool staffQueryTimeout = false;
  bool staffIsEmpty = false;
  bool _showBangumiInfoSkeleton = false;
  // 详情页线路/选集（后台搜固定/自动规则拿到真线路集数后显示）
  List<Road> _detailRoads = const [];
  Plugin? _detailPlugin;
  String _detailTitle = '';
  String _detailSrc = '';
  int _detailRoad = 0;
  bool _detailRoadsLoading = false;
  bool _detailRoadsFailed = false;

  bool get _isShowingBangumiInfoSkeleton =>
      infoController.isLoading || _showBangumiInfoSkeleton;

  bool _needsBangumiInfoRefresh(BangumiItem bangumiItem) {
    final votesCount = bangumiItem.votesCount;
    final missingVoteDistribution =
        votesCount.isEmpty || bangumiItem.votes <= 0 || votesCount.length < 10;
    return bangumiItem.summary == '' || missingVoteDistribution;
  }

  Future<void> loadCharacters() async {
    if (charactersIsLoading) return;
    setState(() {
      charactersIsLoading = true;
      charactersQueryTimeout = false;
      charactersIsEmpty = false;
    });
    try {
      await infoController
          .queryBangumiCharactersByID(infoController.bangumiItem.id);
      if (mounted) {
        setState(() {
          charactersIsLoading = false;
          if (infoController.characterList.isEmpty) {
            charactersIsEmpty = true;
          }
        });
      }
    } catch (e) {
      KazumiLogger().e('InfoPage: failed to load characters', error: e);
      if (mounted) {
        setState(() {
          charactersIsLoading = false;
          charactersQueryTimeout = true;
        });
      }
    }
  }

  Future<void> loadStaff() async {
    if (staffIsLoading) return;
    setState(() {
      staffIsLoading = true;
      staffQueryTimeout = false;
      staffIsEmpty = false;
    });
    try {
      await infoController
          .queryBangumiStaffsByID(infoController.bangumiItem.id);
      if (mounted) {
        setState(() {
          staffIsLoading = false;
          if (infoController.staffList.isEmpty) {
            staffIsEmpty = true;
          }
        });
      }
    } catch (e) {
      KazumiLogger().e('InfoPage: failed to load staff', error: e);
      if (mounted) {
        setState(() {
          staffIsLoading = false;
          staffQueryTimeout = true;
        });
      }
    }
  }

  Future<void> loadRelations() async {
    try {
      await infoController
          .queryBangumiRelationsByID(infoController.bangumiItem.id);
    } catch (e) {
      KazumiLogger().e('InfoPage: failed to load relations', error: e);
    }
  }

  Future<void> loadMoreComments({bool loadMore = false}) async {
    if (commentsIsLoading) return;
    setState(() {
      commentsIsLoading = true;
      commentsQueryTimeout = false;
    });
    try {
      await infoController.queryBangumiCommentsByID(
          infoController.bangumiItem.id,
          refresh: !loadMore);
      if (mounted) {
        setState(() {
          commentsIsLoading = false;
          commentsHasLoaded = true;
        });
      }
    } catch (e) {
      KazumiLogger().e('InfoPage: failed to load comments', error: e);
      if (mounted) {
        setState(() {
          commentsIsLoading = false;
          commentsQueryTimeout = true;
        });
      }
    }
  }

  Future<void> _openReviewEditor() async {
    if (dialogs.isRunning) return;
    if (!infoController.reviewsEnabled) {
      KazumiDialog.showToast(message: '请先开启 Bangumi 同步');
      return;
    }
    final localType = infoController.collectController.getCollectType(
      infoController.bangumiItem,
    );
    if (localType == 0) {
      KazumiDialog.showToast(message: '请先追番');
      return;
    }
    await dialogs.run((task) async {
      final submit = infoController.reviewSubmitter(localType);
      final draft = await task.loading(
        action: infoController.loadReview,
        message: '正在加载最新评价…',
        barrierDismissible: isDesktop(),
      );
      final editing = draft?.hasReviewContent ?? false;
      final submitted = await task.wait(
        showRatingReviewDialog(
          context,
          bangumiItem: infoController.bangumiItem,
          interest: draft,
          onSubmit: submit,
        ),
      );
      if (submitted == true && mounted) {
        KazumiDialog.showToast(
          context: context,
          message: editing ? '吐槽已更新' : '吐槽已发表',
        );
      }
    }, errorMessage: '无法获取最新评价，请稍后重试');
  }

  @override
  void initState() {
    super.initState();
    infoController.bangumiItem = widget.inputBangumiItem;
    infoController.characterList.clear();
    infoController.clearComments();
    infoController.staffList.clear();
    infoController.clearRelations();
    infoController.pluginSearchResponseList.clear();
    if (_needsBangumiInfoRefresh(infoController.bangumiItem)) {
      _showBangumiInfoSkeleton = true;
      _loadBangumiInfo();
    } else if (infoController.reviewsEnabled) {
      unawaited(
        infoController.loadReview().catchError((Object error) {
          KazumiLogger().w(
            'InfoPage: personal review refresh failed',
            error: error,
          );
          return null;
        }),
      );
    }
    // 概览下面要显示角色/制作人员横滑行，进详情就先加载
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      loadCharacters();
      loadStaff();
      unawaited(_loadDetailRoads());
    });
    infoTabController = TabController(length: _infoTabs.length, vsync: this);
    showRating = GStorage.getSetting(SettingsKeys.showRating);
    infoTabController.addListener(onInfoTabChanged);
  }

  void onInfoTabChanged() {
    final index = infoTabController.index;
    if (index == 1) {
      onCommentsTabSelected();
    }
    if (index == 2 &&
        infoController.characterList.isEmpty &&
        !charactersIsLoading &&
        !charactersIsEmpty &&
        !charactersQueryTimeout) {
      loadCharacters();
    }
    if (index == 3 && infoController.canLoadRelations) {
      loadRelations();
    }
    if (index == 4 &&
        infoController.staffList.isEmpty &&
        !staffIsLoading &&
        !staffIsEmpty &&
        !staffQueryTimeout) {
      loadStaff();
    }
  }

  Future<void> onCommentsTabSelected() async {
    final interest = infoController.interest;
    if (interest != null) {
      final updated = await infoController.fillInterestUserProfileIfNeeded();
      if (!mounted) return;
      if (updated) {
        setState(() {});
      }
    }
    if (infoController.commentsList.isEmpty &&
        !commentsIsLoading &&
        !commentsHasLoaded &&
        !commentsQueryTimeout) {
      loadMoreComments();
    }
  }

  @override
  void dispose() {
    infoTabController.removeListener(onInfoTabChanged);
    infoController.characterList.clear();
    infoController.clearComments();
    infoController.staffList.clear();
    infoController.clearRelations();
    infoController.pluginSearchResponseList.clear();
    infoTabController.dispose();
    super.dispose();
  }

  Future<void> _loadBangumiInfo() async {
    final loadingStartedAt = DateTime.now();
    try {
      // Attach metadata without replacing rendered image URLs.
      await infoController.queryBangumiInfoByID(
        infoController.bangumiItem.id,
        type: 'attach',
      );
    } catch (e) {
      KazumiLogger()
          .e('InfoPage: failed to query bangumi info by ID', error: e);
    } finally {
      if (mounted) {
        await _waitForMinimumBangumiInfoLoadingDuration(loadingStartedAt);
      }
      if (mounted) {
        setState(() {
          _showBangumiInfoSkeleton = false;
        });
      }
    }
  }


  /// 详情页后台拿真线路/选集：固定规则优先，没固定自动选最合适的，
  /// 拿到后线路横排和选集卡片直接显示，点卡片播那一集。
  Future<void> _loadDetailRoads() async {
    if (_detailRoadsLoading || widget.pluginsController.pluginList.isEmpty) {
      return;
    }
    setState(() {
      _detailRoadsLoading = true;
      _detailRoadsFailed = false;
    });
    final item = infoController.bangumiItem;
    final keyword = item.nameCn.isEmpty ? item.name : item.nameCn;
    final pinned =
        GStorage.getSetting<String>(SettingsKeys.pinnedPluginName);
    final service = PluginSearchService(
      infoController: infoController,
      pluginsController: widget.pluginsController,
    );
    try {
      if (pinned.isNotEmpty &&
          widget.pluginsController.pluginList
              .any((plugin) => plugin.name == pinned)) {
        await service.querySource(keyword, pinned)
            .timeout(const Duration(seconds: 10));
      } else {
        await service.queryAllSource(keyword)
            .timeout(const Duration(seconds: 10));
      }
    } catch (_) {
      // 超时也用已经搜到的结果
    }
    service.cancel();
    if (!mounted) return;
    // 按片名对上程度选结果，固定规则只用固定的。
    final targets = <String>{item.nameCn, item.name, ...item.alias}
        .where((name) => name.trim().isNotEmpty)
        .toList();
    String norm(String text) => text
        .toLowerCase()
        .replaceAll(RegExp(r'[\s\-_:：·・.,，。!！?？~～/\|()（）\[\]【】]'), '');
    ({String pluginName, String title, String src, double score})? best;
    for (final response in infoController.pluginSearchResponseList) {
      if (pinned.isNotEmpty && response.pluginName != pinned) continue;
      for (final result in response.data) {
        final name = norm(result.name);
        var score = 0.0;
        for (final target in targets) {
          final wanted = norm(target);
          if (name == wanted) {
            score = 100;
          } else if (name.startsWith(wanted)) {
            score = score < 86 ? 86 : score;
          } else if (name.contains(wanted)) {
            score = score < 76 ? 76 : score;
          }
        }
        if (best == null || score > best.score) {
          best = (
            pluginName: response.pluginName,
            title: result.name,
            src: result.src,
            score: score
          );
        }
      }
    }
    if (best == null || best.score < 45) {
      if (mounted) {
        setState(() {
          _detailRoadsLoading = false;
          _detailRoadsFailed = true;
        });
      }
      return;
    }
    try {
      final plugin = widget.pluginsController.pluginList
          .firstWhere((plugin) => plugin.name == best!.pluginName);
      final roads = await plugin.queryChapterRoads(best.src);
      if (!mounted) return;
      if (roads.isEmpty) {
        setState(() {
          _detailRoadsLoading = false;
          _detailRoadsFailed = true;
        });
        return;
      }
      // 固定线路优先，其次集数最多的线路。
      var road = 0;
      final pinnedRoadName =
          GStorage.getSetting<String>(SettingsKeys.pinnedRoadName);
      final pinnedRoadIndex =
          GStorage.getSetting<int>(SettingsKeys.pinnedRoadIndex);
      var matched = false;
      if (pinnedRoadName.isNotEmpty) {
        for (var i = 0; i < roads.length; i++) {
          if (roads[i].data.isNotEmpty &&
              norm(roads[i].name) == norm(pinnedRoadName)) {
            road = i;
            matched = true;
            break;
          }
        }
      }
      if (!matched &&
          pinnedRoadIndex >= 0 &&
          pinnedRoadIndex < roads.length &&
          roads[pinnedRoadIndex].data.isNotEmpty) {
        road = pinnedRoadIndex;
        matched = true;
      }
      if (!matched) {
        for (var i = 0; i < roads.length; i++) {
          if (roads[i].data.length > roads[road].data.length) road = i;
        }
      }
      setState(() {
        _detailRoads = roads;
        _detailPlugin = plugin;
        _detailTitle = best!.title;
        _detailSrc = best.src;
        _detailRoad = road;
        _detailRoadsLoading = false;
      });
    } catch (e) {
      KazumiLogger().w('InfoPage: failed to load detail roads', error: e);
      if (mounted) {
        setState(() {
          _detailRoadsLoading = false;
          _detailRoadsFailed = true;
        });
      }
    }
  }

  void _playDetailEpisode(int episode) {
    final plugin = _detailPlugin;
    if (plugin == null || _detailRoads.isEmpty) {
      _startWatching();
      return;
    }
    context.pushNamed(
      '/video/',
      arguments: OnlineVideoPlaybackArgs(
        bangumiItem: infoController.bangumiItem,
        plugin: plugin,
        title: _detailTitle,
        src: _detailSrc,
        roads: _detailRoads,
        initialRoad: _detailRoad,
        initialEpisode: episode,
      ),
    );
  }

  void _selectDetailRoad(int road) {
    if (road < 0 || road >= _detailRoads.length) return;
    setState(() => _detailRoad = road);
    // 手动切的线路记住，下次固定用这条。
    GStorage.putSetting<int>(SettingsKeys.pinnedRoadIndex, road);
    GStorage.putSetting<String>(
        SettingsKeys.pinnedRoadName, _detailRoads[road].name.trim());
  }

  String get _pinnedLabel {
    final plugin = GStorage.getSetting<String>(SettingsKeys.pinnedPluginName);
    final roadName = GStorage.getSetting<String>(SettingsKeys.pinnedRoadName);
    final roadIndex = GStorage.getSetting<int>(SettingsKeys.pinnedRoadIndex);
    if (plugin.isEmpty && roadIndex < 0 && roadName.isEmpty) {
      return '未固定 · 自动选最合适的';
    }
    final pluginLabel = plugin.isEmpty ? '自动规则' : pluginDisplayName(plugin);
    final roadLabel = roadName.isNotEmpty
        ? roadName
        : (roadIndex >= 0 ? '线路 ${roadIndex + 1}' : '自动线路');
    return '固定 $pluginLabel · $roadLabel';
  }

  /// 星漫：详情页上面自己选固定规则/线路，记住后下次优先用固定的，
  /// 自动选择不会换掉；也可以随时改选或取消固定。
  void _showPinnedSelector() {
    showAdaptiveBottomSheet<void>(
      context: context,
      maxHeightFactor: 0.88,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (sheetContext, setSheetState) {
            final pinnedPlugin =
                GStorage.getSetting<String>(SettingsKeys.pinnedPluginName);
            final pinnedRoadIndex =
                GStorage.getSetting<int>(SettingsKeys.pinnedRoadIndex);
            final pinnedRoadName =
                GStorage.getSetting<String>(SettingsKeys.pinnedRoadName);
            void refresh() {
              setSheetState(() {});
              if (mounted) setState(() {});
            }

            Widget option(String title, String subtitle, bool selected,
                VoidCallback onTap) {
              return ListTile(
                title: Text(title),
                subtitle: Text(subtitle),
                trailing: selected
                    ? Icon(Icons.push_pin_rounded,
                        color: Theme.of(sheetContext).colorScheme.primary)
                    : const Icon(Icons.circle_outlined),
                onTap: () {
                  onTap();
                  refresh();
                },
              );
            }

            return SafeArea(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.fromLTRB(20, 16, 20, 4),
                      child: Text('固定规则 / 线路',
                          style: TextStyle(
                              fontSize: 18, fontWeight: FontWeight.bold)),
                    ),
                    const Padding(
                      padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
                      child: Text(
                          '固定后按播放直接用固定的播，自动选择不会换掉；播不了会自动换别的线路。想换别的，在这里改选，或播放时在播放旁边手动切。',
                          style: TextStyle(fontSize: 13)),
                    ),
                    const Padding(
                      padding: EdgeInsets.fromLTRB(20, 8, 20, 0),
                      child: Text('固定规则',
                          style: TextStyle(
                              fontSize: 16, fontWeight: FontWeight.bold)),
                    ),
                    option('自动选择', '每次自动选最合适的规则', pinnedPlugin.isEmpty,
                        () => GStorage.putSetting<String>(
                            SettingsKeys.pinnedPluginName, '')),
                    for (final plugin in widget.pluginsController.pluginList)
                      option(
                        pluginDisplayName(plugin.name),
                        '固定用这个规则',
                        pinnedPlugin == plugin.name,
                        () => GStorage.putSetting<String>(
                            SettingsKeys.pinnedPluginName, plugin.name),
                      ),
                    const Divider(height: 24),
                    const Padding(
                      padding: EdgeInsets.fromLTRB(20, 0, 20, 0),
                      child: Text('固定线路',
                          style: TextStyle(
                              fontSize: 16, fontWeight: FontWeight.bold)),
                    ),
                    option(
                        '自动线路',
                        '每次自动选最合适的线路',
                        pinnedRoadIndex < 0 && pinnedRoadName.isEmpty,
                        () {
                          GStorage.putSetting<int>(
                              SettingsKeys.pinnedRoadIndex, -1);
                          GStorage.putSetting<String>(
                              SettingsKeys.pinnedRoadName, '');
                        }),
                    for (var i = 0; i < 8; i++)
                      option(
                        '线路 ${i + 1}',
                        i == pinnedRoadIndex && pinnedRoadName.isNotEmpty
                            ? pinnedRoadName
                            : '固定用第 ${i + 1} 条线路',
                        pinnedRoadIndex == i,
                        () {
                          GStorage.putSetting<int>(
                              SettingsKeys.pinnedRoadIndex, i);
                          GStorage.putSetting<String>(
                              SettingsKeys.pinnedRoadName, '');
                        },
                      ),
                    const SizedBox(height: 8),
                    Center(
                      child: TextButton.icon(
                        onPressed: () {
                          GStorage.putSetting<String>(
                              SettingsKeys.pinnedPluginName, '');
                          GStorage.putSetting<int>(
                              SettingsKeys.pinnedRoadIndex, -1);
                          GStorage.putSetting<String>(
                              SettingsKeys.pinnedRoadName, '');
                          refresh();
                        },
                        icon: const Icon(Icons.push_pin_outlined),
                        label: const Text('取消固定'),
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  void _startWatching({bool directPlay = true}) {
    if (widget.pluginsController.pluginList.isEmpty) {
      KazumiDialog.showToast(
        message: '还没有规则，无法开始观看',
        showActionButton: true,
        actionLabel: '添加规则',
        onActionPressed: () {
          if (mounted) context.pushNamed('/settings/plugin/');
        },
        duration: const Duration(seconds: 4),
      );
      return;
    }
    showAdaptiveBottomSheet<void>(
      context: context,
      maxHeightFactor: 0.88,
      builder: (_) => SourceSheet(
          infoController: infoController, directPlay: directPlay),
    );
  }


  String get _playerLabel {
    final ha = GStorage.getSetting<bool>(SettingsKeys.hAenable);
    final decoder = GStorage.getSetting<String>(SettingsKeys.hardwareDecoder);
    final renderer =
        GStorage.getSetting<String>(SettingsKeys.androidVideoRenderer);
    if (!ha) return '软解 · $renderer';
    return '$decoder · $renderer';
  }

  void _showPlayerSelector() {
    showAdaptiveBottomSheet<void>(
      context: context,
      maxHeightFactor: 0.88,
      builder: (sheetContext) {
        return StatefulBuilder(
          builder: (sheetContext, setSheetState) {
            final ha = GStorage.getSetting<bool>(SettingsKeys.hAenable);
            final decoder =
                GStorage.getSetting<String>(SettingsKeys.hardwareDecoder);
            final renderer = GStorage.getSetting<String>(
                SettingsKeys.androidVideoRenderer);
            Widget option({
              required String title,
              required String subtitle,
              required bool selected,
              required VoidCallback onTap,
            }) {
              return ListTile(
                title: Text(title),
                subtitle: Text(subtitle),
                trailing: selected
                    ? Icon(Icons.check_circle,
                        color: Theme.of(sheetContext).colorScheme.primary)
                    : const Icon(Icons.circle_outlined),
                onTap: () {
                  onTap();
                  setSheetState(() {});
                  if (mounted) setState(() {});
                },
              );
            }

            return SafeArea(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Padding(
                      padding: EdgeInsets.fromLTRB(20, 16, 20, 4),
                      child: Text('选择播放器',
                          style: TextStyle(
                              fontSize: 18, fontWeight: FontWeight.bold)),
                    ),
                    const Padding(
                      padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
                      child: Text('内置播放器内核，下次播放生效',
                          style: TextStyle(fontSize: 13)),
                    ),
                    option(
                      title: '自动（硬解优先）',
                      subtitle: 'auto · 启用任意可用解码器',
                      selected: ha && decoder == 'auto',
                      onTap: () {
                        GStorage.putSetting<bool>(SettingsKeys.hAenable, true);
                        GStorage.putSetting<String>(
                            SettingsKeys.hardwareDecoder, 'auto');
                      },
                    ),
                    option(
                      title: '硬解（最佳）',
                      subtitle: 'auto-safe · 启用最佳解码器',
                      selected: ha && decoder == 'auto-safe',
                      onTap: () {
                        GStorage.putSetting<bool>(SettingsKeys.hAenable, true);
                        GStorage.putSetting<String>(
                            SettingsKeys.hardwareDecoder, 'auto-safe');
                      },
                    ),
                    option(
                      title: '硬解（拷贝）',
                      subtitle: 'auto-copy · 带拷贝功能的最佳解码器',
                      selected: ha && decoder == 'auto-copy',
                      onTap: () {
                        GStorage.putSetting<bool>(SettingsKeys.hAenable, true);
                        GStorage.putSetting<String>(
                            SettingsKeys.hardwareDecoder, 'auto-copy');
                      },
                    ),
                    option(
                      title: '软解',
                      subtitle: '关闭硬件加速，兼容性最好',
                      selected: !ha,
                      onTap: () {
                        GStorage.putSetting<bool>(SettingsKeys.hAenable, false);
                      },
                    ),
                    const Divider(height: 24),
                    const Padding(
                      padding: EdgeInsets.fromLTRB(20, 0, 20, 8),
                      child: Text('视频渲染器',
                          style: TextStyle(
                              fontSize: 16, fontWeight: FontWeight.bold)),
                    ),
                    for (final entry in const <String, String>{
                      'auto': '自动选择',
                      'gpu': 'OpenGL · 通用稳健',
                      'gpu-next': 'Vulkan · 新设备最好',
                      'mediacodec_embed': '功耗最低，不支持超分辨率',
                    }.entries)
                      option(
                        title: entry.key,
                        subtitle: entry.value,
                        selected: renderer == entry.key,
                        onTap: () {
                          GStorage.putSetting<String>(
                              SettingsKeys.androidVideoRenderer, entry.key);
                        },
                      ),
                    const SizedBox(height: 16),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _waitForMinimumBangumiInfoLoadingDuration(
      DateTime loadingStartedAt) async {
    final elapsed = DateTime.now().difference(loadingStartedAt);
    final remaining = _minimumBangumiInfoLoadingDuration - elapsed;
    if (remaining > Duration.zero) {
      await Future.delayed(remaining);
    }
  }

  @override
  Widget build(BuildContext context) {
    final showWindowButton = DesktopWindowConfig.showWindowButton;
    final topOffset = Platform.isMacOS && showWindowButton ? 22.0 : 0.0;
    return Scaffold(
      backgroundColor: const Color(0xFF161210),
      body: NestedScrollView(
        headerSliverBuilder: (BuildContext context, bool innerBoxIsScrolled) {
          return <Widget>[
            SliverOverlapAbsorber(
              handle: NestedScrollView.sliverOverlapAbsorberHandleFor(context),
              sliver: SliverAppBar.medium(
                title: const SizedBox.shrink(),
                backgroundColor: Colors.transparent,
                surfaceTintColor: Colors.transparent,
                automaticallyImplyLeading: false,
                scrolledUnderElevation: 0.0,
                leading: EmbeddedNativeControlArea(
                  child: IconButton(
                    onPressed: () {
                      context.maybePop();
                    },
                    style: IconButton.styleFrom(
                      backgroundColor: Colors.black.withValues(alpha: 0.35),
                      foregroundColor: Colors.white,
                    ),
                    icon: const Icon(Icons.arrow_back),
                  ),
                ),
                actions: [
                  EmbeddedNativeControlArea(
                      child: CollectButton(
                        bangumiItem: infoController.bangumiItem,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  EmbeddedNativeControlArea(
                    child: InfoActionsMenu(
                      bangumiItem: infoController.bangumiItem,
                    ),
                  ),
                  if (isDesktop() && !showWindowButton)
                    CloseButton(onPressed: () => windowManager.close()),
                  SizedBox(width: 8),
                ],
                toolbarHeight: kToolbarHeight + topOffset,
                stretch: true,
                centerTitle: false,
                // 照截图尺寸：沉浸海报占上半屏，下面艺术字/评分/播放/
                // 简介/线路/选集卡片/演员阵容一整页往下排。
                expandedHeight:
                    1080 + kTextTabBarHeight + kToolbarHeight + topOffset,
                collapsedHeight: kTextTabBarHeight +
                    kToolbarHeight +
                    MediaQuery.paddingOf(context).top +
                    topOffset,
                flexibleSpace: FlexibleSpaceBar(
                  collapseMode: CollapseMode.pin,
                  background: Observer(builder: (context) {
                    final showBangumiInfoSkeleton =
                        _isShowingBangumiInfoSkeleton;
                    return Stack(
                      children: [
                        if (!showBangumiInfoSkeleton)
                          Positioned.fill(
                            bottom: kTextTabBarHeight,
                            child: IgnorePointer(
                              child: _InfoHeaderBackground(
                                imageUrl: infoController
                                        .bangumiItem.images['large'] ??
                                    '',
                              ),
                            ),
                          ),
                        SafeArea(
                          bottom: false,
                          child: EmbeddedNativeControlArea(
                            child: Align(
                              alignment: Alignment.topCenter,
                              child: Padding(
                                padding: const EdgeInsets.fromLTRB(
                                    16, kToolbarHeight, 16, 0),
                                child: _XingYingDetailHeader(
                                  bangumiItem: infoController.bangumiItem,
                                  isLoading: showBangumiInfoSkeleton,
                                  showRating: showRating,
                                  onPlay: () => _detailRoads.isEmpty ? _startWatching() : _playDetailEpisode(1),
                                  onEpisodes: () =>
                                      _startWatching(directPlay: false),
                                  pinnedLabel: _pinnedLabel,
                                  onPinnedSelect: _showPinnedSelector,
                                  detailRoads: _detailRoads,
                                  detailRoad: _detailRoad,
                                  detailRoadsLoading: _detailRoadsLoading,
                                  detailRoadsFailed: _detailRoadsFailed,
                                  onRoadSelect: _selectDetailRoad,
                                  onEpisodePlay: _playDetailEpisode,
                                  onRetryRoads: () =>
                                      unawaited(_loadDetailRoads()),
                                  characterList:
                                      infoController.characterList.toList(),
                                  onPlayerSelect: _showPlayerSelector,
                                  playerLabel: _playerLabel,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    );
                  }),
                ),
                forceElevated: innerBoxIsScrolled,
                bottom: TabBar(
                  controller: infoTabController,
                  isScrollable: true,
                  tabAlignment: TabAlignment.center,
                  dividerHeight: 0,
                  tabs: _infoTabs.map((name) => Tab(text: name)).toList(),
                ),
              ),
            ),
          ];
        },
        body: Observer(builder: (context) {
          final showBangumiInfoSkeleton = _isShowingBangumiInfoSkeleton;
          return InfoTabView(
            tabController: infoTabController,
            bangumiItem: infoController.bangumiItem,
            interest: infoController.interest,
            commentsQueryTimeout: commentsQueryTimeout,
            commentsHasLoaded: commentsHasLoaded,
            charactersQueryTimeout: charactersQueryTimeout,
            charactersIsEmpty: charactersIsEmpty,
            staffQueryTimeout: staffQueryTimeout,
            staffIsEmpty: staffIsEmpty,
            loadMoreComments: loadMoreComments,
            loadCharacters: loadCharacters,
            loadStaff: loadStaff,
            commentsList: infoController.commentsList.toList(growable: false),
            commentsIsLoading: commentsIsLoading,
            onWriteReview: _openReviewEditor,
            characterList: infoController.characterList,
            staffList: infoController.staffList,
            relationList: infoController.relationList,
            relationsIsLoading: infoController.relationsIsLoading,
            relationsQueryTimeout: infoController.relationsQueryTimeout,
            relationsHasLoaded: infoController.relationsHasLoaded,
            loadRelations: loadRelations,
            isLoading: showBangumiInfoSkeleton,
          );
        }),
      ),
    );
  }
}

class _InfoHeaderBackground extends StatelessWidget {
  const _InfoHeaderBackground({
    required this.imageUrl,
  });

  static const double _downsample = 0.5;
  static const double _blurSigma = 0.0;
  static const double _opacity = 1.0;
  static const double _edgeBleed = 32.0;
  static const double _bottomFeatherHeight = 260.0;

  final String imageUrl;

  @override
  Widget build(BuildContext context) {
    if (imageUrl.isEmpty) {
      return const SizedBox.shrink();
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final height = constraints.maxHeight;
        if (width <= 0 || height <= 0) {
          return const SizedBox.shrink();
        }

        final rasterWidth = width * _downsample;
        final rasterHeight = (height + _edgeBleed) * _downsample;

        final backgroundColor = const Color(0xFF161210);

        return ClipRect(
          child: Stack(
            fit: StackFit.expand,
            children: [
              // 双层氛围背景第一层：海报放大模糊铺底
              Positioned.fill(
                child: RepaintBoundary(
                  child: Transform.scale(
                    scale: 1.35,
                    child: ImageFiltered(
                      imageFilter: ImageFilter.blur(sigmaX: 34, sigmaY: 34),
                      child: NetworkImgLayer(
                        src: imageUrl,
                        width: width,
                        height: height,
                        fadeInDuration: Duration.zero,
                        fadeOutDuration: Duration.zero,
                        color: Colors.white.withValues(alpha: 0.55),
                        colorBlendMode: BlendMode.modulate,
                      ),
                    ),
                  ),
                ),
              ),
              ShaderMask(
                shaderCallback: (bounds) {
                  return const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.white,
                      Colors.transparent,
                    ],
                    stops: [0.8, 1],
                  ).createShader(bounds);
                },
                child: Align(
                  alignment: Alignment.topCenter,
                  child: RepaintBoundary(
                    child: Transform.scale(
                      scale: 1 / _downsample,
                      alignment: Alignment.topCenter,
                      filterQuality: FilterQuality.medium,
                      child: SizedBox(
                        width: rasterWidth,
                        height: rasterHeight,
                        child: ImageFiltered(
                          imageFilter: ImageFilter.blur(
                            sigmaX: _blurSigma * _downsample,
                            sigmaY: _blurSigma * _downsample,
                          ),
                          child: NetworkImgLayer(
                            src: imageUrl,
                            width: rasterWidth,
                            height: rasterHeight,
                            fadeInDuration: Duration.zero,
                            fadeOutDuration: Duration.zero,
                            filterQuality: FilterQuality.medium,
                            color: Colors.white.withValues(alpha: _opacity),
                            colorBlendMode: BlendMode.modulate,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              // 双层氛围背景第二层：粉蓝光晕
              const Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: RadialGradient(
                        center: Alignment(-0.7, -0.6),
                        radius: 1.1,
                        colors: [
                          Color(0x2EFF8FAB),
                          Color(0x1764B5F6),
                          Colors.transparent,
                        ],
                        stops: [0.0, 0.55, 1.0],
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                height: _bottomFeatherHeight,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        backgroundColor.withValues(alpha: 0),
                        backgroundColor.withValues(alpha: 0.72),
                        backgroundColor,
                      ],
                      stops: const [0, 0.55, 1],
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// 照截图的详情页：沉浸式大海报全屏、艺术字在海报下部、评分行、
/// 粉色播放大钮、图标行（只放真功能）、简介、线路横排在选集上面、
/// 选集卡片、演员阵容圆头像。没有现成功能的图标不造假。
class _XingYingDetailHeader extends StatelessWidget {
  const _XingYingDetailHeader({
    required this.bangumiItem,
    required this.isLoading,
    required this.showRating,
    required this.onPlay,
    required this.onEpisodes,
    required this.pinnedLabel,
    required this.onPinnedSelect,
    required this.detailRoads,
    required this.detailRoad,
    required this.detailRoadsLoading,
    required this.detailRoadsFailed,
    required this.onRoadSelect,
    required this.onEpisodePlay,
    required this.onRetryRoads,
    required this.characterList,
    required this.onPlayerSelect,
    required this.playerLabel,
  });

  final BangumiItem bangumiItem;
  final bool isLoading;
  final bool showRating;
  final VoidCallback onPlay;
  final VoidCallback onEpisodes;
  final String pinnedLabel;
  final VoidCallback onPinnedSelect;
  final List<Road> detailRoads;
  final int detailRoad;
  final bool detailRoadsLoading;
  final bool detailRoadsFailed;
  final ValueChanged<int> onRoadSelect;
  final ValueChanged<int> onEpisodePlay;
  final VoidCallback onRetryRoads;
  final List<CharacterItem> characterList;
  final VoidCallback onPlayerSelect;
  final String playerLabel;

  @override
  Widget build(BuildContext context) {
    final title =
        bangumiItem.nameCn == '' ? bangumiItem.name : bangumiItem.nameCn;
    final screenHeight = MediaQuery.sizeOf(context).height;
    final metaParts = <String>[
      if (bangumiItem.ratingScore > 0)
        '★ ${bangumiItem.ratingScore.toStringAsFixed(1)}',
      if (bangumiItem.airDate != '') bangumiItem.airDate,
      if (bangumiItem.rank > 0) '排名 #${bangumiItem.rank}',
    ];
    final road = detailRoads.isNotEmpty &&
            detailRoad >= 0 &&
            detailRoad < detailRoads.length
        ? detailRoads[detailRoad]
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      children: [
        // 沉浸海报占上半屏，艺术字压在海报下部
        SizedBox(height: screenHeight * 0.40),
        ShaderMask(
          shaderCallback: (bounds) => const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color(0xFFFF8FAB),
              Color(0xFFFFC94D),
              Color(0xFF64B5F6),
            ],
          ).createShader(bounds),
          child: Text(
            title,
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 34,
              height: 1.15,
              fontWeight: FontWeight.w900,
              fontStyle: FontStyle.italic,
              letterSpacing: 1.2,
              color: Colors.white,
              shadows: [
                Shadow(
                  color: Color(0x66000000),
                  blurRadius: 12,
                  offset: Offset(0, 3),
                ),
              ],
            ),
          ),
        ),
        if (metaParts.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(
            metaParts.join(' | '),
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white, fontSize: 14),
          ),
        ],
        // 评分行：只有真数据（Bangumi/TOP/评分人数），不造假 IMDb 等
        if ((showRating && bangumiItem.ratingScore > 0) ||
            bangumiItem.rank > 0 ||
            bangumiItem.votes > 0) ...[
          const SizedBox(height: 12),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              if (showRating && bangumiItem.ratingScore > 0)
                _ratingBadge(
                  'Bangumi', bangumiItem.ratingScore.toStringAsFixed(1),
                  const [Color(0xFFF48FB1), Color(0xFFEC407A)],
                ),
              if (bangumiItem.rank > 0)
                _ratingBadge(
                  'TOP', '${bangumiItem.rank}',
                  const [Color(0xFFFFC94D), Color(0xFFFF8A3B)],
                ),
              if (bangumiItem.votes > 0)
                _ratingBadge(
                  '评分人数', '${bangumiItem.votes}',
                  const [Color(0xFF64B5F6), Color(0xFF5B8DEF)],
                ),
            ],
          ),
        ],
        const SizedBox(height: 18),
        // 粉色播放大钮：按播放直接播，不选线路
        FractionallySizedBox(
          widthFactor: 0.86,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                  colors: [Color(0xFFFFC2D4), Color(0xFFFFB59E)]),
              borderRadius: BorderRadius.circular(999),
            ),
            child: FilledButton.icon(
              onPressed: isLoading ? null : onPlay,
              icon: const Icon(Icons.play_arrow_rounded),
              label: const Text('播放'),
              style: FilledButton.styleFrom(
                backgroundColor: Colors.transparent,
                shadowColor: Colors.transparent,
                foregroundColor: const Color(0xFF6B1039),
                minimumSize: const Size.fromHeight(58),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(999)),
                textStyle:
                    const TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ),
        const SizedBox(height: 16),
        // 图标行：只放真功能（固定规则/播放器/选集），不造假音乐投屏
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            _iconAction(Icons.push_pin_outlined, '固定规则', onPinnedSelect),
            _iconAction(Icons.tune_rounded, '播放器', onPlayerSelect),
            _iconAction(
                Icons.playlist_play_rounded, '选集', isLoading ? null : onEpisodes),
          ],
        ),
        const SizedBox(height: 4),
        Text(playerLabel,
            style: const TextStyle(color: Colors.white54, fontSize: 11)),
        if (bangumiItem.summary.isNotEmpty) ...[
          const SizedBox(height: 18),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              bangumiItem.summary,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  color: Colors.white, fontSize: 15, height: 1.5),
            ),
          ),
        ],
        const SizedBox(height: 18),
        // 线路横排（选集上面）：左边规则胶囊，右边线路名，选中下划线
        Align(
          alignment: Alignment.centerLeft,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                InkWell(
                  onTap: onPinnedSelect,
                  borderRadius: BorderRadius.circular(999),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 10),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 180),
                          child: Text(pinnedLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  fontStyle: FontStyle.italic)),
                        ),
                        const SizedBox(width: 6),
                        const Icon(Icons.swap_horiz_rounded,
                            size: 18, color: Colors.white70),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 18),
                if (detailRoads.isNotEmpty)
                  for (var i = 0; i < detailRoads.length; i++) ...[
                    _roadTab(
                      detailRoads[i].name.trim().isEmpty
                          ? '线路 ${i + 1}'
                          : detailRoads[i].name.trim(),
                      i == detailRoad,
                      () => onRoadSelect(i),
                    ),
                    const SizedBox(width: 22),
                  ]
                else
                  _roadTab(
                      detailRoadsLoading ? '线路加载中…' : '自动线路', true, null),
              ],
            ),
          ),
        ),
        const SizedBox(height: 20),
        // 选集标题行
        Row(
          children: [
            const Icon(Icons.playlist_play_rounded,
                color: Colors.white, size: 26),
            const SizedBox(width: 8),
            const Text('选集',
                style: TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.w700)),
            const Spacer(),
            InkWell(
              onTap: isLoading ? null : onEpisodes,
              child: const Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.grid_view_rounded,
                      color: Colors.white70, size: 20),
                  SizedBox(width: 4),
                  Text('全部',
                      style: TextStyle(color: Colors.white, fontSize: 15)),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        // 选集卡片：真集数，点卡片直接播那一集
        if (road != null && road.data.isNotEmpty)
          SizedBox(
            height: 150,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: road.data.length.clamp(0, 30),
              separatorBuilder: (_, __) => const SizedBox(width: 12),
              itemBuilder: (context, index) {
                final label = index < road.identifier.length &&
                        road.identifier[index].trim().isNotEmpty
                    ? road.identifier[index].trim()
                    : '第${index + 1}集';
                return _episodeCard(context, index, label);
              },
            ),
          )
        else
          InkWell(
            onTap: detailRoadsFailed ? onRetryRoads : onEpisodes,
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 22),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.06),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Text(
                detailRoadsLoading
                    ? '正在加载线路和选集…'
                    : (detailRoadsFailed ? '线路没加载出来，点这里重试' : '点这里选集播放'),
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70, fontSize: 14),
              ),
            ),
          ),
        // 演员阵容：角色圆头像横滑
        if (characterList.isNotEmpty) ...[
          const SizedBox(height: 24),
          const Align(
            alignment: Alignment.centerLeft,
            child: Row(
              children: [
                Icon(Icons.badge_outlined, color: Colors.white, size: 24),
                SizedBox(width: 8),
                Text('演员阵容',
                    style: TextStyle(
                        color: Colors.white,
                        fontSize: 20,
                        fontWeight: FontWeight.w700)),
              ],
            ),
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: 128,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: characterList.length.clamp(0, 20),
              separatorBuilder: (_, __) => const SizedBox(width: 16),
              itemBuilder: (context, index) {
                final c = characterList[index];
                final actor =
                    c.actorList.isNotEmpty ? c.actorList.first.name : '';
                return SizedBox(
                  width: 84,
                  child: Column(
                    children: [
                      ClipOval(
                        child: NetworkImgLayer(
                          src: c.avator.grid.isNotEmpty
                              ? c.avator.grid
                              : c.avator.medium,
                          width: 84,
                          height: 84,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        c.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.w600),
                      ),
                      if (actor.isNotEmpty)
                        Text(
                          'CV $actor',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                              color: Colors.white60, fontSize: 11),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
        const SizedBox(height: 16),
      ],
    );
  }

  Widget _iconAction(IconData icon, String label, VoidCallback? onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: Colors.white, size: 28),
            const SizedBox(height: 6),
            Text(label,
                style: const TextStyle(color: Colors.white, fontSize: 13)),
          ],
        ),
      ),
    );
  }

  Widget _roadTab(String label, bool selected, VoidCallback? onTap) {
    return InkWell(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: TextStyle(
              color: selected ? Colors.white : Colors.white60,
              fontSize: 16,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
          const SizedBox(height: 6),
          Container(
            width: 36,
            height: 3,
            decoration: BoxDecoration(
              color: selected ? Colors.white : Colors.transparent,
              borderRadius: BorderRadius.circular(999),
            ),
          ),
        ],
      ),
    );
  }

  Widget _episodeCard(BuildContext context, int index, String label) {
    final width = MediaQuery.sizeOf(context).width * 0.46;
    return InkWell(
      onTap: () => onEpisodePlay(index + 1),
      borderRadius: BorderRadius.circular(16),
      child: SizedBox(
        width: width,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Stack(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: NetworkImgLayer(
                    src: bangumiItem.images['large'] ?? '',
                    width: width,
                    height: 104,
                  ),
                ),
                if (index == 0) ...[
                  Positioned.fill(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                            color: const Color(0xFFFF8FAB), width: 2),
                      ),
                    ),
                  ),
                  const Positioned(
                    top: 10,
                    right: 10,
                    child: CircleAvatar(
                      radius: 20,
                      backgroundColor: Colors.white,
                      child: Icon(Icons.play_arrow_rounded,
                          color: Colors.black, size: 24),
                    ),
                  ),
                ],
                Positioned(
                  left: 10,
                  bottom: 8,
                  child: Text(
                    '第${index + 1}集',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      shadows: [
                        Shadow(color: Colors.black, blurRadius: 8),
                      ],
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: index == 0
                    ? const Color(0xFFFF8FAB)
                    : Colors.white,
                fontSize: 14,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _ratingBadge(String label, String value, List<Color> colors) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: colors,
        ),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Colors.white.withValues(alpha: 0.55)),
        boxShadow: [
          BoxShadow(
            color: colors.last.withValues(alpha: 0.35),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label,
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11.5,
                  fontWeight: FontWeight.bold)),
          const SizedBox(width: 5),
          Text(value,
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13,
                  fontWeight: FontWeight.bold)),
        ],
      ),
    );
  }
}
