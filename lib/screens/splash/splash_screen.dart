import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../../l10n/generated/app_localizations.dart';
import '../../providers/auth_provider.dart';
import '../../providers/domain_provider.dart';
import '../../providers/speed_test_provider.dart';
import '../../routes/app_routes.dart';
import '../../theme/app_colors.dart';
import '../../theme/app_metrics.dart';
import '../../theme/motion.dart';
import '../../utils/app_log.dart';
import '../../widgets/domain_selector.dart';
import '../../widgets/motion/motion.dart';

class SplashScreen extends ConsumerStatefulWidget {
  const SplashScreen({super.key});

  @override
  ConsumerState<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends ConsumerState<SplashScreen>
    with TickerProviderStateMixin {
  String _statusText = '';
  bool _networkOk = false;

  /// R1: 认证并行启动时的线路快照——对话框里换过线路时，并行期的
  /// 认证结论不可信，需要重置（见 _initialize）。
  String? _domainAtStart;

  // ── Animation Controllers ──
  late final AnimationController _logoController;
  late final AnimationController _pulseController;
  late final AnimationController _ringController;
  late final AnimationController _contentController;

  // ── Animations ──
  late final Animation<double> _logoScale;
  late final Animation<double> _logoOpacity;
  late final Animation<double> _titleSlide;
  late final Animation<double> _titleOpacity;
  late final Animation<double> _pulseAnimation;
  late final Animation<double> _ringRotation;
  late final Animation<double> _bottomOpacity;
  // 审查 C3(2026-11-20):Opacity→FadeTransition 的派生动画——
  // 0.5 倍底栏透明度用 drive 表达,避免每帧为透明度创建离屏图层。
  late final Animation<double> _bottomHalfOpacity = _bottomOpacity.drive(
    Tween<double>(begin: 0, end: 0.5),
  );

  @override
  void initState() {
    super.initState();

    // Logo entrance: scale from 0.3→1.0 + fade in
    _logoController = AnimationController(
      vsync: this,
      duration: AppMotion.slowest,
    );
    _logoScale = _logoController.withCurve(
      Tween<double>(begin: 0.3, end: 1.0),
      curve: MotionCurves.elastic,
    );
    _logoOpacity = _logoController.withInterval(
      Tween<double>(begin: 0.0, end: 1.0),
      begin: 0.0,
      end: 0.5,
      curve: MotionCurves.enter,
    );

    // Content entrance (title + status): staggered after logo
    _contentController = AnimationController(
      vsync: this,
      duration: AppMotion.verySlow,
    );
    _titleSlide = _contentController.withInterval(
      Tween<double>(begin: 20.0, end: 0.0),
      begin: 0.0,
      end: 0.6,
      curve: MotionCurves.enter,
    );
    _titleOpacity = _contentController.withInterval(
      Tween<double>(begin: 0.0, end: 1.0),
      begin: 0.0,
      end: 0.5,
      curve: MotionCurves.enter,
    );
    _bottomOpacity = _contentController.withInterval(
      Tween<double>(begin: 0.0, end: 1.0),
      begin: 0.4,
      end: 1.0,
      curve: MotionCurves.enter,
    );

    // Pulse glow behind logo: infinite breathing. 无动画可达性：系统
    // 关动画时（disableAnimations）不循环，停在中点静态呼吸态。
    // initState 里拿不到 MediaQuery，用 platformDispatcher 全局判定。
    final animationsEnabled = !Motion.disabled(null);
    _pulseController = AnimationController(
      vsync: this,
      duration: AppMotion.pulse,
    );
    if (animationsEnabled) _pulseController.repeat(reverse: true);
    _pulseAnimation = _pulseController.withCurve(
      Tween<double>(begin: 0.85, end: 1.15),
      curve: MotionCurves.loop,
    );

    // Ring spinner: replaces CircularProgressIndicator
    _ringController = AnimationController(
      vsync: this,
      duration: AppMotion.shimmer,
    );
    if (animationsEnabled) _ringController.repeat();
    _ringRotation = _ringController.withCurve(
      Tween<double>(begin: 0.0, end: 2 * math.pi),
      curve: MotionCurves.linear,
    );

    // Start animation sequence
    _startAnimations();

    // Fire-and-forget: start background speed test for all domains.
    // R2: 测速（并发 4）不与首屏数据抢带宽——延迟到启动 8 秒后再跑；
    // 网络检测失败的 O3 分支仍在 _initialize 里立即强制测速。
    Future.delayed(const Duration(seconds: 8), () {
      if (mounted) ref.read(speedTestProvider.notifier).runTest();
    });
    // R1: 认证初始化与网络检测并行。此前 authProvider 只在检测完成后
    // 才被首次读取——登录请求白白等完整个网络探测（弱网下最多
    // 5+8 秒）才开始。首次读取即触发初始化，_waitForAuth 里 await
    // 的就是同一个 future。换线的重置保护见 _initialize。
    ref.read(authProvider.notifier);
    _domainAtStart = ref.read(domainProvider);
    // Defer to after the first frame: _initialize's first statement reads
    // AppLocalizations.of(context), and dependOnInheritedWidget is illegal
    // until initState completes — the debug assert throws, killing the
    // _initialize future before it can navigate (infinite spinner).
    // Release builds strip the assert, which is why only debug builds hung.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _initialize();
    });
  }

  void _startAnimations() async {
    // Slight delay for smoother feel
    await Future.delayed(AppMotion.fast);
    if (!mounted) return;
    unawaited(_logoController.forward());

    await Future.delayed(AppMotion.slower);
    if (!mounted) return;
    unawaited(_contentController.forward());
  }

  @override
  void dispose() {
    _logoController.dispose();
    _pulseController.dispose();
    _ringController.dispose();
    _contentController.dispose();
    _probeClient?.close(force: true);
    super.dispose();
  }

  Future<void> _initialize() async {
    // Step 1: Check network on the current line
    setState(() => _statusText = AppLocalizations.of(context)!.checkingNetwork);
    _networkOk = await _checkNetwork();

    if (!mounted) return;
    if (!_networkOk) {
      setState(
        () => _statusText = AppLocalizations.of(
          context,
        )!.networkUnavailableRetrying,
      );
      await Future.delayed(const Duration(seconds: 2));
      _networkOk = await _checkNetwork();
    }

    // Current line still unreachable (O3): force a full speed test so
    // the line picker has fresh data to suggest a working mirror, instead
    // of leaving every row untested until the user taps Retest.
    if (!_networkOk) {
      unawaited(ref.read(speedTestProvider.notifier).runTest(force: true));
    }

    // Still unreachable — prompt user to switch line before continuing.
    while (!_networkOk && mounted) {
      final action = await _showLineUnavailableDialog();
      if (!mounted) return;
      if (action == _LineAction.proceed || action == _LineAction.skip) break;
      setState(
        () => _statusText = AppLocalizations.of(context)!.checkingNetwork,
      );
      _networkOk = await _checkNetwork();
    }

    // Step 2: Wait for auth state
    if (!mounted) return;
    // R1 保护：认证与网络检测并行后，它可能跑在旧线路上。换过线路、
    // 或全程没有网络时，认证的失败结论不可信——不重置的话，有效凭据
    // 会被误判成未登录（表现为"掉登录"，诱导用户重输密码）。与
    // storageUnavailable 的处理同款：invalidate 一次，重跑有界。
    final auth = ref.read(authProvider);
    final lineChanged = ref.read(domainProvider) != _domainAtStart;
    if (!auth.isAuthenticated &&
        (auth.lineUnavailable || lineChanged || !_networkOk)) {
      ref.invalidate(authProvider);
    }
    setState(() => _statusText = AppLocalizations.of(context)!.loading);
    await _waitForAuth();
  }

  Future<_LineAction?> _showLineUnavailableDialog() async {
    final cs = Theme.of(context).colorScheme;
    return showDialog<_LineAction>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: Text(AppLocalizations.of(context)!.lineUnavailable),
        content: Text(AppLocalizations.of(context)!.splashLineUnreachable),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, _LineAction.skip),
            child: Text(AppLocalizations.of(context)!.skip),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, _LineAction.proceed),
            child: Text(AppLocalizations.of(context)!.continueAnyway),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, _LineAction.retry),
            child: Text(AppLocalizations.of(context)!.searchRetry),
          ),
          ElevatedButton(
            onPressed: () async {
              await showDialog(
                context: ctx,
                builder: (_) => const DomainSelectionDialog(),
              );
              if (ctx.mounted) Navigator.pop(ctx, _LineAction.retry);
            },
            style: ElevatedButton.styleFrom(
              backgroundColor: cs.primary,
              foregroundColor: Colors.white,
            ),
            child: Text(AppLocalizations.of(context)!.switchLine),
          ),
        ],
      ),
    );
  }

  /// R5（低风险项）：探测复用同一个 HttpClient，而不是每次新建 +
  /// force-close——冷启动里探测要跑 1~3 次，复用让第二次起吃现成
  /// 的 TLS 会话与连接。引擎随 splash 销毁关闭。
  HttpClient? _probeClient;

  Future<bool> _checkNetwork() async {
    try {
      final domain = ref.read(domainProvider);
      // Use API endpoint for testing (same as domain selector)
      final uri = Uri.parse('https://$domain/eapi/info/languages');

      final client = _probeClient ??= HttpClient()
        ..connectionTimeout = const Duration(seconds: 5);

      final request = await client.getUrl(uri);
      final response = await request.close().timeout(
        const Duration(seconds: 8),
      );

      // Headers are enough (same rule as the speed test): a healthy
      // mirror answers this endpoint 2xx. The body is never read, so a
      // hostile or broken mirror cannot make us buffer an unbounded
      // response, and a non-2xx page no longer counts as success.
      return response.statusCode >= 200 && response.statusCode < 300;
    } catch (e) {
      // Network-layer exception text can carry URLs or response
      // fragments: log the type only.
      AppLog.report(
        'Network check failed: ${e.runtimeType}',
        tag: 'splash_screen',
      );
      return false;
    }
  }

  /// Splash exits with a fade, not a slide: the splash is full dark-green
  /// while home/login are full white, so a slide reads as a flash. The
  /// 300 ms fade itself lives in [AppRoutes.splashToHome].
  void _goHome() {
    if (!mounted) return;
    AppRoutes.splashToHome(context);
  }

  void _goLogin() {
    if (!mounted) return;
    AppRoutes.splashToLogin(context);
  }

  Future<void> _waitForAuth() async {
    // Await the auth init directly: the old 500ms poll capped the wait
    // at 10s, so a logged-in user on a slow line was misrouted to login.
    // `ready` settles on every _init path (success / auth failure /
    // line error); the wait is bounded by the API client's own timeouts.
    await ref.read(authProvider.notifier).ready;
    if (!mounted) return;
    if (ref.read(authProvider).storageUnavailable) {
      // The local key store would not answer, so nothing was known about a
      // session that is still on disk. AuthStorage already retried the read;
      // one more whole attempt here costs a Keystore round trip and keeps a
      // blip from putting a signed-in user on the login page (which reads
      // exactly like 掉登录, and tempts them to retype a password).
      // Bounded: a second failure routes normally instead of looping.
      ref.invalidate(authProvider);
      await ref.read(authProvider.notifier).ready;
      if (!mounted) return;
    }
    if (ref.read(authProvider).isAuthenticated) {
      _goHome();
    } else {
      _goLogin();
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color.lerp(cs.primary, Colors.black, 0.35)!,
              cs.primary, // Core primary
              cs.primaryContainer,
            ],
            stops: [0.0, 0.5, 1.0],
          ),
        ),
        child: Stack(
          children: [
            // ── Decorative floating circles ──
            _buildBackgroundDecor(),

            // ── Main content ──
            Center(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Spacer(flex: 3),

                  // ── Pulsing Glow + Animated Logo ──
                  AnimatedBuilder(
                    animation: Listenable.merge([
                      _logoController,
                      _pulseController,
                    ]),
                    builder: (context, child) {
                      return FadeTransition(
                        opacity: _logoOpacity,
                        child: Transform.scale(
                          scale: _logoScale.value,
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              // Outer glow pulse
                              Transform.scale(
                                scale: _pulseAnimation.value,
                                child: Container(
                                  width: 140,
                                  height: 140,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    gradient: RadialGradient(
                                      colors: [
                                        Colors.white.withValues(alpha: 0.12),
                                        Colors.white.withValues(alpha: 0.04),
                                        Colors.white.withValues(alpha: 0.0),
                                      ],
                                      stops: const [0.0, 0.6, 1.0],
                                    ),
                                  ),
                                ),
                              ),
                              // Icon container
                              Container(
                                width: 100,
                                height: 100,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: Colors.white.withValues(alpha: 0.15),
                                  border: Border.all(
                                    color: Colors.white.withValues(alpha: 0.25),
                                    width: 1.5,
                                  ),
                                ),
                                child: const Icon(
                                  Icons.auto_stories_rounded,
                                  size: 48,
                                  color: Colors.white,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),

                  const SizedBox(height: 28),

                  // ── Title with slide-up animation ──
                  AnimatedBuilder(
                    animation: _contentController,
                    builder: (context, child) {
                      return FadeTransition(
                        opacity: _titleOpacity,
                        child: Transform.translate(
                          offset: Offset(0, _titleSlide.value),
                          child: Column(
                            children: [
                              Text(
                                'zlibx',
                                style: Theme.of(context).textTheme.displayLarge
                                    ?.copyWith(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 2.0,
                                    ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                AppLocalizations.of(context)!.yourOpenLibrary,
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.6),
                                  fontSize: 14,
                                  fontWeight: FontWeight.w400,
                                  letterSpacing: 1.5,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),

                  const SizedBox(height: 48),

                  // ── Custom spinning ring loader ──
                  AnimatedBuilder(
                    animation: Listenable.merge([
                      _contentController,
                      _ringController,
                    ]),
                    builder: (context, child) {
                      return FadeTransition(
                        opacity: _bottomOpacity,
                        child: SizedBox(
                          width: 36,
                          height: 36,
                          child: CustomPaint(
                            painter: _RingSpinnerPainter(
                              rotation: _ringRotation.value,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      );
                    },
                  ),

                  const SizedBox(height: 20),

                  // ── Status indicator with animated dot ──
                  AnimatedBuilder(
                    animation: _contentController,
                    builder: (context, child) {
                      return FadeTransition(
                        opacity: _bottomOpacity,
                        child: child,
                      );
                    },
                    child: MotionSwitch(
                      style: MotionSwitchStyle.slide,
                      duration: AppMotion.slow,
                      child: Row(
                        key: ValueKey(_statusText),
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          // Animated status dot
                          AnimatedContainer(
                            duration: context.motionDuration(AppMotion.slower),
                            curve: MotionCurves.loop,
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(
                              color: _networkOk
                                  ? AppColors.success
                                  : Colors.white.withValues(alpha: 0.5),
                              shape: BoxShape.circle,
                              boxShadow: _networkOk
                                  ? [
                                      BoxShadow(
                                        color: AppColors.success.withValues(
                                          alpha: 0.6,
                                        ),
                                        blurRadius: 8,
                                        spreadRadius: 1,
                                      ),
                                    ]
                                  : null,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            _statusText,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.7),
                              fontSize: 12,
                              fontWeight: FontWeight.w400,
                              letterSpacing: 0.3,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  const Spacer(flex: 2),

                  // ── Bottom version text ──
                  AnimatedBuilder(
                    animation: _contentController,
                    builder: (context, child) {
                      return FadeTransition(
                        opacity: _bottomHalfOpacity,
                        child: child,
                      );
                    },
                    child: Padding(
                      padding: EdgeInsets.only(
                        bottom: MediaQuery.paddingOf(context).bottom + 24,
                      ),
                      child: FutureBuilder<PackageInfo>(
                        future: PackageInfo.fromPlatform(),
                        builder: (context, snapshot) {
                          final version = snapshot.data?.version ?? '...';
                          return Text(
                            'v$version',
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.4),
                              fontSize: 11,
                              letterSpacing: 0.5,
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Subtle decorative circles on the background
  Widget _buildBackgroundDecor() {
    return AnimatedBuilder(
      animation: _pulseController,
      builder: (context, child) {
        final pulse = _pulseAnimation.value;
        return Stack(
          children: [
            Positioned(
              top: -60,
              right: -40,
              child: Transform.scale(
                scale: pulse * 0.95,
                child: Container(
                  width: 200,
                  height: 200,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white.withValues(alpha: 0.03),
                  ),
                ),
              ),
            ),
            Positioned(
              bottom: -80,
              left: -60,
              child: Transform.scale(
                scale: 2.0 - pulse * 0.9,
                child: Container(
                  width: 260,
                  height: 260,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white.withValues(alpha: 0.025),
                  ),
                ),
              ),
            ),
            Positioned(
              top: MediaQuery.sizeOf(context).height * 0.35,
              left: -30,
              child: Transform.scale(
                scale: pulse,
                child: Container(
                  width: 80,
                  height: 80,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white.withValues(alpha: 0.02),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

enum _LineAction { retry, proceed, skip }

// ════════════════════════════════════════════════════════════
//  Custom Ring Spinner — elegant arc spinner
// ════════════════════════════════════════════════════════════
class _RingSpinnerPainter extends CustomPainter {
  final double rotation;
  final Color color;

  _RingSpinnerPainter({required this.rotation, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2 - 2;

    // Background ring (very faint)
    final bgPaint = Paint()
      ..color = color.withValues(alpha: 0.15)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round;

    canvas.drawCircle(center, radius, bgPaint);

    // Spinning arc with gradient opacity
    final arcPaint = Paint()
      ..color = color.withValues(alpha: 0.9)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round;

    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(rotation);
    canvas.translate(-center.dx, -center.dy);

    // Primary arc (120°)
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      0,
      math.pi * 0.67,
      false,
      arcPaint,
    );

    // Secondary arc (shorter, opposite side, dimmer)
    final arcPaint2 = Paint()
      ..color = color.withValues(alpha: 0.4)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round;

    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      math.pi,
      math.pi * 0.35,
      false,
      arcPaint2,
    );

    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _RingSpinnerPainter oldDelegate) {
    return oldDelegate.rotation != rotation;
  }
}
