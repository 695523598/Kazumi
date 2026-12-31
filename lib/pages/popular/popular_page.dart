import 'dart:async';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:kazumi/bean/widget/bangumi_mirror_error_widget.dart';
import 'package:kazumi/bean/widget/kazumi_menu.dart';
import 'package:kazumi/modules/bangumi/bangumi_item.dart';
import 'package:kazumi/pages/popular/popular_controller.dart';
import 'package:kazumi/request/apis/bangumi_api.dart';
import 'package:kazumi/services/network/bangumi_acceleration.dart';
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

  // 星影榜单式：每个分类一行横排同类动漫
  static const _rowTags = ['日常', '校园', '恋爱', '奇幻', '热血', '异世界', '搞笑', '悬疑'];
  final Map<String, List<BangumiItem>> _rowItems = {};
  bool _rowsLoading = false;

  Future<void> _loadCategoryRows() async {
    if (_rowsLoading || _rowItems.length >= _rowTags.length) return;
    _rowsLoading = true;
    for (final tag in _rowTags) {
      if (!mounted) break;
      if (_rowItems.containsKey(tag)) continue;
      try {
        final result =
            BangumiAcceleration.current == BangumiAcceleration.mirror
                ? await BangumiApi.getBangumiMirrorPopularSubjects(
                    tag: tag, limit: 12)
                : await BangumiApi.getBangumiList(rank: 1, tag: tag);
        if (!mounted) break;
        if (result.isNotEmpty) {
          setState(() => _rowItems[tag] = result.take(12).toList());
        }
      } catch (_) {
        // 单个分类失败不影响其他行
      }
    }
    _rowsLoading = false;
  }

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
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadCategoryRows());
  }

  @override
  void dispose() {
    scrollController.removeListener(scrollListener);
    scrollController.dispose();
    super.dispose();
  }

  void scrollListener() {
    popularController.scrollOffset = scrollController.offset;
    if (popularController.currentTag != '' &&
        scrollController.position.pixels >=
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
          Observer(builder: (_) {
            if (popularController.currentTag == '') {
              // 首页：分类一行横排（星影电影榜单式），图片在分类标题下面
              return SliverList.list(children: [
                if (popularController.trendList.isNotEmpty)
                  _CategoryRow(
                    title: '推荐',
                    items: popularController.trendList.take(12).toList(),
                    onMore: () => _selectTag(''),
                  ),
                for (final tag in _rowTags)
                  if ((_rowItems[tag] ?? const []).isNotEmpty)
                    _CategoryRow(
                      title: tag,
                      items: _rowItems[tag]!,
                      onMore: () => _selectTag(tag),
                    ),
                if (_rowItems.isEmpty && popularController.trendList.isEmpty)
                  const Padding(
                    padding: EdgeInsets.all(32),
                    child: Center(child: CircularProgressIndicator()),
                  ),
                const SizedBox(height: 96),
              ]);
            }
            // 点进某个分类：该分类动漫两个一排、字大一点
            return SliverMainAxisGroup(slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                  child: Text(popularController.currentTag,
                      style: const TextStyle(
                          fontSize: 24, fontWeight: FontWeight.w800)),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(
                    StyleString.cardSpace, 0, StyleString.cardSpace, 96),
                sliver: Observer(builder: (_) {
                  if (popularController.isTimeOut) {
                    return SliverToBoxAdapter(
                      child: SizedBox(
                        height: 400,
                        child: BangumiMirrorErrorWidget(
                          onRetry: () =>
                              popularController.queryBangumiByTag(),
                          onSettingsReturned: () {
                            if (mounted) setState(() {});
                          },
                        ),
                      ),
                    );
                  }
                  return contentGrid(popularController.bangumiList);
                }),
              ),
            ]);
          }),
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
    final width = MediaQuery.sizeOf(context).width;
    int crossCount = 2;
    if (width > LayoutBreakpoint.compact['width']!) crossCount = 4;
    if (width > LayoutBreakpoint.medium['width']!) crossCount = 5;
    final cardWidth = (width - 32 - (crossCount - 1) * 12) / crossCount;
    return SliverGrid(
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        mainAxisSpacing: 16,
        crossAxisSpacing: 12,
        crossAxisCount: crossCount,
        mainAxisExtent: cardWidth / 0.65 + 82,
      ),
      delegate: SliverChildBuilderDelegate(
        (BuildContext context, int index) =>
            _BigAnimeCard(item: bangumiList[index]),
        childCount: bangumiList.length,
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
      _loadCategoryRows();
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
  final _pageController = PageController(viewportFraction: 1.0);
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
    final size = MediaQuery.sizeOf(context);
    // 星影沉浸大海报：全宽全屏感，艺术字+小评分标+简介+圆点压在海报下部
    final height = (size.height * 0.72).clamp(480.0, 780.0);
    return SizedBox(
      height: height,
      child: Stack(
        children: [
          PageView.builder(
            controller: _pageController,
            itemCount: widget.items.length,
            onPageChanged: (i) => setState(() => _index = i),
            itemBuilder: (context, i) {
              final item = widget.items[i];
              final title = item.nameCn.isNotEmpty ? item.nameCn : item.name;
              return Stack(
                fit: StackFit.expand,
                children: [
                  NetworkImgLayer(
                    src: item.images['large'] ?? '',
                    width: size.width,
                    height: height,
                  ),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.black54,
                          Colors.transparent,
                          Colors.transparent,
                          Colors.black87,
                        ],
                        stops: [0.0, 0.28, 0.52, 1.0],
                      ),
                    ),
                  ),
                  Positioned(
                    left: 24,
                    right: 24,
                    bottom: 46,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // 艺术字标题
                        ShaderMask(
                          shaderCallback: (bounds) => const LinearGradient(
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
                              color: Colors.white,
                              fontSize: 34,
                              height: 1.15,
                              fontWeight: FontWeight.w900,
                              fontStyle: FontStyle.italic,
                              letterSpacing: 1.2,
                              shadows: [
                                Shadow(
                                    color: Color(0x88000000),
                                    blurRadius: 14,
                                    offset: Offset(0, 3)),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        // 小评分标
                        Wrap(
                          alignment: WrapAlignment.center,
                          spacing: 6,
                          children: [
                            if (item.ratingScore > 0)
                              _smallBadge(
                                  'Bangumi ${item.ratingScore.toStringAsFixed(1)}',
                                  const Color(0xFFEC407A)),
                            if (item.rank > 0)
                              _smallBadge(
                                  'TOP ${item.rank}', const Color(0xFFFF8A3B)),
                            if (item.airDate.isNotEmpty)
                              _smallBadge(
                                  item.airDate, const Color(0xFF5B8DEF)),
                          ],
                        ),
                        if (item.summary.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Text(
                            item.summary,
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 13,
                                height: 1.4),
                          ),
                        ],
                      ],
                    ),
                  ),
                  Positioned.fill(
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        onTap: () =>
                            context.pushNamed('/info/', arguments: item),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
          // 圆点指示
          Positioned(
            left: 0,
            right: 0,
            bottom: 16,
            child: Row(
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
                          ? Colors.white
                          : Colors.white.withValues(alpha: 0.35),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _smallBadge(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: Colors.white.withValues(alpha: 0.5)),
      ),
      child: Text(text,
          style: const TextStyle(
              color: Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.bold)),
    );
  }
}

/// 分类一行横排（星影电影榜单式）：分类标题一行，下面横排同类动漫图片
class _CategoryRow extends StatelessWidget {
  const _CategoryRow(
      {required this.title, required this.items, required this.onMore});
  final String title;
  final List<BangumiItem> items;
  final VoidCallback onMore;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 8, 10),
            child: Row(
              children: [
                Expanded(
                  child: Text(title,
                      style: const TextStyle(
                          fontSize: 23, fontWeight: FontWeight.w800)),
                ),
                TextButton(
                  onPressed: onMore,
                  child: Text('查看全部 ›',
                      style: TextStyle(
                          fontSize: 15, color: theme.colorScheme.primary)),
                ),
              ],
            ),
          ),
          SizedBox(
            height: 358,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: items.length,
              separatorBuilder: (_, __) => const SizedBox(width: 12),
              itemBuilder: (context, i) => SizedBox(
                width: 178,
                child: _BigAnimeCard(item: items[i]),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 大图大字动漫卡：图片在上、标题评分在图片下面，字比原来大
class _BigAnimeCard extends StatelessWidget {
  const _BigAnimeCard({required this.item});
  final BangumiItem item;

  @override
  Widget build(BuildContext context) {
    final title = item.nameCn.isNotEmpty ? item.nameCn : item.name;
    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: () => context.pushNamed('/info/', arguments: item),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AspectRatio(
            aspectRatio: 0.65,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(18),
              child: LayoutBuilder(
                builder: (context, constraints) => NetworkImgLayer(
                  src: item.images['large'] ?? '',
                  width: constraints.maxWidth,
                  height: constraints.maxHeight,
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  fontSize: 17, fontWeight: FontWeight.w600, height: 1.25)),
          const SizedBox(height: 3),
          Text(
            [
              if (item.ratingScore > 0)
                '★ ${item.ratingScore.toStringAsFixed(1)}',
              if (item.airDate.isNotEmpty) item.airDate,
            ].join('  ·  '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: 12,
                color: Theme.of(context).colorScheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}
