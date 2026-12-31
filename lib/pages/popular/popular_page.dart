import 'dart:async';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:kazumi/bean/widget/bangumi_mirror_error_widget.dart';
import 'package:kazumi/bean/widget/kazumi_menu.dart';
import 'package:kazumi/modules/bangumi/bangumi_item.dart';
import 'package:kazumi/pages/popular/popular_controller.dart';
import 'package:kazumi/bean/card/bangumi_card.dart';
import 'package:kazumi/bean/card/network_img_layer.dart';
import 'package:kazumi/utils/constants.dart';
import 'package:flutter_mobx/flutter_mobx.dart';
import 'package:window_manager/window_manager.dart';
import 'package:kazumi/services/logging/logger.dart';
import 'package:kazumi/services/platform/desktop_window_config.dart';
import 'package:kazumi/bean/appbar/drag_to_move_bar.dart' as dtb;
import 'package:kazumi/bean/appbar/sys_app_bar.dart';
import 'package:kazumi/utils/device.dart';

class PopularPage extends StatefulWidget {
  const PopularPage({
    super.key,
    required this.controller,
  });

  final PopularController controller;

  @override
  State<PopularPage> createState() => _PopularPageState();
}

class _PopularPageState extends State<PopularPage> {
  late final ScrollController scrollController;
  PopularController get popularController => widget.controller;

  @override
  void initState() {
    super.initState();
    scrollController = ScrollController(
      initialScrollOffset: popularController.scrollOffset,
    );
    scrollController.addListener(scrollListener);
    if (popularController.trendList.isEmpty) {
      popularController.queryBangumiByTrend();
    }
  }

  @override
  void dispose() {
    scrollController.removeListener(scrollListener);
    scrollController.dispose();
    super.dispose();
  }

  void scrollListener() {
    popularController.scrollOffset = scrollController.offset;
    if (scrollController.position.pixels >=
            scrollController.position.maxScrollExtent - 200 &&
        !popularController.isLoadingMore) {
      KazumiLogger()
          .i('PopularPageController: Fetching next recommendation batch');
      if (popularController.currentTag != '') {
        popularController.queryBangumiByTag();
      } else {
        popularController.queryBangumiByTrend();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: CustomScrollView(
        controller: scrollController,
        slivers: [
          buildSliverAppBar(),
          SliverToBoxAdapter(child: Observer(builder: (_) {
            final list = popularController.currentTag == '' ? popularController.trendList : popularController.bangumiList;
            if (list.isEmpty) return const SizedBox.shrink();
            return _HeroPosterCarousel(items: list.take(6).toList());
          })),
          SliverToBoxAdapter(child: Observer(builder: (_) => _CategoryGroups(
            currentTag: popularController.currentTag,
            onSelect: _selectTag,
          ))),
          SliverToBoxAdapter(
            child: Observer(
              builder: (_) => AnimatedOpacity(
                opacity: popularController.isLoadingMore ? 1.0 : 0.0,
                duration: const Duration(milliseconds: 300),
                child: popularController.isLoadingMore
                    ? const Padding(
                        padding: EdgeInsets.symmetric(horizontal: 4),
                        child: LinearProgressIndicator(minHeight: 4),
                      )
                    : const SizedBox(height: 4),
              ),
            ),
          ),
          SliverPadding(
              padding: const EdgeInsets.fromLTRB(
                  StyleString.cardSpace, 0, StyleString.cardSpace, 0),
              sliver: Observer(builder: (_) {
                if (popularController.isTimeOut) {
                  return SliverToBoxAdapter(
                    child: SizedBox(
                      height: 400,
                      child: BangumiMirrorErrorWidget(
                        onRetry: () {
                          if (popularController.trendList.isEmpty) {
                            popularController.queryBangumiByTrend();
                          } else {
                            popularController.queryBangumiByTag();
                          }
                        },
                        onSettingsReturned: () {
                          if (mounted) {
                            setState(() {});
                          }
                        },
                      ),
                    ),
                  );
                }
                return contentGrid(
                  (popularController.currentTag == '')
                      ? popularController.trendList
                      : popularController.bangumiList,
                );
              })),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => scrollController.animateTo(0,
            duration: const Duration(milliseconds: 350), curve: Curves.easeOut),
        child: const Icon(Icons.arrow_upward),
      ),
    );
  }

  Widget contentGrid(List<BangumiItem> bangumiList) {
    int crossCount = 3;
    if (MediaQuery.sizeOf(context).width > LayoutBreakpoint.compact['width']!) {
      crossCount = 5;
    }
    if (MediaQuery.sizeOf(context).width > LayoutBreakpoint.medium['width']!) {
      crossCount = 6;
    }
    return SliverPadding(
      padding: const EdgeInsets.all(8),
      sliver: SliverGrid(
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          // 行间距
          mainAxisSpacing: StyleString.cardSpace - 2,
          // 列间距
          crossAxisSpacing: StyleString.cardSpace,
          // 列数
          crossAxisCount: crossCount,
          mainAxisExtent:
              MediaQuery.of(context).size.width / crossCount / 0.65 +
                  MediaQuery.textScalerOf(context).scale(32.0),
        ),
        delegate: SliverChildBuilderDelegate(
          (BuildContext context, int index) {
            return bangumiList.isNotEmpty
                ? BangumiCardV(bangumiItem: bangumiList[index])
                : null;
          },
          childCount: bangumiList.isNotEmpty ? bangumiList.length : 10,
        ),
      ),
    );
  }

  Widget buildSliverAppBar() {
    const toolbarHeight = 72.0;
    const expandedHeight = 120.0;
    final theme = Theme.of(context);
    final size = MediaQuery.sizeOf(context);
    final collapsible = size.width < LayoutBreakpoint.compact['width']! &&
        size.height > size.width;
    return SliverAppBar(
      pinned: true,
      stretch: collapsible,
      toolbarHeight: toolbarHeight,
      expandedHeight: collapsible ? expandedHeight : null,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleSpacing: 0,
      centerTitle: false,
      systemOverlayStyle: SysAppBar.overlayStyleOf(context),
      actions: buildActions(),
      title: null,
      flexibleSpace: SafeArea(
        child: dtb.DragToMoveArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final t = ((constraints.maxHeight - toolbarHeight) /
                      (expandedHeight - toolbarHeight))
                  .clamp(0.0, 1.0);
              final capsuleColor = theme.colorScheme.surfaceContainerHighest
                  .withValues(alpha: 0.85);
              final capsuleBorder = theme.colorScheme.outlineVariant
                  .withValues(alpha: 0.6);
              return Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.only(
                      left: 12, top: 8, bottom: 8, right: 56),
                  child: SizedBox(
                    height: 42,
                    child: Row(
                      children: [
                        // 源胶囊：当前分类/热门番组，点开切换（星影源胶囊式）
                        Observer(
                          builder: (_) {
                            final bool isTrend =
                                popularController.currentTag == '';
                            return KazumiMenuButton(
                              animated: true,
                              style: const MenuStyle(
                                maximumSize:
                                    WidgetStatePropertyAll(Size(240, 350)),
                              ),
                              menuChildren: [
                                for (final tag in ['', ...defaultAnimeTags])
                                  KazumiMenuItem(
                                    label: tag.isEmpty ? '热门番组' : tag,
                                    selected:
                                        tag == popularController.currentTag,
                                    onPressed: () => _selectTag(tag),
                                  ),
                              ],
                              builder: (context, toggle) => InkWell(
                                borderRadius: BorderRadius.circular(21),
                                onTap: toggle,
                                child: Container(
                                  height: 42,
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 14),
                                  decoration: BoxDecoration(
                                    color: capsuleColor,
                                    borderRadius: BorderRadius.circular(21),
                                    border: Border.all(color: capsuleBorder),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.layers_rounded,
                                          size: 18,
                                          color: theme.colorScheme.primary),
                                      const SizedBox(width: 6),
                                      Text(
                                        isTrend
                                            ? '热门番组'
                                            : popularController.currentTag,
                                        textScaler: MediaQuery.textScalerOf(
                                                context)
                                            .clamp(maxScaleFactor: 1.2),
                                        style: TextStyle(
                                          fontSize: lerpDouble(15, 16, t),
                                          fontWeight: FontWeight.w600,
                                          color: theme.colorScheme.onSurface,
                                        ),
                                      ),
                                      const SizedBox(width: 2),
                                      Icon(Icons.expand_more_rounded,
                                          size: 18,
                                          color: theme
                                              .colorScheme.onSurfaceVariant),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                        const SizedBox(width: 10),
                        // 搜索胶囊：点进搜索页（星影搜索式）
                        Expanded(
                          child: InkWell(
                            borderRadius: BorderRadius.circular(21),
                            onTap: () => context.pushNamed('/search/'),
                            child: Container(
                              height: 42,
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 14),
                              decoration: BoxDecoration(
                                color: capsuleColor,
                                borderRadius: BorderRadius.circular(21),
                                border: Border.all(color: capsuleBorder),
                              ),
                              child: Row(
                                children: [
                                  Icon(Icons.search_rounded,
                                      size: 19,
                                      color:
                                          theme.colorScheme.onSurfaceVariant),
                                  const SizedBox(width: 8),
                                  Text(
                                    '搜索番剧',
                                    style: TextStyle(
                                      fontSize: 15,
                                      color:
                                          theme.colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  List<Widget> buildActions() {
    return <Widget>[
      IconButton(
        tooltip: '历史记录',
        onPressed: () => context.pushNamed('/settings/history/'),
        icon: const Icon(Icons.history),
      ),
      if (isDesktop() && !DesktopWindowConfig.showWindowButton)
        IconButton(
          tooltip: '退出',
          onPressed: () => windowManager.close(),
          icon: const Icon(Icons.close),
        ),
      if (isDesktop()) const SizedBox(width: 8),
    ];
  }

  Future<void> _selectTag(String selected) async {
    if (!mounted || selected == popularController.currentTag) return;
    scrollController.animateTo(0,
        duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
    popularController.setCurrentTag(selected);
    if (selected.isEmpty) {
      popularController.clearBangumiList();
      if (popularController.trendList.isEmpty) {
        await popularController.queryBangumiByTrend();
      }
    } else {
      await popularController.queryBangumiByTag(type: 'init');
    }
  }
}

/// 首页顶部沉浸大海报轮播（iOS 风格大圆角卡片）
class _HeroPosterCarousel extends StatefulWidget {
  const _HeroPosterCarousel({required this.items});
  final List<BangumiItem> items;
  @override
  State<_HeroPosterCarousel> createState() => _HeroPosterCarouselState();
}

class _HeroPosterCarouselState extends State<_HeroPosterCarousel> {
  final _pageController = PageController(viewportFraction: 0.92);
  Timer? _timer;
  int _index = 0;

  @override
  void initState() {
    super.initState();
    _startTimer();
  }

  void _startTimer() {
    _timer?.cancel();
    if (widget.items.length < 2) return;
    _timer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!mounted || !_pageController.hasClients) return;
      final next = (_index + 1) % widget.items.length;
      _pageController.animateToPage(next,
          duration: const Duration(milliseconds: 600),
          curve: Curves.easeInOut);
    });
  }

  @override
  void didUpdateWidget(covariant _HeroPosterCarousel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.items.length != widget.items.length) _startTimer();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final height = (width * 0.92 * 0.62).clamp(220.0, 420.0);
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 12),
      child: Column(
        children: [
          SizedBox(
            height: height,
            child: PageView.builder(
              controller: _pageController,
              itemCount: widget.items.length,
              onPageChanged: (i) => setState(() => _index = i),
              itemBuilder: (context, i) {
                final item = widget.items[i];
                final title = item.nameCn.isNotEmpty ? item.nameCn : item.name;
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(24),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        NetworkImgLayer(
                          src: item.images['large'] ?? '',
                          width: width,
                          height: height,
                        ),
                        const DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [Colors.transparent, Colors.black87],
                              stops: [0.45, 1.0],
                            ),
                          ),
                        ),
                        Positioned(
                          left: 18,
                          right: 18,
                          bottom: 16,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 24,
                                      fontWeight: FontWeight.w700)),
                              const SizedBox(height: 4),
                              Text(
                                [
                                  if (item.ratingScore > 0)
                                    '★ ${item.ratingScore.toStringAsFixed(1)}',
                                  if (item.airDate.isNotEmpty) item.airDate,
                                ].join('  ·  '),
                                style: const TextStyle(
                                    color: Colors.white70, fontSize: 13),
                              ),
                              if (item.summary.isNotEmpty) ...[
                                const SizedBox(height: 6),
                                Text(item.summary,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        color: Colors.white70,
                                        fontSize: 13,
                                        height: 1.35)),
                              ],
                            ],
                          ),
                        ),
                        Positioned.fill(
                          child: Material(
                            color: Colors.transparent,
                            child: InkWell(
                              onTap: () => context.pushNamed('/info/',
                                  arguments: item),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              for (var i = 0; i < widget.items.length; i++)
                AnimatedContainer(
                  duration: const Duration(milliseconds: 300),
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  width: i == _index ? 20 : 7,
                  height: 7,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(4),
                    color: i == _index
                        ? Theme.of(context).colorScheme.primary
                        : Theme.of(context)
                            .colorScheme
                            .onSurface
                            .withValues(alpha: 0.25),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 全部分类分组（照星影全部分类：分组标题 + 分类胶囊，点选切换）
class _CategoryGroups extends StatelessWidget {
  const _CategoryGroups({required this.currentTag, required this.onSelect});
  final String currentTag;
  final ValueChanged<String> onSelect;

  static const _groups = <String, List<String>>{
    '全部': [''],
    '剧情': ['日常', '校园', '恋爱', '治愈'],
    '冒险': ['奇幻', '热血', '异世界', '机战'],
    '轻松': ['搞笑', '偶像', '百合', '后宫'],
    '其他': ['原创', '悬疑', '轻改'],
  };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('全部分类',
              style: theme.textTheme.titleLarge
                  ?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 10),
          for (final entry in _groups.entries) ...[
            Text(entry.key,
                style: theme.textTheme.titleSmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                    fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final tag in entry.value)
                  ChoiceChip(
                    label: Text(tag.isEmpty ? '热门番组' : tag),
                    selected: tag == currentTag,
                    onSelected: (_) => onSelect(tag),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(20)),
                  ),
              ],
            ),
            const SizedBox(height: 14),
          ],
        ],
      ),
    );
  }
}
