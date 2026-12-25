import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';

import '../../core/app_theme.dart';
import '../../widgets/main_navigation.dart';

typedef SplashVideoControllerFactory = VideoPlayerController Function(
  String assetPath,
);

/// Full-screen cold-launch splash screen that plays the 3D MP4 intro once
/// and automatically replaces itself with [MainNavigation].
class SplashScreen extends StatefulWidget {
  final WidgetBuilder? nextScreenBuilder;
  final SplashVideoControllerFactory? controllerFactory;
  final Duration fallbackTimeout;

  const SplashScreen({
    super.key,
    this.nextScreenBuilder,
    this.controllerFactory,
    this.fallbackTimeout = const Duration(seconds: 8),
  });

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with WidgetsBindingObserver {
  static const String _splashAsset = 'assets/animations/learnmate_splash.mp4';

  VideoPlayerController? _controller;
  Timer? _safetyTimer;
  bool _navigated = false;
  bool _isVideoReady = false;
  bool _hasStartedPlaying = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _setImmersive(true);
    _safetyTimer = Timer(widget.fallbackTimeout, _navigateToHome);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_navigated) {
        _initializeAndPlay();
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _safetyTimer?.cancel();
    if (!_navigated) {
      _setImmersive(false);
    }
    final controller = _controller;
    if (controller != null) {
      controller.removeListener(_onVideoTick);
      controller.dispose();
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final controller = _controller;
    if (_navigated || controller == null || !_isVideoReady) return;

    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      if (controller.value.isPlaying) {
        controller.pause();
      }
    } else if (state == AppLifecycleState.resumed) {
      if (_isPlaybackFinished(controller.value)) {
        _navigateToHome();
      } else if (!controller.value.isPlaying) {
        controller.play();
      }
    }
  }

  Future<void> _setImmersive(bool enabled) async {
    try {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      SystemChrome.setSystemUIOverlayStyle(
        SystemUiOverlayStyle(
          statusBarColor: enabled ? Colors.transparent : AppTheme.background,
          systemNavigationBarColor:
              enabled ? Colors.transparent : AppTheme.background,
          statusBarIconBrightness: Brightness.light,
          systemNavigationBarIconBrightness: Brightness.light,
        ),
      );
    } catch (_) {
      // Ignore platform channel failures in headless test environments.
    }
  }

  Future<void> _initializeAndPlay() async {
    VideoPlayerController? controller;
    try {
      controller = widget.controllerFactory?.call(_splashAsset) ??
          VideoPlayerController.asset(_splashAsset);
      _controller = controller;
      controller.addListener(_onVideoTick);

      await controller.initialize();
      if (!mounted || _navigated) return;

      await controller.setLooping(false);
      await controller.setVolume(1.0);
      if (!mounted || _navigated) return;

      setState(() => _isVideoReady = true);
      await controller.play();
    } catch (_) {
      _navigateToHome();
    }
  }

  void _onVideoTick() {
    final controller = _controller;
    if (controller == null || _navigated) return;

    final value = controller.value;
    if (value.hasError) {
      _navigateToHome();
      return;
    }

    if (!value.isInitialized) return;
    if (value.isPlaying) {
      _hasStartedPlaying = true;
    }

    if (_isPlaybackFinished(value)) {
      _navigateToHome();
    }
  }

  bool _isPlaybackFinished(VideoPlayerValue value) {
    if (!value.isInitialized || value.duration <= Duration.zero) return false;
    final nearEnd =
        value.position >= value.duration - const Duration(milliseconds: 80);
    final stoppedAfterPlay =
        _hasStartedPlaying && !value.isPlaying && value.position > Duration.zero;
    return nearEnd || stoppedAfterPlay;
  }

  void _navigateToHome() {
    if (_navigated || !mounted) return;
    _navigated = true;
    _safetyTimer?.cancel();
    _setImmersive(false);

    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    Navigator.of(context).pushReplacement(
      PageRouteBuilder<void>(
        transitionDuration:
            reduceMotion ? Duration.zero : const Duration(milliseconds: 220),
        pageBuilder: (routeContext, _, _) =>
            widget.nextScreenBuilder?.call(routeContext) ??
            const MainNavigation(),
        transitionsBuilder: (_, animation, _, child) =>
            FadeTransition(opacity: animation, child: child),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final videoSize = controller?.value.size;
    final videoWidth =
        (videoSize != null && videoSize.width > 0) ? videoSize.width : 1080.0;
    final videoHeight =
        (videoSize != null && videoSize.height > 0) ? videoSize.height : 1920.0;

    return Scaffold(
      backgroundColor: AppTheme.background,
      body: SizedBox.expand(
        child: ColoredBox(
          color: AppTheme.background,
          child: (_isVideoReady &&
                  controller != null &&
                  controller.value.isInitialized)
              ? ClipRect(
                  child: FittedBox(
                    fit: BoxFit.cover,
                    child: SizedBox(
                      width: videoWidth,
                      height: videoHeight,
                      child: VideoPlayer(controller),
                    ),
                  ),
                )
              : const SizedBox.shrink(),
        ),
      ),
    );
  }
}
