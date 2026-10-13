import 'dart:async';

import 'package:material_3_expressive/material_3_expressive.dart';
import 'package:material_ui/material_ui.dart';

import 'data/repositories/access_repository.dart';
import 'data/repositories/auth_repository.dart';
import 'data/services/api_client.dart';
import 'data/services/ble_door_service.dart';
import 'data/services/device_info_service.dart';
import 'data/services/local_storage_service.dart';
import 'data/services/location_service.dart';
import 'domain/models/user_session.dart';
import 'ui/core/theme/expressive_theme.dart';
import 'ui/features/auth/view_models/login_view_model.dart';
import 'ui/features/auth/views/login_screen.dart';
import 'ui/features/home/view_models/home_view_model.dart';
import 'ui/features/home/views/home_screen.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const OpenZherBootstrap());
}

class OpenZherBootstrap extends StatefulWidget {
  const OpenZherBootstrap({super.key});

  @override
  State<OpenZherBootstrap> createState() => _OpenZherBootstrapState();
}

class _OpenZherBootstrapState extends State<OpenZherBootstrap> {
  _AppDependencies? _dependencies;
  Object? _startupError;
  bool _isInitializing = false;

  @override
  void initState() {
    super.initState();
    _initialize();
  }

  Future<void> _initialize() async {
    if (_isInitializing) return;
    _isInitializing = true;
    if (_startupError != null) {
      setState(() => _startupError = null);
    }

    try {
      // Both calls use platform channels, so start them together rather than
      // adding their latency serially before the first useful screen.
      final storageFuture = LocalStorageService.create();
      final deviceInfoFuture = DeviceInfoService.load();
      final storage = await storageFuture;
      final deviceInfo = await deviceInfoFuture;
      final apiClient = ZhuzherApiClient(
        storage: storage,
        deviceInfo: deviceInfo,
      );
      final authRepository = AuthRepository(
        apiClient: apiClient,
        storage: storage,
      );
      final accessRepository = AccessRepository(
        apiClient: apiClient,
        storage: storage,
        bleService: BleDoorService(),
      );

      var initialSession = authRepository.restoreCachedSession();
      // An expired token cannot safely enter Home. Refresh it while the app's
      // lightweight startup frame remains visible. A still-valid token is
      // refreshed after Home's first frame instead.
      if (initialSession?.isExpired == true) {
        initialSession = await authRepository.refreshSessionIfNeeded();
      }

      if (!mounted) return;
      setState(() {
        _dependencies = _AppDependencies(
          storage: storage,
          authRepository: authRepository,
          accessRepository: accessRepository,
          initialSession: initialSession,
        );
      });
    } catch (error) {
      if (mounted) setState(() => _startupError = error);
    } finally {
      _isInitializing = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final dependencies = _dependencies;
    if (dependencies == null) {
      return _StartupView(
        hasError: _startupError != null,
        onRetry: _initialize,
      );
    }

    return ZhuzherApp(
      storage: dependencies.storage,
      authRepository: dependencies.authRepository,
      accessRepository: dependencies.accessRepository,
      initialSession: dependencies.initialSession,
    );
  }
}

class _AppDependencies {
  final LocalStorageService storage;
  final AuthRepository authRepository;
  final AccessRepository accessRepository;
  final UserSession? initialSession;

  const _AppDependencies({
    required this.storage,
    required this.authRepository,
    required this.accessRepository,
    required this.initialSession,
  });
}

class _StartupView extends StatelessWidget {
  final bool hasError;
  final VoidCallback onRetry;

  const _StartupView({required this.hasError, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.ltr,
      child: ColoredBox(
        color: const Color(0xFFF7FBF7),
        child: Center(
          child: Semantics(
            liveRegion: true,
            label: hasError ? '启动失败，点按重试' : '正在启动开这儿',
            button: hasError,
            child: GestureDetector(
              key: const ValueKey('startup-view'),
              onTap: hasError ? onRetry : null,
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Text(
                  hasError ? '启动失败\n点按重试' : '开这儿',
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Color(0xFF173829),
                    fontSize: 28,
                    fontWeight: FontWeight.w700,
                    height: 1.5,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class ZhuzherApp extends StatefulWidget {
  final LocalStorageService storage;
  final AuthRepository authRepository;
  final AccessRepository accessRepository;
  final UserSession? initialSession;

  const ZhuzherApp({
    super.key,
    required this.storage,
    required this.authRepository,
    required this.accessRepository,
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
    if (_session?.shouldRefresh == true) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        unawaited(_refreshSessionAfterFirstFrame());
      });
    }
  }

  Future<void> _refreshSessionAfterFirstFrame() async {
    final refreshed = await widget.authRepository.refreshSessionIfNeeded();
    if (!mounted) return;

    if (refreshed == null) {
      if (_session != null) _handleLoggedOut();
      return;
    }
    if (_session?.userId == refreshed.userId) {
      setState(() => _session = refreshed);
    }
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
                key: const ValueKey('home_screen'),
                viewModel: _homeViewModel!,
                onLoggedOut: _handleLoggedOut,
              ),
      ),
    );
  }
}
