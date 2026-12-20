import 'dart:async';

import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/app_logger.dart';

/// Plays the alarm sound. The real one is [JustAudioAlarmPlayer]; tests swap
/// in a fake through [OrderSoundAlertService.createPlayer].
abstract class OrderAlarmPlayer {
  /// One-time setup before the first sound (audio session, volume stream).
  Future<void> prepare();

  /// Starts [asset] and returns as soon as it is playing. It must not wait
  /// for the sound to end: a looping alarm never ends on its own.
  Future<void> start({required String asset, required double volume, required bool loop});

  Future<void> stop();
  Future<void> setVolume(double volume);
  Future<void> dispose();
}

/// The alarm on a real phone.
///
/// The audio session is set up as a ringtone, not as music: on iPhone the
/// default session is muted by the silent switch, and on Android the default
/// stream is the media volume, which riders and merchants often keep at zero.
/// Either way the booking alarm used to be silent.
class JustAudioAlarmPlayer implements OrderAlarmPlayer {
  final AudioPlayer _player = AudioPlayer();

  @override
  Future<void> prepare() async {
    final session = await AudioSession.instance;
    await session.configure(
      const AudioSessionConfiguration(
        avAudioSessionCategory: AVAudioSessionCategory.playback,
        avAudioSessionCategoryOptions: AVAudioSessionCategoryOptions.duckOthers,
        avAudioSessionMode: AVAudioSessionMode.defaultMode,
        androidAudioAttributes: AndroidAudioAttributes(
          contentType: AndroidAudioContentType.sonification,
          usage: AndroidAudioUsage.notificationRingtone,
        ),
        androidAudioFocusGainType: AndroidAudioFocusGainType.gainTransientMayDuck,
      ),
    );
  }

  @override
  Future<void> start({required String asset, required double volume, required bool loop}) async {
    await _player.setVolume(volume);
    await _player.setLoopMode(loop ? LoopMode.one : LoopMode.off);
    await _player.setAsset(asset);
    // play() completes only when playback stops; awaiting it blocked every
    // caller (the order banner was never shown while the alarm looped).
    unawaited(_player.play().catchError((Object e) {
      AppLogger.error('Order alarm playback stopped with an error', e);
    }));
  }

  @override
  Future<void> stop() async {
    await _player.stop();
    await _player.setLoopMode(LoopMode.off);
  }

  @override
  Future<void> setVolume(double volume) => _player.setVolume(volume);

  @override
  Future<void> dispose() => _player.dispose();
}

/// The new-order / new-booking alarm for merchants and riders, with the
/// merchant's sound settings.
///
/// Alerts can arrive from several places at once (a push in the foreground
/// and the merchant's order polling). They are handled one at a time, and a
/// second alert while the alarm is already ringing leaves it ringing instead
/// of cutting it off and restarting it.
class OrderSoundAlertService {
  static OrderSoundAlertService _instance = OrderSoundAlertService._();

  factory OrderSoundAlertService() => _instance;

  OrderSoundAlertService._();

  /// How the player is made; replaced in tests.
  @visibleForTesting
  static OrderAlarmPlayer Function() createPlayer = JustAudioAlarmPlayer.new;

  /// A fresh service for each test.
  @visibleForTesting
  static void resetForTest() => _instance = OrderSoundAlertService._();

  OrderAlarmPlayer? _player;
  SharedPreferences? _prefs;
  Future<void>? _initializing;
  Future<void> _lastCommand = Future.value();
  bool _isLooping = false;
  Timer? _vibrationTimer;

  static const String _soundEnabledKey = 'order_sound_enabled';
  static const String _soundVolumeKey = 'order_sound_volume';
  static const String _selectedSoundKey = 'order_sound_selected';
  static const String _vibrationEnabledKey = 'order_vibration_enabled';
  static const String _loopingEnabledKey = 'order_sound_looping_enabled';

  static const Map<String, String> availableSounds = {
    'bell': 'assets/sounds/order_bell.wav',
    'chime': 'assets/sounds/order_chime.wav',
    'ping': 'assets/sounds/order_ping.wav',
    'notification': 'assets/sounds/order_notification.wav',
  };

  bool get isInitialized => _prefs != null && _player != null;

  /// Whether the alarm is ringing until someone acknowledges it.
  bool get isLooping => _isLooping;

  /// Safe to call from many places at once: the setup runs once.
  Future<void> initialize() => _initializing ??= _initialize();

  Future<void> _initialize() async {
    try {
      _prefs = await SharedPreferences.getInstance();
      final player = createPlayer();
      try {
        await player.prepare();
      } catch (e) {
        // The sound can still play without the session settings.
        AppLogger.error('Could not set up the order alarm audio session', e);
      }
      _player = player;
    } catch (e) {
      _initializing = null; // let a later call try again
      AppLogger.error('Failed to initialize OrderSoundAlertService', e);
    }
  }

  /// Runs [command] after the ones before it, so alerts and stops from
  /// different callers never interleave on the one player.
  Future<void> _serial(Future<void> Function() command) {
    final next = _lastCommand.then((_) => command());
    // A failed command reaches its caller but does not jam the ones after it.
    _lastCommand = next.catchError((Object _) {});
    return next;
  }

  // ── Settings ───────────────────────────────────────────────────────────

  Future<void> setSoundEnabled(bool enabled) async {
    await initialize();
    await _prefs?.setBool(_soundEnabledKey, enabled);
    if (!enabled) await stopSound();
  }

  /// On unless the merchant turned it off.
  bool getSoundEnabled() => _prefs?.getBool(_soundEnabledKey) ?? true;

  Future<void> setVolume(double volume) async {
    await initialize();
    final clamped = volume.clamp(0.0, 1.0).toDouble();
    await _prefs?.setDouble(_soundVolumeKey, clamped);
    await _player?.setVolume(clamped);
  }

  double getVolume() => _prefs?.getDouble(_soundVolumeKey) ?? 1.0;

  Future<void> setSelectedSound(String soundKey) async {
    if (!availableSounds.containsKey(soundKey)) {
      AppLogger.error('Invalid sound key: $soundKey');
      return;
    }
    await initialize();
    await _prefs?.setString(_selectedSoundKey, soundKey);
  }

  String getSelectedSound() {
    final selected = _prefs?.getString(_selectedSoundKey);
    return availableSounds.containsKey(selected) ? selected! : 'bell';
  }

  Future<void> setVibrationEnabled(bool enabled) async {
    await initialize();
    await _prefs?.setBool(_vibrationEnabledKey, enabled);
  }

  bool getVibrationEnabled() => _prefs?.getBool(_vibrationEnabledKey) ?? true;

  Future<void> setLoopingEnabled(bool enabled) async {
    await initialize();
    await _prefs?.setBool(_loopingEnabledKey, enabled);
  }

  bool getLoopingEnabled() => _prefs?.getBool(_loopingEnabledKey) ?? true;

  Future<void> resetToDefaults() async {
    await initialize();
    for (final key in [
      _soundEnabledKey,
      _soundVolumeKey,
      _selectedSoundKey,
      _vibrationEnabledKey,
      _loopingEnabledKey,
    ]) {
      await _prefs?.remove(key);
    }
  }

  // ── Alarm ──────────────────────────────────────────────────────────────

  /// Rings for a new order or booking, until [acknowledgeOrderAlert] (when
  /// looping is on). Returns once the sound has started, never later.
  Future<void> playOrderAlert({bool useVibration = true}) async {
    await initialize();
    if (!getSoundEnabled()) {
      AppLogger.debug('Order sound alerts are disabled');
      return;
    }
    await _serial(() => _start(useVibration: useVibration, restart: false));
  }

  /// Plays the selected sound once from the settings screen.
  Future<void> testSound() async {
    await initialize();
    await _serial(() => _start(useVibration: false, restart: true, loop: false));
  }

  Future<void> _start({required bool useVibration, required bool restart, bool? loop}) async {
    final player = _player;
    if (player == null) return;
    if (_isLooping && !restart) return; // already ringing: keep it going

    final shouldLoop = loop ?? getLoopingEnabled();
    final asset = availableSounds[getSelectedSound()]!;
    try {
      await player.stop();
      await player.start(asset: asset, volume: getVolume(), loop: shouldLoop);
      _isLooping = shouldLoop;
      if (shouldLoop && useVibration && getVibrationEnabled()) _startVibrationPattern();
      AppLogger.debug('Playing order alert: $asset (looping: $shouldLoop)');
    } catch (e) {
      _isLooping = false;
      _stopVibrationPattern();
      AppLogger.error('Failed to play order alert sound', e);
      rethrow;
    }
  }

  Future<void> stopSound() async {
    if (_initializing == null) return; // nothing was ever played
    await initialize();
    await _serial(() async {
      _stopVibrationPattern();
      _isLooping = false;
      await _player?.stop();
    });
  }

  /// The merchant or rider has seen the order: stop ringing.
  Future<void> acknowledgeOrderAlert() => stopSound();

  void _startVibrationPattern() {
    _stopVibrationPattern();
    HapticFeedback.heavyImpact();
    _vibrationTimer = Timer.periodic(
      const Duration(seconds: 2),
      (_) => HapticFeedback.heavyImpact(),
    );
  }

  void _stopVibrationPattern() {
    _vibrationTimer?.cancel();
    _vibrationTimer = null;
  }

  Future<void> dispose() async {
    _stopVibrationPattern();
    _isLooping = false;
    await _player?.dispose();
    _player = null;
    _initializing = null;
  }
}
