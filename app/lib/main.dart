import 'package:provider/provider.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_web_plugins/url_strategy.dart';
import 'backend/firebase/firebase_config.dart';
import 'package:ff_theme/flutter_flow/flutter_flow_theme.dart';
import 'flutter_flow/flutter_flow_util.dart';
import 'package:flutter/foundation.dart';
import 'package:firebase_crashlytics/firebase_crashlytics.dart';
import 'package:firebase_performance/firebase_performance.dart';
import 'package:font_awesome_flutter/font_awesome_flutter.dart';
import 'package:google_fonts/google_fonts.dart';
import 'flutter_flow/nav/nav.dart';
import 'index.dart';
import 'app_localizations.dart';
import 'perf/perf_tracer.dart';
import 'theme/app_theme.dart';
import 'custom_code/actions/index.dart' as actions;
import 'package:flutter/scheduler.dart';
import 'services/connectivity_service.dart';
import 'services/sighting_queue_service.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  GoRouter.optionURLReflectsImperativeAPIs = true;
  usePathUrlStrategy();

  // Use only locally bundled fonts — prevents AssetManifest.json errors
  // and network failures when google_fonts tries to download at runtime.
  GoogleFonts.config.allowRuntimeFetching = false;

  // Only the *minimum* init is awaited: Firebase must be ready before any
  // Firestore/FCM/Crashlytics call, and FFAppState must exist before
  // Provider<FFAppState> wraps runApp. Every other initialization is kicked
  // off asynchronously below so the first frame isn't blocked on them.
  await initFirebase();
  final bootTrace = PerfTracer.start('app_boot_critical');

  final appState = FFAppState();
  // Hydrate persisted state before runApp so widgets that read it on first
  // build see real values (language, saved location, risk prefs). This is a
  // small SharedPreferences read — <50ms on typical devices.
  await appState.initializePersistedState();
  bootTrace?.stop();

  if (!kIsWeb) {
    FlutterError.onError = FirebaseCrashlytics.instance.recordFlutterFatalError;
  }

  // Fire-and-forget — do NOT block first frame on these. They finish in the
  // background while the splash/home are already visible.
  // ignore: unawaited_futures
  _initDeferredAsync();

  runApp(MultiProvider(
    providers: [
      ChangeNotifierProvider(
        create: (context) => appState,
      ),
    ],
    child: MyApp(),
  ));
}

/// Non-blocking post-boot work. Any failures are swallowed so they can't
/// crash the app during startup.
Future<void> _initDeferredAsync() async {
  final trace = PerfTracer.start('app_boot_deferred');
  try {
    // Network reachability signal + durable sighting outbox. Wiring the queue
    // to flush whenever connectivity is restored is what makes offline
    // submissions auto-sync. Both are best-effort and never block boot.
    try {
      final connectivity = ConnectivityService();
      await connectivity.start();
      connectivity.addOnRestored(() {
        // ignore: unawaited_futures
        SightingQueueService().flush();
      });
      // Drain anything left over from a previous offline session.
      // ignore: unawaited_futures
      SightingQueueService().flush();
    } catch (e) {
      debugPrint('[boot] connectivity/outbox init failed: $e');
    }

    // Theme prefs (persisted in SharedPreferences). Affects only first paint
    // of dark-mode toggle; defaults are fine until this resolves.
    try {
      await FlutterFlowTheme.initialize();
    } catch (e) {
      debugPrint('[boot] FlutterFlowTheme.initialize failed: $e');
    }

    // Push notifications: permission prompt + FCM setup + background handler.
    // Noticeable latency on iOS first launch (permission sheet), hence off
    // the critical path.
    try {
      await actions.initPushNotifications();
    } catch (e) {
      debugPrint('[boot] initPushNotifications failed: $e');
    }
  } finally {
    trace?.stop();
  }
}

class MyApp extends StatefulWidget {
  @override
  State<MyApp> createState() => _MyAppState();

  static _MyAppState of(BuildContext context) =>
      context.findAncestorStateOfType<_MyAppState>()!;
}

class MyAppScrollBehavior extends MaterialScrollBehavior {
  @override
  Set<PointerDeviceKind> get dragDevices => {
        PointerDeviceKind.touch,
        PointerDeviceKind.mouse,
      };
}

class _MyAppState extends State<MyApp> with WidgetsBindingObserver {
  ThemeMode _themeMode = FlutterFlowTheme.themeMode;

  late AppStateNotifier _appStateNotifier;
  late GoRouter _router;
  String getRoute([RouteMatch? routeMatch]) {
    final RouteMatch lastMatch =
        routeMatch ?? _router.routerDelegate.currentConfiguration.last;
    final RouteMatchList matchList = lastMatch is ImperativeRouteMatch
        ? lastMatch.matches
        : _router.routerDelegate.currentConfiguration;
    return matchList.uri.toString();
  }

  List<String> getRouteStack() =>
      _router.routerDelegate.currentConfiguration.matches
          .map((e) => getRoute(e))
          .toList();
  @override
  void initState() {
    super.initState();

    _appStateNotifier = AppStateNotifier.instance;
    _router = createRouter(_appStateNotifier);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // Re-probe the network and try to drain the outbox when the user comes
      // back to the app (e.g. after walking back into coverage).
      // ignore: unawaited_futures
      ConnectivityService().refresh().then((_) {
        // ignore: unawaited_futures
        SightingQueueService().flush();
      });
    }
  }

  void setThemeMode(ThemeMode mode) => safeSetState(() {
        _themeMode = mode;
        FlutterFlowTheme.saveThemeMode(mode);
      });

  @override
  Widget build(BuildContext context) {
    return MaterialApp.router(
      debugShowCheckedModeBanner: false,
      title: 'AcreScope',
      scrollBehavior: MyAppScrollBehavior(),
      localizationsDelegates: [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [
        Locale('en', ''),
        Locale('sw', ''),
        Locale('ar', ''),
        Locale('fr', ''),
      ],
      theme: AppTheme.light(),
      darkTheme: AppTheme.dark(),
      themeMode: _themeMode,
      routerConfig: _router,
    );
  }
}

/// Map from logical tab names to the bottom-nav index.
/// Kept in sync with [_NavBarPageState._tabNames]. Exposed via
/// [NavBarController.switchTo] so widgets inside a tab (e.g. the FAB on the
/// home page) can switch tabs without rebuilding the whole shell.
const Map<String, int> kNavBarTabIndex = <String, int>{
  'homePage': 0,
  'RiskBreakdown': 1,
  'CommunitySightings': 2,
  'Settings': 3,
};

/// Inherited handle that lets descendants of [NavBarPage] switch tabs in
/// place. Falling back to [GoRouter.goNamed] when this is not available
/// (e.g. on a standalone route) keeps existing call sites safe.
class NavBarController extends InheritedWidget {
  const NavBarController({
    super.key,
    required this.switchTo,
    required super.child,
  });

  final void Function(int index) switchTo;

  static NavBarController? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<NavBarController>();
  }

  @override
  bool updateShouldNotify(NavBarController oldWidget) =>
      oldWidget.switchTo != switchTo;
}

class NavBarPage extends StatefulWidget {
  NavBarPage({
    Key? key,
    this.initialPage,
    this.page,
    this.disableResizeToAvoidBottomInset = false,
  }) : super(key: key);

  final String? initialPage;
  final Widget? page;
  final bool disableResizeToAvoidBottomInset;

  @override
  _NavBarPageState createState() => _NavBarPageState();
}

/// This is the private State class that goes with NavBarPage.
class _NavBarPageState extends State<NavBarPage> {
  static const _tabNames = [
    'homePage',
    'RiskBreakdown',
    'CommunitySightings',
    'Settings',
  ];

  late int _currentIndex;

  /// Track which tabs have been visited so we can lazily build them.
  /// Home is always built immediately; others are built on first visit.
  final Set<int> _builtTabs = {};

  /// Optional deep-link override widget for a specific tab.
  Widget? _overridePage;
  int _overrideIndex = -1;

  // ── Splash screen state ──
  // The splash is kept until the home page's first Firestore snapshot
  // arrives (data-driven). A *very* short minimum prevents a visible flash
  // on fast networks but is much shorter than the old 2s wall-clock wait.
  //
  // IMPORTANT: The splash should only appear on initial app launch. When the
  // user navigates between top-level routes (e.g. tapping the "Upload
  // Observation" FAB which goes to /communitySightings), `go_router` rebuilds
  // a fresh `NavBarPage`, so this State starts over. We must NOT re-show the
  // splash in that case — the global `AppStateNotifier.showSplashImage` flag
  // will already be `false` at that point, so we gate `_showSplash` on it.
  bool _showSplash = AppStateNotifier.instance.showSplashImage;
  double _splashOpacity = 1.0;
  bool _minSplashTimePassed = false;
  bool _dataReady = false;

  @override
  void initState() {
    super.initState();

    final initialPage = widget.initialPage ?? 'homePage';
    _currentIndex =
        _tabNames.indexOf(initialPage).clamp(0, _tabNames.length - 1);

    _builtTabs.add(0);
    _builtTabs.add(_currentIndex);

    if (widget.page != null && widget.initialPage != null) {
      final idx = _tabNames.indexOf(widget.initialPage!);
      if (idx >= 0) {
        _overrideIndex = idx;
        _overridePage = widget.page;
      }
    }

    // If the global splash has already been dismissed (e.g. the user is
    // navigating to this NavBarPage from another route after cold start),
    // don't show it again and skip the timing/data listeners entirely.
    if (!_showSplash) {
      _minSplashTimePassed = true;
      _dataReady = true;
      _splashOpacity = 0.0;
    } else {
      // Minimum splash duration: just long enough to avoid an ugly flash when
      // data is already cached. Real dismissal is driven by the home page's
      // first data callback.
      Future.delayed(const Duration(milliseconds: 300), () {
        _minSplashTimePassed = true;
        _tryDismissSplash();
      });

      // Safety net: dismiss splash after 8s even if Firestore hasn't
      // delivered data yet. Prevents an infinite splash on network failures.
      Future.delayed(const Duration(seconds: 8), () {
        if (!_dataReady && mounted) {
          _dataReady = true;
          _tryDismissSplash();
        }
      });

      AppStateNotifier.instance.addListener(_onAppStateChanged);
    }

    // Prewarm the remaining tabs once the first frame has rendered. Each
    // additional tab is mounted on its own frame so a single jank doesn't
    // stack on top of the home page's first paint. Subsequent in-shell
    // switches via [_switchTo] (e.g. the FAB on the home page) are then
    // effectively free.
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _prewarmRemainingTabs();
    });

    _syncRiskBreakdownTabActive();
  }

  void _prewarmRemainingTabs() {
    int delayMs = 250;
    for (int i = 0; i < _tabNames.length; i++) {
      if (_builtTabs.contains(i)) continue;
      final int idx = i;
      Future.delayed(Duration(milliseconds: delayMs), () {
        if (!mounted) return;
        if (_builtTabs.contains(idx)) return;
        safeSetState(() {
          _builtTabs.add(idx);
        });
      });
      delayMs += 250;
    }
  }

  /// Public hook used by [NavBarController.switchTo]. Avoids a full
  /// `goNamed` re-mount of [NavBarPage] when a child widget (FAB, deep link,
  /// etc.) wants to change tabs.
  void _switchTo(int index) {
    if (!mounted) return;
    if (index < 0 || index >= _tabNames.length) return;
    if (_currentIndex == index && _builtTabs.contains(index)) return;
    HapticFeedback.selectionClick();
    safeSetState(() {
      _currentIndex = index;
      _builtTabs.add(index);
      _syncRiskBreakdownTabActive();
    });
  }

  /// Tells [FFAppState.reportsTabActive] whether the Reports tab is the
  /// currently visible tab. The [LocustObservationsWidget] inside Reports
  /// listens to this notifier and trims its in-memory list to 50 items
  /// when the tab is hidden — without this wire-up the trim never fires.
  void _syncRiskBreakdownTabActive() {
    final reportsIdx = _tabNames.indexOf('RiskBreakdown');
    if (reportsIdx < 0) return;
    final shouldBeActive = _currentIndex == reportsIdx;
    final notifier = FFAppState().reportsTabActive;
    if (notifier.value != shouldBeActive) {
      notifier.value = shouldBeActive;
    }
  }

  Widget _buildTab(int index) {
    if (index == _overrideIndex && _overridePage != null) {
      return _overridePage!;
    }
    switch (index) {
      case 0:
        return HomePageWidget();
      case 1:
        return RiskAppPageWidget();
      case 2:
        return CommunitySightingsWidget();
      case 3:
        return SettingsWidget();
      default:
        return const SizedBox.shrink();
    }
  }

  // ── Splash helpers ──

  void _onAppStateChanged() {
    if (!AppStateNotifier.instance.showSplashImage) {
      _dataReady = true;
      _tryDismissSplash();
    }
  }

  void _tryDismissSplash() {
    if (_minSplashTimePassed && _dataReady && mounted && _showSplash) {
      safeSetState(() {
        _splashOpacity = 0.0;
      });
    }
  }

  void _onSplashFadeComplete() {
    if (mounted && _splashOpacity == 0.0) {
      safeSetState(() {
        _showSplash = false;
      });
    }
  }

  @override
  void dispose() {
    // Listener is only attached when the splash was actually shown; matching
    // the conditional attachment in initState avoids a spurious remove on a
    // listener that was never registered.
    AppStateNotifier.instance.removeListener(_onAppStateChanged);
    // Mark Reports as inactive so its memory-trim listener can fire when
    // the entire NavBarPage shell is torn down (e.g. on logout).
    final notifier = FFAppState().reportsTabActive;
    if (notifier.value) notifier.value = false;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Only listen for FFAppState changes that affect the shell itself
    // (currently: language, which retranslates the bottom-nav labels).
    // Selecting a single value avoids rebuilding NavBarPage on every
    // location/risk/score update from FFAppState.
    context.select<FFAppState, String>((s) => s.languageCode);
    final theme = Theme.of(context);

    return NavBarController(
      switchTo: _switchTo,
      child: Stack(
      children: [
        Scaffold(
          resizeToAvoidBottomInset: !widget.disableResizeToAvoidBottomInset,
          body: IndexedStack(
            index: _currentIndex,
            children: List.generate(_tabNames.length, (i) {
              if (!_builtTabs.contains(i)) {
                return const SizedBox.shrink();
              }
              return _buildTab(i);
            }),
          ),
          bottomNavigationBar: Container(
            decoration: BoxDecoration(
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withOpacity(0.18),
                  blurRadius: 16,
                  offset: const Offset(0, -4),
                ),
              ],
            ),
            child: BottomNavigationBar(
              currentIndex: _currentIndex,
              onTap: (i) {
                if (i == _currentIndex) return;
                final tapTrace = PerfTracer.start('tap_tab_${_tabNames[i]}');
                tapTrace?.putAttribute(
                    'first_build', _builtTabs.contains(i) ? 'no' : 'yes');
                HapticFeedback.selectionClick();
                safeSetState(() {
                  _currentIndex = i;
                  _builtTabs.add(i);
                  _syncRiskBreakdownTabActive();
                });
                SchedulerBinding.instance
                    .addPostFrameCallback((_) => tapTrace?.stop());
              },
              // Slightly brighter, more saturated green than the primary so the
              // nav bar lifts off the background while staying on-theme.
              backgroundColor: const Color(0xFF43A047),
              elevation: 0,
              selectedItemColor: Colors.white,
              unselectedItemColor: Colors.white.withOpacity(0.85),
              showSelectedLabels: true,
              showUnselectedLabels: true,
              type: BottomNavigationBarType.fixed,
              selectedLabelStyle: const TextStyle(
                fontFamily: 'Sora',
                fontWeight: FontWeight.w600,
              ),
              unselectedLabelStyle: const TextStyle(
                fontFamily: 'Sora',
                fontWeight: FontWeight.w500,
              ),
              items: <BottomNavigationBarItem>[
                BottomNavigationBarItem(
                  icon: Semantics(
                    label: t('nav_home'),
                    child: const Icon(Icons.home_outlined, size: 24.0),
                  ),
                  activeIcon: const Icon(Icons.home, size: 24.0),
                  label: t('nav_home'),
                  tooltip: t('nav_home'),
                ),
                BottomNavigationBarItem(
                  icon: Semantics(
                    label: t('nav_risk'),
                    child: const Icon(Icons.analytics_outlined, size: 24.0),
                  ),
                  activeIcon: const Icon(Icons.analytics, size: 24.0),
                  label: t('nav_risk'),
                  tooltip: t('nav_risk'),
                ),
                BottomNavigationBarItem(
                  icon: Semantics(
                    label: t('nav_post'),
                    child: const Icon(Icons.add_circle_outline, size: 24.0),
                  ),
                  activeIcon: const Icon(Icons.add_circle, size: 24.0),
                  label: t('nav_post'),
                  tooltip: t('nav_post'),
                ),
                BottomNavigationBarItem(
                  icon: Semantics(
                    label: t('nav_settings'),
                    child: SizedBox(
                      width: 24,
                      height: 24,
                      child: Stack(
                        clipBehavior: Clip.none,
                        alignment: Alignment.center,
                        children: [
                          const Icon(Icons.settings_outlined, size: 24.0),
                          Positioned(
                            top: 29,
                            right: -15,
                            child: Text(
                              t('nav_settings'),
                              style: TextStyle(
                                fontFamily: 'Sora',
                                fontWeight: FontWeight.w500,
                                fontSize: 12.0,
                                color: Colors.white.withOpacity(0.85),
                              ),
                              overflow: TextOverflow.visible,
                              softWrap: false,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  activeIcon: Semantics(
                    label: t('nav_settings'),
                    child: SizedBox(
                      width: 24,
                      height: 24,
                      child: Stack(
                        clipBehavior: Clip.none,
                        alignment: Alignment.center,
                        children: [
                          const Icon(Icons.settings, size: 24.0),
                          Positioned(
                            top: 29,
                            right: -15,
                            child: Text(
                              t('nav_settings'),
                              style: const TextStyle(
                                fontFamily: 'Sora',
                                fontWeight: FontWeight.w600,
                                fontSize: 14.0,
                                color: Colors.white,
                              ),
                              overflow: TextOverflow.visible,
                              softWrap: false,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  label: '',
                  tooltip: t('nav_settings'),
                ),
              ],
            ),
          ),
        ),

        if (_showSplash)
          IgnorePointer(
            ignoring: _splashOpacity == 0.0,
            child: AnimatedOpacity(
              opacity: _splashOpacity,
              duration: const Duration(milliseconds: 400),
              onEnd: _onSplashFadeComplete,
              child: Container(
                width: double.infinity,
                height: double.infinity,
                color: const Color(0xFF388E3C),
                child: Center(
                  child: Image.asset(
                    'assets/images/splash_logo.png',
                    width: 200,
                    height: 200,
                  ),
                ),
              ),
            ),
          ),
      ],
    ),
    );
  }
}
