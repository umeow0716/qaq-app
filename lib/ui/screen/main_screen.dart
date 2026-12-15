import 'dart:async';
import 'dart:io';

import 'package:eva_icons_flutter/eva_icons_flutter.dart';
import 'package:flutter/material.dart';
import 'package:qaq_app/src/file/ios_transfers.dart';
import 'package:qaq_app/ui/pages/coursetable/course_table_share_page.dart';
import 'package:qaq_app/debug/log/log.dart';
import 'package:qaq_app/src/connector/ntut_connector.dart';
import 'package:qaq_app/src/notifications/notifications.dart';
import 'package:qaq_app/src/providers/app_provider.dart';
import 'package:qaq_app/src/r.dart';
import 'package:qaq_app/src/sync/course_table_cloud_sync.dart';
import 'package:qaq_app/src/task/ntut/ntut_task.dart';
import 'package:qaq_app/src/task/task.dart';
import 'package:qaq_app/src/util/language_util.dart';
import 'package:qaq_app/ui/other/my_toast.dart';
import 'package:qaq_app/ui/pages/calendar/calendar_page.dart';
import 'package:qaq_app/ui/pages/coursetable/course_table_page.dart';
import 'package:qaq_app/ui/pages/other/other_page.dart';
import 'package:qaq_app/ui/pages/score/score_page.dart';
import 'package:qaq_app/ui/screen/desktop_main_screen.dart';
import 'package:provider/provider.dart';

class MainScreen extends StatefulWidget {
  const MainScreen({super.key});

  @override
  State<StatefulWidget> createState() => _MainScreenState();
}

class _MainScreenState extends State<MainScreen> {
  final _pageController = PageController();
  int _currentIndex = 0;
  int _closeAppCount = 0;
  List<Widget> _pageList = [];

  @override
  void initState() {
    super.initState();
    if (Platform.isIOS) {
      IosTransfers.channel.setMethodCallHandler((call) async {
        if (call.method == 'scheduleAvailable') await _drainSchedules();
        if (call.method == 'progress') {
          final args = call.arguments as Map;
          IosTransfers.update(args['id'], args['name'], args['received'], args['total']);
        }
        if (call.method == 'finished') IosTransfers.remove(call.arguments['id']);
      });
    }
    appInit();
  }

  bool _opening = false;

  Future<void> _drainSchedules() async {
    if (_opening || !mounted || _pageList.isEmpty) return;
    _opening = true;
    try {
      while (mounted) {
        final value = await IosTransfers.channel.invokeMethod<String>('take_schedule');
        if (value == null || !mounted) break;
        if (value == 'qaq://course-table/view') {
          Navigator.of(context).popUntil((route) => route.isFirst);
          if (_pageController.hasClients) _onTap(0);
        } else {
          await Navigator.of(
            context,
          ).push(MaterialPageRoute<void>(builder: (_) => CourseTableSharePage(incoming: value)));
        }
      }
    } finally {
      _opening = false;
    }
  }

  @override
  void dispose() {
    if (Platform.isIOS) IosTransfers.channel.setMethodCallHandler(null);
    _pageController.dispose();
    super.dispose();
  }

  void appInit() async {
    try {
      initNotifications();
    } catch (e, stack) {
      Log.eWithStack(e.toString(), stack);
    }

    // Request login status check and also do the initial login.
    // We will ignore all failed cases of this step, since we should allow offline mode.
    // But some cases (like Wrong Password) will move user to the login screen and wipe data.
    final checkLoginTaskResult = await checkIfLogin();
    if (checkLoginTaskResult == TaskStatus.shouldGiveUp) {
      return;
    }

    if (checkLoginTaskResult == TaskStatus.success) {
      try {
        final portalLocale = LanguageUtil.getLangIndex() == LangEnum.zh ? 'zh_TW' : 'en';
        await NTUTConnector.reloadLocale(portalLocale);
      } catch (error, stackTrace) {
        // Locale synchronization is best-effort. A portal locale endpoint
        // failure must not prevent the app from entering offline mode.
        Log.eWithStack('nPortal locale reload failed: $error', stackTrace);
      }

      // Cross-device course-table sync is best-effort background work. App
      // startup and offline usage must never wait for nPortal cloud storage.
      unawaited(CourseTableCloudSync.instance.syncOnAppOpen(sessionAlreadyAuthenticated: true));
    }

    if (!mounted) return;
    setState(() {
      _pageList = [];
      _pageList.add(const CourseTablePage());
      _pageList.add(const CalendarPage());
      _pageList.add(const ScoreViewerPage());
      _pageList.add(OtherPage(_pageController));
    });
    if (Platform.isIOS) WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(_drainSchedules()));
  }

  Future<TaskStatus> checkIfLogin() {
    final loginTask = NTUTTask('AutoLoginOnMainScreen');
    return loginTask.execute();
  }

  void initNotifications() async {
    await Notifications.instance.init();
  }

  @override
  Widget build(BuildContext context) => Consumer<AppProvider>(
    builder: (context, appProvider, child) {
      if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
        if (_pageList.isEmpty) {
          return Scaffold(
            backgroundColor: Theme.of(context).colorScheme.surface,
            body: const Center(child: CircularProgressIndicator()),
          );
        }
        return const DesktopMainScreen();
      }

      final wide = Platform.isIOS && MediaQuery.sizeOf(context).width >= 768;
      return PopScope<void>(
        canPop: _closeAppCount > 0,
        onPopInvokedWithResult: (didPop, result) {
          if (didPop) {
            _closeAppCount = 0;
            return;
          }
          setState(() {
            _closeAppCount = 1;
          });
          MyToast.show(R.current.closeOnce);
          Future.delayed(const Duration(seconds: 2)).then((_) {
            if (!mounted) return;
            setState(() {
              _closeAppCount = 0;
            });
          });
        },
        child: Scaffold(
          backgroundColor: Theme.of(context).colorScheme.surface,
          body: wide
              ? Row(
                  children: [
                    SafeArea(
                      right: false,
                      child: NavigationRail(
                        selectedIndex: _currentIndex,
                        labelType: NavigationRailLabelType.all,
                        onDestinationSelected: _onTap,
                        destinations: [
                          for (final item in _destinations)
                            NavigationRailDestination(icon: item.icon, label: Text(item.label!)),
                        ],
                      ),
                    ),
                    const VerticalDivider(width: 1),
                    Expanded(child: _buildPageView()),
                  ],
                )
              : _buildPageView(),
          bottomNavigationBar: wide ? null : _buildBottomNavigationBar(),
        ),
      );
    },
  );

  Widget _buildPageView() => PageView(
    controller: _pageController,
    onPageChanged: _onPageChanged,
    physics: const NeverScrollableScrollPhysics(),
    children: _pageList,
  );

  Widget _buildBottomNavigationBar() => BottomNavigationBar(
    currentIndex: _currentIndex,
    type: BottomNavigationBarType.fixed,
    onTap: _onTap,
    items: _destinations,
  );

  List<BottomNavigationBarItem> get _destinations => [
    BottomNavigationBarItem(icon: const Icon(EvaIcons.clockOutline), label: R.current.titleCourse),
    BottomNavigationBarItem(icon: const Icon(EvaIcons.calendarOutline), label: R.current.calendar),
    BottomNavigationBarItem(icon: const Icon(EvaIcons.bookOpenOutline), label: R.current.titleScore),
    BottomNavigationBarItem(icon: const Icon(EvaIcons.menu), label: R.current.titleOther),
  ];

  void _onTap(int index) {
    if (_pageController.hasClients && _pageList.isNotEmpty) _pageController.jumpToPage(index);
  }

  void _onPageChanged(int index) {
    setState(() {
      _currentIndex = index;
    });
  }
}
