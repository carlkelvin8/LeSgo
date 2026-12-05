import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/constants/routers/app_router.dart';
import '../../../core/di/injection.dart';
import '../../../core/services/chat_agent.dart';
import '../../../core/services/gemini_customer_service.dart';
import '../../../core/services/lesly/lesly_voice.dart';
import '../../../core/services/lesly/lesly_wake_word.dart';
import '../../../core/utils/api_error_mapper.dart';
import '../../../core/utils/app_localization.dart';
import '../main/orders/active_orders_provider.dart';

enum LeslyPhase {
  /// Panel closed; maybe listening for "Lesly" in the background.
  idle,

  /// Panel open, listening to the customer.
  listening,

  /// Working out the answer / calling tools.
  thinking,

  /// Saying the reply.
  speaking,
}

class LeslyState {
  const LeslyState({
    this.phase = LeslyPhase.idle,
    this.panelOpen = false,
    this.wakeWordEnabled = false,
    this.wakeListening = false,
    this.heard = '',
    this.reply,
    this.pending = const [],
    this.notice,
    this.spoken,
  });

  final LeslyPhase phase;
  final bool panelOpen;

  /// The customer turned on hands-free "Hey Lesly".
  final bool wakeWordEnabled;

  /// The recogniser is currently waiting for the name.
  final bool wakeListening;

  /// What Lesly heard the customer say (live while they speak).
  final String heard;
  final AgentReply? reply;

  /// Actions waiting for a "yes".
  final List<AgentAction> pending;

  /// A short status line (errors, "say book now", ...).
  final String? notice;

  /// The last thing Lesly said, shown as text under her.
  final String? spoken;

  LeslyState copyWith({
    LeslyPhase? phase,
    bool? panelOpen,
    bool? wakeWordEnabled,
    bool? wakeListening,
    String? heard,
    AgentReply? reply,
    bool clearReply = false,
    List<AgentAction>? pending,
    String? notice,
    bool clearNotice = false,
    String? spoken,
    bool clearSpoken = false,
  }) {
    return LeslyState(
      phase: phase ?? this.phase,
      panelOpen: panelOpen ?? this.panelOpen,
      wakeWordEnabled: wakeWordEnabled ?? this.wakeWordEnabled,
      wakeListening: wakeListening ?? this.wakeListening,
      heard: heard ?? this.heard,
      reply: clearReply ? null : (reply ?? this.reply),
      pending: pending ?? this.pending,
      notice: clearNotice ? null : (notice ?? this.notice),
      spoken: clearSpoken ? null : (spoken ?? this.spoken),
    );
  }
}

/// Runs Lesly: wake word, listening, the agent, actions and speech.
///
/// The agent ([GeminiCustomerService]) is the same one the chat screen uses, so
/// the cheap on-device intents run first and the cloud model is only asked for
/// what they cannot handle.
class LeslyController extends StateNotifier<LeslyState> {
  LeslyController({
    GeminiCustomerService? agent,
    LeslyVoice? voice,
    bool Function()? isFilipino,
    void Function(String route)? openRoute,
    void Function()? onOrdersChanged,
  }) : _onOrdersChanged = onOrdersChanged,
       _agent = agent ?? getIt<GeminiCustomerService>(),
       _voice = voice ?? LeslyVoice(),
       _isFilipino = isFilipino ?? (() => false),
       _openRoute = openRoute ?? _defaultOpenRoute,
       super(const LeslyState()) {
    _voice.onStopped = _onRecognizerStopped;
    _voice.onError = _onRecognizerError;
    unawaited(_restorePreference());
  }

  static const prefKey = 'lesly_wake_word_enabled';

  final GeminiCustomerService _agent;
  final LeslyVoice _voice;
  final bool Function() _isFilipino;
  final void Function(String route) _openRoute;
  final void Function()? _onOrdersChanged;

  /// Lesly only runs on signed-in app screens, with the app in front.
  bool _allowed = false;
  bool _foreground = true;
  bool _voiceReady = false;
  int _wakeFailures = 0;
  Timer? _wakeRestart;
  Timer? _autoClose;

  /// The customer is typing in the panel; it must not tuck away on its own.
  bool _typing = false;

  static void _defaultOpenRoute(String route) {
    AppRouter.navigatorKey.currentState?.pushNamed(route);
  }

  Future<void> _restorePreference() async {
    final prefs = await SharedPreferences.getInstance();
    final enabled = prefs.getBool(prefKey) ?? false;
    if (!mounted) return;
    state = state.copyWith(wakeWordEnabled: enabled);
    _syncWakeLoop();
  }

  // ---- environment ---------------------------------------------------------

  /// The current screen is a signed-in app screen (not login/registration).
  void setAllowed(bool allowed) {
    if (_allowed == allowed) return;
    _allowed = allowed;
    if (!allowed) unawaited(close());
    _syncWakeLoop();
  }

  void setForeground(bool foreground) {
    _foreground = foreground;
    if (!foreground) {
      unawaited(close());
      unawaited(_stopWake());
    }
    _syncWakeLoop();
  }

  Future<bool> _ensureVoice() async {
    if (_voiceReady) return true;
    _voiceReady = await _voice.initialize(filipino: _isFilipino());
    return _voiceReady;
  }

  // ---- hands-free "Hey Lesly" ---------------------------------------------

  Future<void> setWakeWordEnabled(bool enabled) async {
    if (enabled && !await _ensureVoice()) {
      state = state.copyWith(
        notice: 'Allow microphone and speech access in Settings to use "Hey Lesly".',
      );
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(prefKey, enabled);
    if (!mounted) return;
    state = state.copyWith(
      wakeWordEnabled: enabled,
      notice: enabled
          ? 'Say "Lesly" any time the app is open.'
          : 'Hands-free is off. Tap the Lesly button to talk.',
    );
    _wakeFailures = 0;
    if (!enabled) await _stopWake();
    _syncWakeLoop();
  }

  bool get _shouldWakeListen =>
      state.wakeWordEnabled && _allowed && _foreground && !state.panelOpen;

  void _syncWakeLoop() {
    _wakeRestart?.cancel();
    if (_shouldWakeListen && !state.wakeListening) {
      _wakeRestart = Timer(const Duration(milliseconds: 400), _startWake);
    }
  }

  Future<void> _startWake() async {
    if (!mounted || !_shouldWakeListen) return;
    if (!await _ensureVoice()) return;
    state = state.copyWith(wakeListening: true);
    await _voice.listen(
      listenFor: const Duration(seconds: 50),
      pauseFor: const Duration(seconds: 8),
      onWords: (words, {required isFinal}) {
        final request = LeslyWakeWord.requestAfterWakeWord(words);
        if (request == null) return;
        // Wait for the end of the sentence when they said more than the name.
        if (request.isNotEmpty && !isFinal) return;
        _wakeFailures = 0;
        unawaited(activate(initialRequest: request));
      },
    );
  }

  Future<void> _stopWake() async {
    _wakeRestart?.cancel();
    if (state.wakeListening) {
      state = state.copyWith(wakeListening: false);
      await _voice.stopListening();
    }
  }

  void _onRecognizerStopped() {
    if (!mounted) return;
    if (state.wakeListening) {
      // The recogniser times out every minute or so: listen again.
      state = state.copyWith(wakeListening: false);
      _syncWakeLoop();
    } else if (state.phase == LeslyPhase.listening) {
      // Silence while the panel waited for a request.
      if (state.heard.trim().isEmpty) {
        state = state.copyWith(
          phase: LeslyPhase.idle,
          notice: 'I did not catch that. Tap the mic and try again.',
        );
        _scheduleAutoClose();
      }
    }
  }

  void _onRecognizerError(String message, {required bool permanent}) {
    if (!mounted) return;
    debugPrint('Lesly recogniser: $message');
    if (permanent) {
      state = state.copyWith(
        wakeListening: false,
        wakeWordEnabled: false,
        notice: 'Lesly needs microphone and speech access. Turn them on in Settings.',
      );
      return;
    }
    if (state.wakeListening) {
      state = state.copyWith(wakeListening: false);
      _wakeFailures++;
      // Back off when the recogniser keeps failing (no network, busy mic).
      final wait = Duration(seconds: (_wakeFailures * 2).clamp(1, 30));
      _wakeRestart?.cancel();
      _wakeRestart = Timer(wait, _syncWakeLoop);
    } else if (state.phase == LeslyPhase.listening) {
      state = state.copyWith(
        phase: LeslyPhase.idle,
        notice: 'I did not catch that. Tap the mic and try again.',
      );
    }
  }

  // ---- a conversation turn -------------------------------------------------

  /// Opens Lesly. With [initialRequest] (words said right after "Lesly") she
  /// acts on it straight away; otherwise she asks what to do and listens.
  Future<void> activate({String? initialRequest}) async {
    _autoClose?.cancel();
    // Show the panel at once; the audio work below can take a moment.
    state = state.copyWith(
      panelOpen: true,
      heard: '',
      clearReply: true,
      pending: const [],
      clearNotice: true,
      clearSpoken: true,
    );
    await _stopWake();
    await _voice.stopSpeaking();
    // Set up the audio session once, before Lesly says anything. Speaking
    // first and configuring the session while the voice was still playing
    // deadlocked CoreAudio and the app was killed.
    await _ensureVoice();
    if (!mounted) return;
    if (initialRequest != null && initialRequest.trim().isNotEmpty) {
      state = state.copyWith(heard: initialRequest);
      await handle(initialRequest);
      return;
    }
    await _say(
      _isFilipino()
          ? 'Ano ang gusto mong gawin? Mag-book, tingnan ang order o LesPay, o mag-report?'
          : 'Hi, what would you like to do? Book something, check your orders or LesPay, or report a problem?',
    );
    await listen();
  }

  /// Listens for one request.
  /// [fromMic]: the customer tapped the mic, so talking wins over typing.
  Future<void> listen({bool fromMic = false}) async {
    if (fromMic) {
      _typing = false;
    } else if (_typing) {
      // They are typing; do not open the mic behind their back.
      if (state.phase == LeslyPhase.listening) {
        state = state.copyWith(phase: LeslyPhase.idle);
      }
      return;
    }
    if (!await _ensureVoice()) {
      state = state.copyWith(
        panelOpen: true,
        phase: LeslyPhase.idle,
        notice: 'Allow microphone and speech access in Settings to talk to Lesly. You can still type in the chat.',
      );
      return;
    }
    _autoClose?.cancel();
    state = state.copyWith(phase: LeslyPhase.listening, heard: '', clearNotice: true);
    await _voice.listen(
      onWords: (words, {required isFinal}) {
        if (!mounted) return;
        state = state.copyWith(heard: words);
        if (isFinal && words.trim().isNotEmpty) unawaited(handle(words));
      },
    );
  }

  /// The customer started typing: stop listening and keep the panel open.
  Future<void> holdOpen() async {
    _typing = true;
    _autoClose?.cancel();
    await _voice.stopListening();
    if (!mounted) return;
    if (state.phase == LeslyPhase.listening) {
      state = state.copyWith(phase: LeslyPhase.idle, clearNotice: true);
    }
  }

  /// A request typed into the panel instead of said.
  Future<void> typed(String text) async {
    if (text.trim().isEmpty) return;
    _autoClose?.cancel();
    state = state.copyWith(heard: text.trim());
    await handle(text.trim());
  }

  /// One request, spoken or typed.
  Future<void> handle(String text) async {
    final request = LeslyWakeWord.requestAfterWakeWord(text) ?? text;
    if (request.trim().isEmpty) {
      await listen();
      return;
    }
    await _voice.stopListening();

    // Answering a "should I go ahead?".
    if (state.pending.isNotEmpty) {
      if (LeslyConfirmWords.isYes(request)) {
        final action = state.pending.first;
        state = state.copyWith(pending: const []);
        await _run(action);
        return;
      }
      if (LeslyConfirmWords.isNo(request)) {
        state = state.copyWith(pending: const []);
        await _say(_isFilipino() ? 'Sige, hindi ko itutuloy.' : 'Okay, I left it as it is.');
        _scheduleAutoClose();
        return;
      }
    }

    state = state.copyWith(phase: LeslyPhase.thinking, pending: const [], clearNotice: true);
    AgentReply reply;
    try {
      reply = await _agent.respond(request);
    } catch (e) {
      reply = AgentReply(
        ApiErrorMapper.message(e, fallbackEn: 'Sorry, something went wrong. Please try again.'),
      );
    }
    if (!mounted) return;
    state = state.copyWith(reply: reply);

    // Lesly takes the customer there herself.
    if (reply.links.isNotEmpty) _openRoute(reply.links.first.route);

    final autoRun = reply.actions.where((a) => a.autoRun).toList();
    final needsYes = reply.actions.where((a) => !a.autoRun).toList();

    await _say(reply.text);
    for (final action in autoRun) {
      if (action.confirmOnScreen) {
        // The summary opens underneath: step aside so its buttons can be
        // tapped. Not awaited, it only completes once the customer answers it.
        await close();
        unawaited(_handOver(action));
        return;
      }
      await _run(action, announce: false);
    }

    if (needsYes.isNotEmpty) {
      state = state.copyWith(pending: needsYes);
      await _say(
        _isFilipino()
            ? '${needsYes.first.detail} Itutuloy ko ba?'
            : '${needsYes.first.detail} Should I go ahead?',
      );
      await listen();
      return;
    }
    _scheduleAutoClose();
  }

  Future<void> _run(AgentAction action, {bool announce = true}) async {
    state = state.copyWith(phase: LeslyPhase.thinking);
    try {
      final done = await action.execute();
      if (action.changesOrders) _onOrdersChanged?.call();
      if (announce) await _say(done);
    } catch (e) {
      await _say(
        'Sorry, that did not work: ${ApiErrorMapper.message(e, fallbackEn: 'please try again.')}',
      );
    }
    _scheduleAutoClose();
  }

  /// Runs an action that continues on the screen itself, with the panel closed.
  /// Lesly only comes back if it fails.
  Future<void> _handOver(AgentAction action) async {
    try {
      await action.execute();
    } catch (e) {
      if (!mounted) return;
      state = state.copyWith(panelOpen: true);
      await _say(
        'Sorry, that did not work: ${ApiErrorMapper.message(e, fallbackEn: 'please try again.')}',
      );
      _scheduleAutoClose();
    }
  }

  /// Tapping a pending action button counts as "yes".
  Future<void> confirm(AgentAction action) async {
    state = state.copyWith(pending: const []);
    await _voice.stopListening();
    await _run(action);
  }

  Future<void> _say(String text) async {
    if (!mounted) return;
    state = state.copyWith(phase: LeslyPhase.speaking, spoken: text);
    await _ensureVoice();
    await _voice.speak(text);
    if (!mounted) return;
    if (state.phase == LeslyPhase.speaking) {
      state = state.copyWith(phase: LeslyPhase.idle);
    }
  }

  void _scheduleAutoClose() {
    _autoClose?.cancel();
    if (_typing) return;
    // Like Siri: tuck away a few seconds after the answer.
    _autoClose = Timer(const Duration(seconds: 6), () {
      if (mounted && state.phase == LeslyPhase.idle && state.pending.isEmpty) {
        unawaited(close());
      }
    });
  }

  Future<void> close() async {
    _typing = false;
    _autoClose?.cancel();
    await _voice.stopListening();
    await _voice.stopSpeaking();
    if (!mounted) return;
    state = state.copyWith(
      panelOpen: false,
      phase: LeslyPhase.idle,
      heard: '',
      pending: const [],
      clearReply: true,
      clearSpoken: true,
      wakeListening: false,
    );
    _syncWakeLoop();
  }

  @override
  void dispose() {
    _wakeRestart?.cancel();
    _autoClose?.cancel();
    unawaited(_voice.stopListening());
    unawaited(_voice.stopSpeaking());
    super.dispose();
  }
}

final leslyProvider = StateNotifierProvider<LeslyController, LeslyState>((ref) {
  return LeslyController(
    isFilipino: () => ref.read(appLanguageProvider) == AppLanguage.filipino,
    // The Home banner only loads when Home is built; Lesly sits on top of it.
    onOrdersChanged: () => ref.read(activeOrdersProvider.notifier).loadActiveOrders(),
  );
});
