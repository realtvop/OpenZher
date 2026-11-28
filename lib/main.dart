import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_3_expressive/material_3_expressive.dart';
import 'package:material_ui/material_ui.dart';

import 'data/repositories/access_repository.dart';
import 'data/repositories/auth_repository.dart';
import 'data/services/api_client.dart';
import 'data/services/app_info_service.dart';
import 'data/services/app_update_service.dart';
import 'data/services/ble_door_service.dart';
import 'data/services/cloud_sync_client.dart';
import 'data/services/device_info_service.dart';
import 'data/services/local_storage_service.dart';
import 'data/services/location_service.dart';
import 'domain/models/user_session.dart';
import 'ui/core/theme/expressive_theme.dart';
import 'ui/features/auth/view_models/login_view_model.dart';
import 'ui/features/auth/views/login_screen.dart';
import 'ui/features/home/view_models/home_view_model.dart';
import 'ui/features/home/views/home_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Both calls use platform channels, so start them together rather than
  // adding their latency serially before the first useful screen.
  final storageFuture = LocalStorageService.create();
  final deviceInfoFuture = DeviceInfoService.load();
  final appInfoFuture = AppInfoService.load();
  final storage = await storageFuture;
  final deviceInfo = await deviceInfoFuture;
  final appVersion = await appInfoFuture;
  final apiClient = ZhuzherApiClient(
    storage: storage,
    deviceInfo: deviceInfo,
  );
  final authRepository = AuthRepository(
    apiClient: apiClient,
    storage: storage,
    cloudSyncClient: CloudSyncClient(),
  );
  final accessRepository = AccessRepository(
    apiClient: apiClient,
    storage: storage,
    bleService: BleDoorService(),
  );
  final updateService = AppUpdateService(
    storage: storage,
    currentVersion: appVersion,
  );

  runApp(
    ZhuzherApp(
      storage: storage,
      authRepository: authRepository,
      accessRepository: accessRepository,
      updateService: updateService,
      initialSession: authRepository.restoreCachedSession(),
    ),
  );
}

class ZhuzherApp extends StatefulWidget {
  final LocalStorageService storage;
  final AuthRepository authRepository;
  final AccessRepository accessRepository;
  final AppUpdateService? updateService;
  final UserSession? initialSession;

  const ZhuzherApp({
    super.key,
    required this.storage,
    required this.authRepository,
    required this.accessRepository,
    this.updateService,
    this.initialSession,
  });

  @override
  State<ZhuzherApp> createState() => _ZhuzherAppState();
}

class _ZhuzherAppState extends State<ZhuzherApp> {
  UserSession? _session;
  LoginViewModel? _loginViewModel;
  HomeViewModel? _homeViewModel;
  late bool _isRestoringSession;

  @override
  void initState() {
    super.initState();
    final cachedSession = widget.initialSession;
    _isRestoringSession = cachedSession?.isExpired == true;
    if (_isRestoringSession) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_restoreExpiredSession());
      });
      return;
    }

    _session = cachedSession;
    _rebuildViewModels();
    if (_session != null &&
        (widget.authRepository.isCloudSyncMode || _session!.shouldRefresh)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_syncOrRefreshAfterFirstFrame());
      });
    }
  }

  Future<void> _restoreExpiredSession() async {
    UserSession? session;
    try {
      session = await widget.authRepository.refreshSessionIfNeeded();
    } catch (_) {
      // Fall back to login if session restoration fails.
    }
    if (!mounted) return;
    setState(() {
      _isRestoringSession = false;
      _session = session?.isExpired == false ? session : null;
      _rebuildViewModels();
    });
  }

  Future<void> _syncOrRefreshAfterFirstFrame() async {
    final home = _homeViewModel;
    // Cloud refresh first pulls the Worker snapshot, even for fresh tokens.
    final refreshed = await widget.authRepository.refreshSessionIfNeeded();
    if (!mounted || !identical(home, _homeViewModel)) return;

    if (refreshed == null) {
      if (_session != null) {
        widget.accessRepository.clearCachedState();
        _handleLoggedOut();
      }
      return;
    }
    if (_session?.userId != refreshed.userId) {
      widget.accessRepository.clearCachedState();
      _handleLoginSuccess(refreshed);
      return;
    }
    setState(() => _session = refreshed);
  }

  void _rebuildViewModels() {
    _loginViewModel?.dispose();
    _homeViewModel?.dispose();

    if (_session == null) {
      _loginViewModel = LoginViewModel(authRepository: widget.authRepository);
      _homeViewModel = null;
    } else {
      _loginViewModel = null;
      _homeViewModel = HomeViewModel(
        accessRepository: widget.accessRepository,
        authRepository: widget.authRepository,
        locationProvider: GeolocatorLocationService(),
        updateService: widget.updateService,
      );
    }
  }

  void _handleLoginSuccess(UserSession session) {
    setState(() {
      _session = session;
      _rebuildViewModels();
    });
  }

  void _handleLoggedOut() {
    setState(() {
      _session = null;
      _rebuildViewModels();
    });
  }

  @override
  void dispose() {
    _loginViewModel?.dispose();
    _homeViewModel?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return M3EMaterialApp(
      title: '开这儿',
      debugShowCheckedModeBanner: false,
      data: ExpressiveTheme.lightData(),
      autoTheming: true,
      dynamicColoring: true,
      drawUnderSystemBars: true,
      appBuilder: (context, child) {
        final theme = Theme.of(context);
        final content = child ?? const SizedBox.shrink();
        if (theme.platform != TargetPlatform.iOS) return content;

        // iOS expects the background brightness, not the icon brightness.
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle(statusBarBrightness: theme.brightness),
          child: content,
        );
      },
      home: AnimatedSwitcher(
        duration: const Duration(milliseconds: 280),
        child: _isRestoringSession
            ? const Scaffold(
                key: ValueKey('restoring_session'),
                body: Center(child: Text('正在恢复会话…')),
              )
            : _session == null
            ? LoginScreen(
                key: const ValueKey('login_screen'),
                viewModel: _loginViewModel!,
                initialPhone: widget.storage.getUserMobile(),
                onLoginSuccess: _handleLoginSuccess,
              )
            : HomeScreen(
                key: ValueKey(('home_screen', _session!.userId)),
                viewModel: _homeViewModel!,
                onLoggedOut: _handleLoggedOut,
              ),
      ),
    );
  }
}
