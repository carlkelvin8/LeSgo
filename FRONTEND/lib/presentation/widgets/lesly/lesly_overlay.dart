import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/constants/routers/app_router.dart';
import '../../../core/constants/routers/auth/auth_routes.dart';
import '../../../core/constants/routers/main/main_routes.dart';
import '../../../core/services/chat_agent.dart';
import '../../../domain/entities/support/ibow_expression.dart';
import '../../provider/lesly/lesly_controller.dart';
import '../support/ibow_orbit_avatar.dart';

/// Tells Lesly which screen is showing, so she only runs on signed-in screens.
class LeslyRouteObserver extends NavigatorObserver {
  LeslyRouteObserver._();

  static final LeslyRouteObserver instance = LeslyRouteObserver._();

  /// Name of the page on top. Starts on the startup route (Lesly hidden).
  final ValueNotifier<String?> routeName = ValueNotifier(LoginRoutes.startup);

  static bool allowsLesly(String? name) {
    if (name == null) return true; // Unnamed pushes are in-app pages.
    if (name == LoginRoutes.startup ||
        name == LoginRoutes.welcome ||
        name == LoginRoutes.login ||
        name.startsWith('/register') ||
        name == MainRoutes.customerServiceChat) {
      return false;
    }
    return true;
  }

  void _report(Route<dynamic>? route) {
    if (route is! PageRoute) return;
    final name = route.settings.name;
    // Navigation can happen mid-build; update after the frame.
    WidgetsBinding.instance.addPostFrameCallback((_) => routeName.value = name);
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => _report(route);

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => _report(previousRoute);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) => _report(newRoute);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) => _report(previousRoute);
}

/// Shows Lesly on the screens she is allowed on.
///
/// Lesly sits above the app's Navigator, so she gets an Overlay of her own for
/// ink, switches and chips. The entry is created once and listens to the
/// current route itself.
class LeslyHost extends StatefulWidget {
  const LeslyHost({super.key});

  @override
  State<LeslyHost> createState() => _LeslyHostState();
}

class _LeslyHostState extends State<LeslyHost> {
  late final OverlayEntry _entry = OverlayEntry(
    builder: (_) => ValueListenableBuilder<String?>(
      valueListenable: LeslyRouteObserver.instance.routeName,
      builder: (context, name, _) =>
          LeslyOverlay(visible: LeslyRouteObserver.allowsLesly(name)),
    ),
  );

  @override
  Widget build(BuildContext context) => Overlay(initialEntries: [_entry]);
}

/// Lesly over every signed-in screen: a floating button, and a Siri-like
/// panel while she is listening, thinking or answering.
class LeslyOverlay extends ConsumerStatefulWidget {
  const LeslyOverlay({super.key, required this.visible});

  /// False on login/registration and inside the chat screen.
  final bool visible;

  @override
  ConsumerState<LeslyOverlay> createState() => _LeslyOverlayState();
}

class _LeslyOverlayState extends ConsumerState<LeslyOverlay>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(leslyProvider.notifier).setAllowed(widget.visible);
    });
  }

  @override
  void didUpdateWidget(covariant LeslyOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.visible != widget.visible) {
      ref.read(leslyProvider.notifier).setAllowed(widget.visible);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // "inactive" is a system prompt or Control Center over the app, not the
    // app going away: closing Lesly then cut her off mid-answer.
    if (state == AppLifecycleState.inactive) return;
    ref.read(leslyProvider.notifier).setForeground(state == AppLifecycleState.resumed);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.visible) return const SizedBox.shrink();
    final lesly = ref.watch(leslyProvider);
    final media = MediaQuery.of(context);

    return Stack(
      children: [
        if (!lesly.panelOpen)
          Positioned(
            right: 16,
            bottom: media.padding.bottom + 92,
            child: _LeslyButton(listeningForName: lesly.wakeListening),
          ),
        if (lesly.panelOpen) ...[
          Positioned.fill(
            child: GestureDetector(
              onTap: () => ref.read(leslyProvider.notifier).close(),
              child: Container(color: Colors.black.withValues(alpha: 0.25)),
            ),
          ),
          Positioned(
            left: 12,
            right: 12,
            // Rise above the keyboard while typing to Lesly.
            bottom: (media.viewInsets.bottom > 0 ? media.viewInsets.bottom : media.padding.bottom) + 12,
            child: _LeslyPanel(state: lesly),
          ),
        ],
      ],
    );
  }
}

class _LeslyButton extends ConsumerWidget {
  const _LeslyButton({required this.listeningForName});

  final bool listeningForName;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Semantics(
      button: true,
      label: 'Talk to Lesly',
      child: GestureDetector(
        onTap: () {
          HapticFeedback.mediumImpact();
          ref.read(leslyProvider.notifier).activate();
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          width: 58,
          height: 58,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF8C4BAB), Color(0xFF5F2D82), Color(0xFF30103F)],
            ),
            boxShadow: [
              BoxShadow(
                color: const Color(0xFF5F2D82).withValues(alpha: listeningForName ? 0.65 : 0.35),
                blurRadius: listeningForName ? 22 : 14,
                spreadRadius: listeningForName ? 2 : 0,
                offset: const Offset(0, 6),
              ),
            ],
            border: Border.all(
              color: listeningForName ? const Color(0xFFB2F0E0) : Colors.white24,
              width: 2,
            ),
          ),
          // The avatar has its own tap handler; the whole orb must open Lesly.
          child: const IgnorePointer(
            child: Center(
              child: IbowOrbitAvatar(size: 40, trackPointer: false, expression: IbowExpression.happy),
            ),
          ),
        ),
      ),
    );
  }
}

class _LeslyPanel extends ConsumerWidget {
  const _LeslyPanel({required this.state});

  final LeslyState state;

  String get _status => switch (state.phase) {
    LeslyPhase.listening => 'Listening…',
    LeslyPhase.thinking => 'On it…',
    LeslyPhase.speaking => 'Lesly',
    LeslyPhase.idle => state.pending.isNotEmpty ? 'Waiting for your OK' : 'Lesly',
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notifier = ref.read(leslyProvider.notifier);
    final reply = state.reply;

    return ClipRRect(
      borderRadius: BorderRadius.circular(28),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
        child: Container(
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(28),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                const Color(0xFF30103F).withValues(alpha: 0.94),
                const Color(0xFF5F2D82).withValues(alpha: 0.92),
              ],
            ),
            border: Border.all(color: Colors.white12),
          ),
          child: Material(
            type: MaterialType.transparency,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    IbowOrbitAvatar(
                      size: 44,
                      trackPointer: false,
                      isThinking: state.phase == LeslyPhase.thinking,
                      isSpeaking: state.phase == LeslyPhase.speaking,
                      expression: reply?.mood ?? IbowExpression.happy,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        _status,
                        style: const TextStyle(
                          fontFamily: 'TT Fors',
                          color: Colors.white,
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: notifier.close,
                      icon: const Icon(Icons.close_rounded, color: Colors.white70),
                    ),
                  ],
                ),
                if (state.heard.trim().isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text(
                    '“${state.heard.trim()}”',
                    style: const TextStyle(
                      fontFamily: 'TT Fors',
                      color: Color(0xFFE8D4F7),
                      fontSize: 15,
                      fontStyle: FontStyle.italic,
                    ),
                  ),
                ],
                if ((state.spoken ?? reply?.text) != null) ...[
                  const SizedBox(height: 10),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 180),
                    child: SingleChildScrollView(
                      child: Text(
                        state.spoken ?? reply!.text,
                        style: const TextStyle(
                          fontFamily: 'TT Fors',
                          color: Colors.white,
                          fontSize: 16,
                          height: 1.35,
                        ),
                      ),
                    ),
                  ),
                ],
                if (state.pending.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  for (final action in state.pending) _PendingAction(action: action),
                ],
                if (reply != null && reply.links.length > 1) ...[
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final link in reply.links)
                        ActionChip(
                          label: Text(link.label),
                          onPressed: () {
                            notifier.close();
                            AppRouter.navigatorKey.currentState?.pushNamed(link.route);
                          },
                        ),
                    ],
                  ),
                ],
                if (state.notice != null) ...[
                  const SizedBox(height: 10),
                  Text(
                    state.notice!,
                    style: const TextStyle(fontFamily: 'TT Fors', color: Color(0xFFB2F0E0), fontSize: 13),
                  ),
                ],
                const SizedBox(height: 12),
                _TypeInstead(onSubmit: notifier.typed, onFocus: notifier.holdOpen),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          Switch.adaptive(
                            value: state.wakeWordEnabled,
                            activeTrackColor: const Color(0xFF8C4BAB),
                            onChanged: notifier.setWakeWordEnabled,
                          ),
                          const SizedBox(width: 4),
                          const Flexible(
                            child: Text(
                              'Hey Lesly (hands-free)',
                              style: TextStyle(fontFamily: 'TT Fors', color: Colors.white70, fontSize: 13),
                            ),
                          ),
                        ],
                      ),
                    ),
                    _MicButton(listening: state.phase == LeslyPhase.listening),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _TypeInstead extends StatefulWidget {
  const _TypeInstead({required this.onSubmit, required this.onFocus});

  final Future<void> Function(String text) onSubmit;

  /// Typing means the panel must not close on silence.
  final Future<void> Function() onFocus;

  @override
  State<_TypeInstead> createState() => _TypeInsteadState();
}

class _TypeInsteadState extends State<_TypeInstead> {
  final _controller = TextEditingController();
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (_focus.hasFocus) widget.onFocus();
    });
  }

  @override
  void dispose() {
    _focus.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _send() {
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    _controller.clear();
    FocusScope.of(context).unfocus();
    widget.onSubmit(text);
  }

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: _controller,
      focusNode: _focus,
      textInputAction: TextInputAction.send,
      onSubmitted: (_) => _send(),
      style: const TextStyle(fontFamily: 'TT Fors', color: Colors.white, fontSize: 15),
      cursorColor: const Color(0xFFB2F0E0),
      decoration: InputDecoration(
        isDense: true,
        hintText: 'Or type to Lesly…',
        hintStyle: const TextStyle(fontFamily: 'TT Fors', color: Colors.white54),
        filled: true,
        fillColor: Colors.white.withValues(alpha: 0.1),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide.none,
        ),
        suffixIcon: IconButton(
          onPressed: _send,
          icon: const Icon(Icons.send_rounded, color: Color(0xFFB2F0E0)),
        ),
      ),
    );
  }
}

class _PendingAction extends ConsumerWidget {
  const _PendingAction({required this.action});

  final AgentAction action;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notifier = ref.read(leslyProvider.notifier);
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Expanded(
            child: FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFFB2F0E0),
                foregroundColor: const Color(0xFF163C35),
              ),
              onPressed: () => notifier.confirm(action),
              child: Text(action.label),
            ),
          ),
          const SizedBox(width: 8),
          TextButton(
            onPressed: () => notifier.handle('no'),
            child: const Text('Not now', style: TextStyle(color: Colors.white70)),
          ),
        ],
      ),
    );
  }
}

class _MicButton extends ConsumerWidget {
  const _MicButton({required this.listening});

  final bool listening;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return GestureDetector(
      onTap: () {
        HapticFeedback.selectionClick();
        ref.read(leslyProvider.notifier).listen(fromMic: true);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 250),
        width: listening ? 60 : 52,
        height: listening ? 60 : 52,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: listening ? const Color(0xFFB2F0E0) : Colors.white,
          boxShadow: [
            if (listening)
              BoxShadow(
                color: const Color(0xFFB2F0E0).withValues(alpha: 0.6),
                blurRadius: 18,
                spreadRadius: 2,
              ),
          ],
        ),
        child: Icon(
          listening ? Icons.graphic_eq_rounded : Icons.mic_rounded,
          color: const Color(0xFF5F2D82),
          size: 28,
        ),
      ),
    );
  }
}
