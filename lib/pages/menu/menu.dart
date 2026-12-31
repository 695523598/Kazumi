import 'dart:ui';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart' show ScrollDirection;
import 'package:flutter_modular/flutter_modular.dart';
import 'package:flutter/services.dart';
import 'package:kazumi/bean/dialog/dialog_helper.dart';
import 'package:kazumi/bean/widget/embedded_native_control_area.dart';
import 'package:kazumi/navigation.dart';
import 'package:kazumi/pages/menu/route_visibility.dart';
import 'package:kazumi/pages/router.dart';

class ScaffoldMenu extends StatefulWidget {
  const ScaffoldMenu({super.key, required this.location});

  final String location;

  @override
  State<ScaffoldMenu> createState() => _ScaffoldMenu();
}

class _ScaffoldMenu extends State<ScaffoldMenu> with RouteAware {
  final _outletKey = GlobalKey<RouterOutletState>();
  late int _selectedIndex = menu.indexForPath(widget.location);
  DateTime? _lastExitPromptAt;

  /// The shell sits at the bottom of the root stack and stays mounted while
  /// other pages cover it, so it publishes that state for its subtree.
  bool _isCovered = false;

  /// 星影式底部导航：上滑隐藏、下滑出现。
  bool _navVisible = true;

  bool _handleScroll(ScrollNotification notification) {
    if (notification is UserScrollNotification) {
      final visible = notification.direction != ScrollDirection.reverse;
      if (visible != _navVisible && mounted) {
        setState(() => _navVisible = visible);
      }
    }
    return false;
  }

  @override
  void didUpdateWidget(covariant ScaffoldMenu oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.location != widget.location) {
      _selectedIndex = menu.indexForPath(widget.location);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route is PageRoute<void>) {
      rootRouteObserver.subscribe(this, route);
    }
  }

  @override
  void dispose() {
    rootRouteObserver.unsubscribe(this);
    super.dispose();
  }

  @override
  void didPushNext() => _setCovered(true);

  @override
  void didPopNext() => _setCovered(false);

  void _setCovered(bool value) {
    if (!mounted || _isCovered == value) {
      return;
    }
    setState(() => _isCovered = value);
  }

  void _selectDestination(int index) {
    _lastExitPromptAt = null;
    // 点「我的」直接进设置
    if (index == 3) {
      context.pushNamed('/settings/');
      return;
    }
    if (index == _selectedIndex) {
      return;
    }
    final outlet = _outletKey.currentState;
    if (outlet == null) return;
    outlet.navigate('/tab${menu.getPath(index)}/');
    setState(() => _selectedIndex = index);
  }

  void _handleSystemBack(BuildContext context) {
    if (_outletKey.currentState?.maybePop() ?? false) {
      _lastExitPromptAt = null;
      return;
    }

    if (_selectedIndex != 0) {
      _selectDestination(0);
      return;
    }

    final now = DateTime.now();
    final lastPromptAt = _lastExitPromptAt;
    if (lastPromptAt == null ||
        now.difference(lastPromptAt) > const Duration(seconds: 2)) {
      _lastExitPromptAt = now;
      KazumiDialog.showToast(message: '再按一次退出应用', context: context);
      return;
    }

    _lastExitPromptAt = null;
    SystemNavigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    return RouteVisibility(
      isCovered: _isCovered,
      child: PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) {
            _handleSystemBack(context);
          }
        },
        child: OrientationBuilder(
          builder: (context, orientation) {
            return orientation == Orientation.portrait
                ? _bottomMenu(context, _selectedIndex)
                : _sideMenu(context, _selectedIndex);
          },
        ),
      ),
    );
  }

  Widget _outlet(BuildContext context, {BorderRadius? borderRadius}) {
    Widget child = NotificationListener<ScrollNotification>(
      onNotification: _handleScroll,
      child: NotificationListener<NavigationNotification>(
        // A non-poppable outlet must not override the shell's PopScope state.
        onNotification: (notification) => !notification.canHandlePop,
        child: RouterOutlet(key: _outletKey),
      ),
    );
    if (borderRadius != null) {
      final scrolledColor = Theme.of(context).colorScheme.surfaceContainer;
      child = AppBarTheme(
        data: AppBarTheme.of(context).copyWith(
          shape: const _PaneAppBarShape(),
          // At rest the shape must not cover content below the bar.
          backgroundColor: WidgetStateColor.resolveWith(
            (states) => states.contains(WidgetState.scrolledUnder)
                ? scrolledColor
                : Colors.transparent,
          ),
        ),
        child: ClipRRect(borderRadius: borderRadius, child: child),
      );
    }
    return child;
  }

  Widget _bottomMenu(BuildContext context, int selectedIndex) {
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final glass = (dark ? const Color(0xFF1C1C1E) : Colors.white)
        .withValues(alpha: 0.72);
    final borderColor =
        dark ? const Color(0xFF38383A) : const Color(0xFFD1D1D6);
    const items = <(IconData, IconData, String)>[
      (CupertinoIcons.house, CupertinoIcons.house_fill, '推荐'),
      (Icons.emoji_events_outlined, Icons.emoji_events, '排行榜'),
      (CupertinoIcons.heart, CupertinoIcons.heart_fill, '追番'),
      (CupertinoIcons.person, CupertinoIcons.person_fill, '我的'),
    ];
    Widget glassBox({required Widget child, required double radius}) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(radius),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: glass,
              borderRadius: BorderRadius.circular(radius),
              border: Border.all(color: borderColor, width: 0.5),
            ),
            child: child,
          ),
        ),
      );
    }

    return Scaffold(
      extendBody: true,
      body: _outlet(context),
      bottomNavigationBar: AnimatedSlide(
        offset: _navVisible ? Offset.zero : const Offset(0, 1.6),
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOut,
        child: AnimatedOpacity(
          opacity: _navVisible ? 1 : 0,
          duration: const Duration(milliseconds: 200),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
              child: Row(
                children: [
                  // 星影式主导航胶囊：四格，选中项主色胶囊高亮
                  Expanded(
                    child: glassBox(
                      radius: 28,
                      child: SizedBox(
                        height: 64,
                        child: Row(
                          children: [
                            for (var i = 0; i < items.length; i++)
                              Expanded(
                                child: InkWell(
                                  borderRadius: BorderRadius.circular(28),
                                  onTap: () => _selectDestination(i),
                                  child: AnimatedContainer(
                                    duration:
                                        const Duration(milliseconds: 220),
                                    margin: const EdgeInsets.all(6),
                                    decoration: BoxDecoration(
                                      color: i == selectedIndex
                                          ? theme.colorScheme.primary
                                              .withValues(alpha: 0.16)
                                          : Colors.transparent,
                                      borderRadius: BorderRadius.circular(22),
                                    ),
                                    child: Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Icon(
                                          i == selectedIndex
                                              ? items[i].$2
                                              : items[i].$1,
                                          size: 22,
                                          color: i == selectedIndex
                                              ? theme.colorScheme.primary
                                              : theme
                                                  .colorScheme.onSurfaceVariant,
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          items[i].$3,
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontWeight: i == selectedIndex
                                                ? FontWeight.w600
                                                : FontWeight.normal,
                                            color: i == selectedIndex
                                                ? theme.colorScheme.primary
                                                : theme.colorScheme
                                                    .onSurfaceVariant,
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
                  ),
                  const SizedBox(width: 10),
                  // 星影式右侧独立圆形搜索钮
                  glassBox(
                    radius: 32,
                    child: SizedBox(
                      width: 64,
                      height: 64,
                      child: IconButton(
                        tooltip: '搜索',
                        onPressed: () => context.pushNamed('/search/'),
                        icon: Icon(
                          CupertinoIcons.search,
                          size: 24,
                          color: theme.colorScheme.onSurface,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _sideMenu(BuildContext context, int selectedIndex) {
    const borderRadius = BorderRadius.only(
      topLeft: _PaneAppBarShape.radius,
      bottomLeft: _PaneAppBarShape.radius,
    );
    return Scaffold(
      backgroundColor: Theme.of(context).colorScheme.surfaceContainer,
      body: Row(
        children: [
          EmbeddedNativeControlArea(
            child: NavigationRail(
              backgroundColor: Theme.of(context).colorScheme.surfaceContainer,
              groupAlignment: 1,
              leading: FloatingActionButton(
                elevation: 0,
                heroTag: null,
                onPressed: () => context.pushNamed('/search/'),
                child: const Icon(Icons.search),
              ),
              labelType: NavigationRailLabelType.selected,
              destinations: const <NavigationRailDestination>[
                NavigationRailDestination(
                  selectedIcon: Icon(Icons.home),
                  icon: Icon(Icons.home_outlined),
                  label: Text('推荐'),
                ),
                NavigationRailDestination(
                  selectedIcon: Icon(Icons.emoji_events),
                  icon: Icon(Icons.emoji_events_outlined),
                  label: Text('排行榜'),
                ),
                NavigationRailDestination(
                  selectedIcon: Icon(Icons.favorite),
                  icon: Icon(Icons.favorite_border),
                  label: Text('追番'),
                ),
                NavigationRailDestination(
                  selectedIcon: Icon(Icons.settings),
                  icon: Icon(Icons.settings_outlined),
                  label: Text('我的'),
                ),
              ],
              selectedIndex: selectedIndex,
              onDestinationSelected: _selectDestination,
            ),
          ),
          Expanded(child: _outlet(context, borderRadius: borderRadius)),
        ],
      ),
    );
  }
}

/// Keeps the pane corner rounded below an app bar that matches the rail.
class _PaneAppBarShape extends ShapeBorder {
  const _PaneAppBarShape();

  static const radius = Radius.circular(16);

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.zero;

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) => Path()
    ..moveTo(rect.left, rect.top)
    ..lineTo(rect.right, rect.top)
    ..lineTo(rect.right, rect.bottom)
    ..lineTo(rect.left + radius.x, rect.bottom)
    ..arcToPoint(
      Offset(rect.left, rect.bottom + radius.y),
      radius: radius,
      clockwise: false,
    )
    ..close();

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      getOuterPath(rect);

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {}

  @override
  ShapeBorder scale(double t) => this;
}
