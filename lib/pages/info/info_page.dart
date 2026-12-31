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
import 'package:kazumi/pages/info/info_actions_menu.dart';
import 'package:kazumi/pages/info/info_controller.dart';
import 'package:kazumi/pages/info/info_tabview.dart';
import 'package:kazumi/pages/info/rating_review_dialog.dart';
import 'package:kazumi/pages/info/source_sheet.dart';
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
                // 海报不要太大：头高 720 收至 540，播放钮/选集一屏可见。
                expandedHeight:
                    540 + kTextTabBarHeight + kToolbarHeight + topOffset,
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
                                  onPlay: () => _startWatching(),
                                  onEpisodes: () =>
                                      _startWatching(directPlay: false),
                                  pinnedLabel: _pinnedLabel,
                                  onPinnedSelect: _showPinnedSelector,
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

/// 星影式详情页头：海报左、标题/元信息/评分标右，
/// 标签在海报下面整行胶囊，底部大播放钮 + 播放器选择。
class _XingYingDetailHeader extends StatelessWidget {
  const _XingYingDetailHeader({
    required this.bangumiItem,
    required this.isLoading,
    required this.showRating,
    required this.onPlay,
    required this.onEpisodes,
    required this.pinnedLabel,
    required this.onPinnedSelect,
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
  final VoidCallback onPlayerSelect;
  final String playerLabel;

  static const List<Color> _tagColors = <Color>[
    Color(0xFF5B8DEF),
    Color(0xFFFF7A93),
    Color(0xFF2FBF9B),
    Color(0xFFFFA53B),
    Color(0xFF9B7BFF),
    Color(0xFF38B6D3),
    Color(0xFFFF6B6B),
    Color(0xFF7BC950),
  ];

  @override
  Widget build(BuildContext context) {
    final title =
        bangumiItem.nameCn == '' ? bangumiItem.name : bangumiItem.nameCn;
    final metaParts = <String>[
      if (bangumiItem.ratingScore > 0)
        '★ ${bangumiItem.ratingScore.toStringAsFixed(1)}',
      if (bangumiItem.airDate != '') bangumiItem.airDate,
      if (bangumiItem.rank > 0) '排名 #${bangumiItem.rank}',
      if (bangumiItem.votes > 0) '评分人数', '${bangumiItem.votes}',
    ];
    final tags = bangumiItem.tags
        .where((t) => t.name.trim().isNotEmpty)
        .take(8)
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      children: [
        // 沉浸大图留白（海报不要太大）：内容压在下部
        const SizedBox(height: 56),
        // 艺术字标题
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
              fontSize: 30,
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
          const SizedBox(height: 8),
          Text(
            metaParts.join(' | '),
            textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.white, fontSize: 13),
          ),
        ],
        // 评分标：渐变玻璃，海报下面整行
        if ((showRating && bangumiItem.ratingScore > 0) ||
            bangumiItem.rank > 0 ||
            bangumiItem.votes > 0) ...[
          const SizedBox(height: 14),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 6,
            runSpacing: 6,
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
        // 标签：海报下面整行，不压海报
        if (tags.isNotEmpty) ...[
          const SizedBox(height: 14),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 6,
            runSpacing: 6,
            children: [
              for (var i = 0; i < tags.length; i++)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                  decoration: BoxDecoration(
                    color: _tagColors[i % _tagColors.length]
                        .withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: _tagColors[i % _tagColors.length]
                          .withValues(alpha: 0.45),
                    ),
                  ),
                  child: Text(
                    tags[i].name,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: _tagColors[i % _tagColors.length],
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
            ],
          ),
        ],
        const SizedBox(height: 16),
        // 固定规则/线路：详情页上面自己选，点开改选或取消固定
        InkWell(
          onTap: onPinnedSelect,
          borderRadius: BorderRadius.circular(999),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                  color: Colors.white.withValues(alpha: 0.35)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(Icons.push_pin_rounded,
                    size: 16, color: Colors.white),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(pinnedLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13,
                          fontWeight: FontWeight.w600)),
                ),
                const SizedBox(width: 4),
                const Text('自己选',
                    style: TextStyle(color: Colors.white70, fontSize: 13)),
                const Icon(Icons.chevron_right_rounded,
                    size: 18, color: Colors.white70),
              ],
            ),
          ),
        ),
        const SizedBox(height: 12),
        // 星影式粉色渐变播放大钮居中
        FractionallySizedBox(
          widthFactor: 0.72,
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
                minimumSize: const Size.fromHeight(56),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(999)),
                textStyle:
                    const TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ),
        TextButton.icon(
          onPressed: onPlayerSelect,
          icon: const Icon(Icons.tune_rounded, size: 16, color: Colors.white70),
          label: Text(playerLabel,
              style: const TextStyle(color: Colors.white70, fontSize: 13)),
        ),
        if (bangumiItem.summary.isNotEmpty) ...[
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              bangumiItem.summary,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  color: Colors.white, fontSize: 14, height: 1.45),
            ),
          ),
        ],
        const SizedBox(height: 14),
        // 星影式选集行
        InkWell(
          onTap: isLoading ? null : onEpisodes,
          child: const Row(
            children: [
              Icon(Icons.playlist_play_rounded, color: Colors.white),
              SizedBox(width: 8),
              Text('选集',
                  style: TextStyle(
                      color: Colors.white,
                      fontSize: 17,
                      fontWeight: FontWeight.w700)),
              Spacer(),
              Icon(Icons.chevron_right_rounded, color: Colors.white70),
            ],
          ),
        ),
      ],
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
      child: Stack(
        children: [
          // 上半截白色反光带，玻璃感
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(999),
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.white.withValues(alpha: 0.38),
                    Colors.white.withValues(alpha: 0.0),
                  ],
                  stops: const [0, 0.55],
                ),
              ),
            ),
          ),
          Row(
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
        ],
      ),
    );
  }
}
