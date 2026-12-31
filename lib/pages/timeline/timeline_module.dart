import 'package:flutter_modular/flutter_modular.dart';
import 'package:kazumi/pages/timeline/ranking_page.dart';

/// 原时间表位置改排行榜页（内部路由名保留，避免旧启动页设置失效）。
final timelineModule = createModule(
  path: '/timeline',
  register: (c) {
    c.route(
      '/',
      transition: TransitionType.none,
      child: (context, state) => const RankingPage(),
    );
  },
);
