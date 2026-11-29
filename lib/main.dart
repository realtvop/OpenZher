import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_3_expressive/material_3_expressive.dart';
import 'package:material_ui/material_ui.dart';

import 'data/repositories/access_repository.dart';
import 'data/repositories/auth_repository.dart';
import 'data/services/api_client.dart';
import 'data/services/app_update_service.dart';
import 'data/services/ble_door_service.dart';
import 'data/services/cloud_sync_client.dart';
import 'data/services/local_storage_service.dart';
import 'data/services/location_service.dart';
import 'data/services/watch_sync_service.dart';
import 'domain/models/user_session.dart';
import 'ui/core/theme/expressive_theme.dart';
import 'ui/core/theme/ios_keyboard_appearance.dart';
import 'ui/features/auth/view_models/login_view_model.dart';
import 'ui/features/auth/views/login_screen.dart';
import 'ui/features/home/view_models/home_view_model.dart';
import 'ui/features/home/views/home_screen.dart';

Future<void> main() async {
  OpenZherWidgetsBinding();
  final storage = await LocalStorageService.create();
  final apiClient = ZhuzherApiClient(storage: storage);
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
  final updateService = AppUpdateService(storage: storage);
  final watchSyncService = WatchSyncService();

  runApp(
    ZhuzherApp(
      storage: storage,
      authRepository: authRepository,
      accessRepository: accessRepository,
      updateService: updateService,
      watchSyncService: watchSyncService,
      initialSession: authRepository.restoreCachedSession(),
    ),
  );
}

class ZhuzherApp extends StatefulWidget {
  final LocalStorageService storage;
  final AuthRepository authRepository;
  final AccessRepository accessRepository;
  final AppUpdateService? updateService;
  final WatchSyncService? watchSyncService;
  final UserSession? initialSession;

  const ZhuzherApp({
    super.key,
    required this.storage,
    required this.authRepository,
    required this.accessRepository,
    this.updateService,
    this.watchSyncService,
    this.initialSession,
  });

  @override
  State<ZhuzherApp> createState() => _ZhuzherAppState();
}

class _ZhuzherAppState extends State<ZhuzherApp> {
  UserSession? _session;
  LoginViewModel? _loginViewModel;
  HomeViewModel? _homeViewModel;

  @override
  void initState() {
    super.initState();
    _session = widget.initialSession;
    _rebuildViewModels();
    if (_session != null &&
        (widget.authRepository.isCloudSyncMode || _session!.shouldRefresh)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_syncOrRefreshAfterFirstFrame());
      });
    }
  }

  Future<void> _syncOrRefreshAfterFirstFrame() async {
    final home = _homeViewModel;
    // Cloud refresh first pulls the Worker snapshot, even for fresh tokens.
    UserSession? refreshed;
    try {
      refreshed = await widget.authRepository.refreshSessionIfNeeded();
    } catch (_) {
      refreshed = widget.authRepository.currentSession;
    }
    if (!mounted || !identical(home, _homeViewModel)) return;

    if (refreshed == null || refreshed.isExpired) {
      if (_session != null) {
        widget.accessRepository.clearCachedState();
        unawaited(widget.accessRepository.stopBleScan());
        _handleLoggedOut();
      }
      return;
    }
    if (_session?.userId != refreshed.userId) {
      widget.accessRepository.clearCachedState();
      _handleLoginSuccess(refreshed);
      return;
    }
    if (widget.authRepository.isCloudSyncMode) {
      final prefsUpdated = await widget.authRepository.syncCloudPreferences();
      if (prefsUpdated && mounted && identical(home, _homeViewModel)) {
        home?.reloadSyncedPreferencesFromStorage();
      }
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
        watchSyncService: widget.watchSyncService,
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
      theme: ExpressiveTheme.lightTheme,
      darkTheme: ExpressiveTheme.darkTheme,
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
        child: _session == null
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
