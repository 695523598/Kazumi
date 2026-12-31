import 'package:flutter/material.dart';
import 'package:flutter_modular/flutter_modular.dart';
import 'package:kazumi/bean/card/network_img_layer.dart';
import 'package:kazumi/modules/bangumi/bangumi_item.dart';
import 'package:kazumi/request/apis/bangumi_api.dart';
import 'package:kazumi/services/network/bangumi_acceleration.dart';
import 'package:kazumi/utils/search_parser.dart';

/// 排行榜页（原时间表位置）：周排行榜 / 月排行榜 / 国漫排行榜，
/// 数据与样式复用原首页榜单，不内置片源。
class RankingPage extends StatefulWidget {
  const RankingPage({super.key});

  @override
  State<RankingPage> createState() => _RankingPageState();
}

class _RankingPageState extends State<RankingPage> {
  final Map<String, List<BangumiItem>> _rankItems = {};
  bool _loading = true;

  String _fmtDate(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  @override
  void initState() {
    super.initState();
    _loadRankings();
  }

  Future<void> _loadRankings() async {
    final mirror =
        BangumiAcceleration.current == BangumiAcceleration.mirror;
    // 周排行榜：Bangumi 热门趋势 TOP 10（镜像走镜像热门）
    try {
      final result = mirror
          ? await BangumiApi.getBangumiMirrorPopularSubjects(limit: 10)
          : await BangumiApi.getBangumiTrendsList(limit: 10);
      if (mounted && result.isNotEmpty) {
        setState(() => _rankItems['周排行榜'] = result.take(10).toList());
      }
    } catch (_) {}
    // 月排行榜：近 30 天开播、按热度排（镜像模式无日期搜索，取热门下一页）
    try {
      List<BangumiItem> result;
      if (mirror) {
        result = await BangumiApi.getBangumiMirrorPopularSubjects(
            limit: 12, offset: 24);
      } else {
        final now = DateTime.now();
        final page = await BangumiApi.bangumiSearch(
          '',
          limit: 12,
          sort: 'heat',
          dateRange: SearchDateRange(
            start: _fmtDate(now.subtract(const Duration(days: 30))),
            end: _fmtDate(now.add(const Duration(days: 7))),
          ),
        );
        result = page?.items ?? const [];
      }
      if (mounted && result.isNotEmpty) {
        setState(() => _rankItems['月排行榜'] = result.take(12).toList());
      }
    } catch (_) {}
    // 国漫排行榜：中国标签、按 Bangumi 排名排
    try {
      final result = mirror
          ? await BangumiApi.getBangumiMirrorPopularSubjects(
              tag: '中国', limit: 12)
          : await BangumiApi.getBangumiList(rank: 0, tag: '中国');
      if (mounted && result.isNotEmpty) {
        setState(() => _rankItems['国漫排行榜'] = result.take(12).toList());
      }
    } catch (_) {}
    if (mounted) setState(() => _loading = false);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF161210),
      body: SafeArea(
        bottom: false,
        child: ListView(
          padding: const EdgeInsets.only(bottom: 96),
          children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 12, 16, 2),
              child: Row(
                children: [
                  Icon(Icons.emoji_events_rounded,
                      size: 28, color: Color(0xFFFFC94D)),
                  SizedBox(width: 8),
                  Text('排行榜',
                      style: TextStyle(
                          fontSize: 26,
                          fontWeight: FontWeight.w800,
                          color: Colors.white)),
                ],
              ),
            ),
            if ((_rankItems['周排行榜'] ?? const []).isNotEmpty)
              _RankingRow(
                title: '周排行榜',
                subtitle: 'Bangumi 热门趋势 TOP',
                items: _rankItems['周排行榜']!,
              ),
            if ((_rankItems['月排行榜'] ?? const []).isNotEmpty)
              _RankingRow(
                title: '月排行榜',
                subtitle: '近 30 天开播热度 TOP',
                items: _rankItems['月排行榜']!,
              ),
            if ((_rankItems['国漫排行榜'] ?? const []).isNotEmpty)
              _RankingRow(
                title: '国漫排行榜',
                subtitle: '国漫 Bangumi 排名 TOP',
                items: _rankItems['国漫排行榜']!,
              ),
            if (_loading && _rankItems.isEmpty)
              const Padding(
                padding: EdgeInsets.all(48),
                child: Center(child: CircularProgressIndicator()),
              ),
            if (!_loading && _rankItems.isEmpty)
              const Padding(
                padding: EdgeInsets.all(48),
                child: Center(
                  child: Text('排行榜加载失败，下拉或稍后再试',
                      style: TextStyle(color: Colors.white60)),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 排行榜一行横排（星影榜单卡式）：标题+副标题，下面横排带名次的榜单卡，
/// 前三名金/银/铜描边 + 大名次数字，点卡进详情。
class _RankingRow extends StatelessWidget {
  const _RankingRow(
      {required this.title, required this.subtitle, required this.items});
  final String title;
  final String subtitle;
  final List<BangumiItem> items;

  static const _medalColors = [
    Color(0xFFFFC94D),
    Color(0xFFCFD8DC),
    Color(0xFFFF8A65),
  ];

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(top: 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                const Icon(Icons.emoji_events_rounded,
                    size: 24, color: Color(0xFFFFC94D)),
                const SizedBox(width: 6),
                Text(title,
                    style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        color: Colors.white)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          fontSize: 12, color: Colors.white54)),
                ),
              ],
            ),
          ),
          SizedBox(
            height: 372,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              itemCount: items.length,
              separatorBuilder: (_, __) => const SizedBox(width: 12),
              itemBuilder: (context, i) => SizedBox(
                width: 178,
                child: _RankingCard(item: items[i], rankIndex: i),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RankingCard extends StatelessWidget {
  const _RankingCard({required this.item, required this.rankIndex});
  final BangumiItem item;
  final int rankIndex;

  @override
  Widget build(BuildContext context) {
    final title = item.nameCn.isNotEmpty ? item.nameCn : item.name;
    final medal = rankIndex < 3
        ? _RankingRow._medalColors[rankIndex]
        : Colors.white24;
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
                  child: Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(
                          color: medal,
                          width: rankIndex < 3 ? 2.5 : 1),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(16),
                      child: LayoutBuilder(
                        builder: (context, constraints) => NetworkImgLayer(
                          src: item.images['large'] ?? '',
                          width: constraints.maxWidth,
                          height: constraints.maxHeight,
                        ),
                      ),
                    ),
                  ),
                ),
                // 大名次数字压海报左下
                Positioned(
                  left: 6,
                  bottom: 2,
                  child: Text(
                    '${rankIndex + 1}',
                    style: TextStyle(
                      fontSize: rankIndex < 3 ? 44 : 34,
                      height: 1,
                      fontWeight: FontWeight.w900,
                      fontStyle: FontStyle.italic,
                      color: rankIndex < 3 ? medal : Colors.white,
                      shadows: const [
                        Shadow(
                            color: Color(0xCC000000),
                            blurRadius: 8,
                            offset: Offset(0, 2)),
                      ],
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
                      child: Text('★ ${item.ratingScore.toStringAsFixed(1)}',
                          style: const TextStyle(
                              color: Color(0xFFFFC94D),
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
            item.rank > 0 ? 'Bangumi TOP ${item.rank}' : item.airDate,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 12, color: Colors.white60),
          ),
        ],
      ),
    );
  }
}

