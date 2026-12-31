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
import 'package:kazumi/services/logging/logger.dart';
import 'package:kazumi/services/storage/storage.dart';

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

  // 星影榜单式：每个分类一行横排同类动漫（国漫放推荐下面第一行）
  static const _rowTags = ['国漫', '日常', '校园', '恋爱', '奇幻', '热血', '异世界', '搞笑', '悬疑'];
  // 行标题到 Bangumi 查询标签：国漫走「中国」标签（和国漫排行榜一样）
  static const _rowQueryTags = {'国漫': '中国'};
  final Map<String, List<BangumiItem>> _rowItems = {};
  bool _rowsLoading = false;

  // 顶部沉浸海报展示哪个栏目，右上角三个点菜单里选，记住选择
  static const _posterColumns = ['推荐', ..._rowTags];
  String _posterColumn = '推荐';

  void _setPosterColumn(String column) {
    if (column == _posterColumn) return;
    setState(() => _posterColumn = column);
    GStorage.putSetting<String>(SettingsKeys.posterDisplayColumn, column);
    if (column != '推荐') _loadCategoryRows();
  }

  // 顶部海报数据：选中的栏目优先，该栏目还没加载出来先用推荐顶着
  List<BangumiItem> _heroItems() {
    if (_posterColumn != '推荐') {
      final items = _rowItems[_posterColumn] ?? const <BangumiItem>[];
      if (items.isNotEmpty) return items.take(6).toList();
    }
    return popularController.trendList.take(6).toList();
  }

  Future<void> _loadCategoryRows() async {
    if (_rowsLoading || _rowItems.length >= _rowTags.length) return;
    _rowsLoading = true;
    for (final tag in _rowTags) {
      if (!mounted) break;
      if (_rowItems.containsKey(tag)) continue;
      try {
        final queryTag = _rowQueryTags[tag] ?? tag;
        final result =
            BangumiAcceleration.current == BangumiAcceleration.mirror
                ? await BangumiApi.getBangumiMirrorPopularSubjects(
                    tag: queryTag, limit: 12)
                : await BangumiApi.getBangumiList(rank: 1, tag: queryTag);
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
    final savedColumn =
        GStorage.getSetting<String>(SettingsKeys.posterDisplayColumn);
    if (_posterColumns.contains(savedColumn)) {
      _posterColumn = savedColumn;
    }
    scrollController = ScrollController(
      initialScrollOffset: popularController.scrollOffset,
    );
    scrollController.addListener(scrollListener);
    if (popularController.trendList.isEmpty) {
      popularController.queryBangumiByTrend();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _loadCategoryRows();
    });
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
      backgroundColor: const Color(0xFF161210),
      body: Stack(
        children: [
          // 双层氛围背景第一层：当前海报放大模糊铺满整页
          Positioned.fill(
            child: Observer(builder: (_) {
              final items = _heroItems();
              final src =
                  items.isEmpty ? '' : (items.first.images['large'] ?? '');
              return _DoubleAmbientBackground(src: src);
            }),
          ),
          CustomScrollView(
            controller: scrollController,
            slivers: [
          SliverToBoxAdapter(child: Observer(builder: (_) {
            final items = _heroItems();
            if (items.isEmpty) return const SizedBox.shrink();
            return _HeroPosterCarousel(
                key: ValueKey('hero-$_posterColumn'), items: items);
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
                      onMore: () => _selectTag(_rowQueryTags[tag] ?? tag),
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
                  child: Text(
                      popularController.currentTag == '中国'
                          ? '国漫'
                          : popularController.currentTag,
                      style: const TextStyle(
                          fontSize: 24,
                          fontWeight: FontWeight.w800,
                          color: Colors.white)),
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
          _buildTopOverlay(),
        ],
      ),
    );
  }

  // 星影式顶部：源胶囊浮在沉浸海报上，右边圆形按钮
  Widget _buildTopOverlay() {
    final theme = Theme.of(context);
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
        child: Row(
          children: [
            Observer(
              builder: (_) {
                final isTrend = popularController.currentTag == '';
                return KazumiMenuButton(
                  animated: true,
                  style: const MenuStyle(
                      maximumSize: WidgetStatePropertyAll(Size(240, 350))),
                  menuChildren: [
                    // 左上角分类选择：国漫走「中国」标签，显示国漫
                    for (final entry in <(String, String)>[
                      ('热门番组', ''),
                      ('国漫', '中国'),
                      for (final tag in defaultAnimeTags) (tag, tag),
                    ])
                      KazumiMenuItem(
                        label: entry.$1,
                        selected: entry.$2 == popularController.currentTag,
                        onPressed: () => _selectTag(entry.$2),
                      ),
                  ],
                  builder: (context, toggle) => InkWell(
                    borderRadius: BorderRadius.circular(999),
                    onTap: toggle,
                    child: Container(
                      height: 42,
                      padding: const EdgeInsets.symmetric(horizontal: 14),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.35),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.layers_rounded,
                              size: 18, color: theme.colorScheme.primary),
                          const SizedBox(width: 6),
                          Text(
                            isTrend
                                ? '热门番组'
                                : popularController.currentTag == '中国'
                                    ? '国漫'
                                    : popularController.currentTag,
                            style: const TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w600,
                                color: Colors.white),
                          ),
                          const SizedBox(width: 2),
                          const Icon(Icons.expand_more_rounded,
                              size: 18, color: Colors.white70),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
            const Spacer(),
            IconButton(
              tooltip: '设置',
              onPressed: () => context.pushNamed('/settings/'),
              style: IconButton.styleFrom(
                backgroundColor: Colors.black.withValues(alpha: 0.35),
                foregroundColor: Colors.white,
              ),
              icon: const Icon(Icons.settings_rounded),
            ),
            const SizedBox(width: 8),
            // 右上角三个点：选哪个栏目的海报在顶部沉浸展示
            KazumiMenuButton(
              animated: true,
              style: const MenuStyle(
                  maximumSize: WidgetStatePropertyAll(Size(240, 420))),
              menuChildren: [
                const KazumiMenuItem(
                  leadingIcon: Icon(Icons.image_rounded),
                  onPressed: null,
                  label: '海报展示栏目',
                ),
                for (final column in _posterColumns)
                  KazumiMenuItem(
                    selected: column == _posterColumn,
                    onPressed: () => _setPosterColumn(column),
                    label: column,
                  ),
              ],
              builder: (context, toggle) => IconButton(
                tooltip: '海报展示',
                onPressed: toggle,
                style: IconButton.styleFrom(
                  backgroundColor: Colors.black.withValues(alpha: 0.35),
                  foregroundColor: Colors.white,
                ),
                icon: const Icon(Icons.more_vert_rounded),
              ),
            ),
          ],
        ),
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
  const _HeroPosterCarousel({super.key, required this.items});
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
    final height = (size.height * 0.82).clamp(540.0, 860.0);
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
                  // 星影沉浸式：海报慢推近（Ken Burns）
                  TweenAnimationBuilder<double>(
                    key: ValueKey('hero-kenburns-$i-${item.id}'),
                    tween: Tween(begin: 1.0, end: 1.13),
                    duration: const Duration(seconds: 5),
                    curve: Curves.easeOut,
                    builder: (context, scale, child) =>
                        Transform.scale(scale: scale, child: child),
                    child: NetworkImgLayer(
                      src: item.images['large'] ?? '',
                      width: size.width,
                      height: height,
                    ),
                  ),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.black54,
                          Colors.transparent,
                          Color(0x80161210),
                          Color(0xE6161210),
                        ],
                        stops: [0.0, 0.30, 0.68, 1.0],
                      ),
                    ),
                  ),
                  // 双层氛围背景第二层：粉蓝光晕压在海报上
                  const Positioned.fill(
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: RadialGradient(
                            center: Alignment(-0.7, -0.6),
                            radius: 1.1,
                            colors: [
                              Color(0x33FF8FAB),
                              Color(0x1A64B5F6),
                              Colors.transparent,
                            ],
                            stops: [0.0, 0.55, 1.0],
                          ),
                        ),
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
                              _ratingBadge('Bangumi',
                                  item.ratingScore.toStringAsFixed(1),
                                  const Color(0xFFEC407A)),
                            if (item.rank > 0)
                              _ratingBadge('TOP', '${item.rank}',
                                  const Color(0xFFFF8A3B)),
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

  Widget _ratingBadge(String label, String value, Color color) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Text(label,
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  fontWeight: FontWeight.bold)),
        ),
        const SizedBox(width: 5),
        Text(value,
            style: const TextStyle(
                color: Colors.white,
                fontSize: 14,
                fontWeight: FontWeight.bold)),
      ],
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
                          fontSize: 20,
                          fontWeight: FontWeight.w800,
                          color: Colors.white)),
                ),
                IconButton(
                  onPressed: onMore,
                  icon: const Icon(Icons.chevron_right_rounded,
                      size: 26, color: Colors.white70),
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
            child: Stack(
              children: [
                Positioned.fill(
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
                if (item.ratingScore > 0)
                  Positioned(
                    top: 8,
                    right: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.55),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(item.ratingScore.toStringAsFixed(1),
                          style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.bold)),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Text(title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                  height: 1.25,
                  color: Colors.white)),
          const SizedBox(height: 3),
          Text(
            item.airDate,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12, color: Colors.white60),
          ),
        ],
      ),
    );
  }
}

/// 双层氛围背景：海报放大模糊层 + 深色渐变/光晕层，整页铺底
class _DoubleAmbientBackground extends StatelessWidget {
  const _DoubleAmbientBackground({required this.src});
  final String src;

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    return Stack(
      fit: StackFit.expand,
      children: [
        const ColoredBox(color: Color(0xFF161210)),
        if (src.isNotEmpty)
          RepaintBoundary(
            child: Transform.scale(
              scale: 1.35,
              child: ImageFiltered(
                imageFilter: ImageFilter.blur(sigmaX: 36, sigmaY: 36),
                child: NetworkImgLayer(
                  src: src,
                  width: size.width,
                  height: size.height,
                  color: Colors.white.withValues(alpha: 0.5),
                  colorBlendMode: BlendMode.modulate,
                ),
              ),
            ),
          ),
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Color(0x66161210),
                Color(0xB3161210),
                Color(0xF2161210),
              ],
              stops: [0.0, 0.45, 1.0],
            ),
          ),
        ),
        const DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: Alignment(0.8, -0.7),
              radius: 1.2,
              colors: [
                Color(0x26FF8FAB),
                Color(0x1464B5F6),
                Colors.transparent,
              ],
              stops: [0.0, 0.5, 1.0],
            ),
          ),
        ),
      ],
    );
  }
}
