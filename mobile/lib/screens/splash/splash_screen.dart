import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/app_theme.dart';
import '../../widgets/auth_session_gate.dart';
import '../../widgets/lm_components.dart';

/// Option B cold-launch animated splash screen matching LearnMate AI's
/// Warm Scholar Light palette (#FFFFFF canvas, #FFF7ED halo, #F97316 orange).
class SplashScreen extends StatefulWidget {
  final WidgetBuilder? nextScreenBuilder;
  final Duration splashDuration;
  final Duration fallbackTimeout;

  const SplashScreen({
    super.key,
    this.nextScreenBuilder,
    this.splashDuration = const Duration(milliseconds: 1700),
    this.fallbackTimeout = const Duration(seconds: 4),
  });

  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  late final Animation<double> _iconScale;
  late final Animation<double> _iconOpacity;
  late final Animation<double> _haloScale;
  late final Animation<double> _textOpacity;
  late final Animation<Offset> _textSlide;

  Timer? _navigationTimer;
  Timer? _safetyTimer;
  bool _navigated = false;

  @override
  void initState() {
    super.initState();
    debugPrint('[SPLASH] SplashScreen mounted');
    _applyLightSystemUi();

    _controller = AnimationController(
      vsync: this,
      duration: widget.splashDuration,
    );

    _iconScale = Tween<double>(begin: 0.72, end: 1.0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.0, 0.55, curve: Curves.easeOutBack),
      ),
    );
    _iconOpacity = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.0, 0.35, curve: Curves.easeOut),
      ),
    );
    _haloScale = Tween<double>(begin: 0.85, end: 1.18).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.1, 0.85, curve: Curves.easeOutCubic),
      ),
    );
    _textOpacity = Tween<double>(begin: 0.0, end: 1.0).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.32, 0.72, curve: Curves.easeOut),
      ),
    );
    _textSlide = Tween<Offset>(
      begin: const Offset(0, 0.18),
      end: Offset.zero,
    ).animate(
      CurvedAnimation(
        parent: _controller,
        curve: const Interval(0.32, 0.72, curve: Curves.easeOutCubic),
      ),
    );

    _safetyTimer = Timer(widget.fallbackTimeout, _navigateToHome);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _navigated) return;
      _startAnimationAndScheduleHome();
    });
  }

  void _startAnimationAndScheduleHome() {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (reduceMotion) {
      _controller.value = 1.0;
      _navigationTimer = Timer(
        Duration(
          milliseconds: widget.splashDuration.inMilliseconds.clamp(50, 350),
        ),
        _navigateToHome,
      );
      return;
    }

    _controller.forward().whenComplete(() {
      if (mounted && !_navigated) {
        _navigateToHome();
      }
    });
  }

  Future<void> _applyLightSystemUi() async {
    try {
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
      SystemChrome.setSystemUIOverlayStyle(
        const SystemUiOverlayStyle(
          statusBarColor: Colors.transparent,
          systemNavigationBarColor: AppTheme.background,
          statusBarIconBrightness: Brightness.dark,
          systemNavigationBarIconBrightness: Brightness.dark,
        ),
      );
    } catch (_) {
      // Ignore platform channel failures in headless widget tests.
    }
  }

  void _navigateToHome() {
    if (_navigated || !mounted) return;
    _navigated = true;
    _navigationTimer?.cancel();
    _safetyTimer?.cancel();
    debugPrint('[SPLASH] Navigating to MainNavigation');

    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    Navigator.of(context).pushReplacement(
      PageRouteBuilder<void>(
        transitionDuration:
            reduceMotion ? Duration.zero : const Duration(milliseconds: 220),
        pageBuilder: (routeContext, _, _) =>
            widget.nextScreenBuilder?.call(routeContext) ??
            const AuthSessionGate(),
        transitionsBuilder: (_, animation, _, child) =>
            FadeTransition(opacity: animation, child: child),
      ),
    );
  }

  @override
  void dispose() {
    _navigationTimer?.cancel();
    _safetyTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppTheme.background,
      body: SizedBox.expand(
        child: DecoratedBox(
          decoration: AppTheme.ambientBackgroundDecoration,
          child: SafeArea(
            child: AnimatedBuilder(
              animation: _controller,
              builder: (context, _) {
                return Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Stack(
                      alignment: Alignment.center,
                      children: [
                        Transform.scale(
                          scale: _haloScale.value,
                          child: Container(
                            width: 156,
                            height: 156,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: AppTheme.pastelPeach,
                              border: Border.all(
                                color: AppTheme.pastelPeachBorder,
                              ),
                            ),
                          ),
                        ),
                        FadeTransition(
                          opacity: _iconOpacity,
                          child: ScaleTransition(
                            scale: _iconScale,
                            child: Container(
                              key: const Key('splash_brand_logo'),
                              width: 108,
                              height: 108,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(28),
                                boxShadow: [
                                  BoxShadow(
                                    color:
                                        AppTheme.primary.withValues(alpha: 0.28),
                                    blurRadius: 28,
                                    offset: const Offset(0, 12),
                                  ),
                                ],
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(28),
                                child: Image.asset(
                                  'assets/images/learnmate_app_icon.png',
                                  fit: BoxFit.cover,
                                  cacheWidth: 256,
                                  errorBuilder: (_, _, _) => const DecoratedBox(
                                    decoration: BoxDecoration(
                                      color: AppTheme.primary,
                                    ),
                                    child: Icon(
                                      Icons.auto_awesome_rounded,
                                      color: Colors.white,
                                      size: 48,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 26),
                    FadeTransition(
                      opacity: _textOpacity,
                      child: SlideTransition(
                        position: _textSlide,
                        child: Column(
                          children: [
                            const LmTwoToneTitle(
                              leading: 'LearnMate ',
                              accent: 'AI',
                              fontSize: 28,
                            ),
                            const SizedBox(height: 6),
                            const Text(
                              'Learn Smarter. Faster.',
                              style: TextStyle(
                                color: AppTheme.textMuted,
                                fontSize: 14,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                            const SizedBox(height: 22),
                            SizedBox(
                              width: 120,
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(999),
                                child: LinearProgressIndicator(
                                  value: _controller.value.clamp(0.05, 1.0),
                                  minHeight: 4,
                                  backgroundColor: AppTheme.peachTrack,
                                  color: AppTheme.primary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
