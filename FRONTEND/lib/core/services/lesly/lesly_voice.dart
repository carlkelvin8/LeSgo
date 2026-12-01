import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

/// Lesly's ears and voice: on-device speech recognition and text-to-speech.
///
/// One recogniser is shared by the wake-word loop and by normal listening, so
/// every listen first stops whatever was running.
class LeslyVoice {
  LeslyVoice({SpeechToText? speech, FlutterTts? tts})
    : _speech = speech ?? SpeechToText(),
      _tts = tts ?? FlutterTts();

  final SpeechToText _speech;
  final FlutterTts _tts;

  bool _ready = false;
  bool _ttsReady = false;
  String _localeId = 'en_US';

  /// Called when the recogniser stops on its own ("done"/"notListening").
  VoidCallback? onStopped;

  /// Called with a recogniser error; [permanent] means do not retry.
  void Function(String message, {required bool permanent})? onError;

  bool get isAvailable => _ready;
  bool get isListening => _speech.isListening;

  /// Asks for microphone and speech permission the first time.
  Future<bool> initialize({required bool filipino}) async {
    _localeId = filipino ? 'fil_PH' : 'en_US';
    if (!_ready) {
      try {
        _ready = await _speech.initialize(
          onStatus: (status) {
            if (status == SpeechToText.doneStatus ||
                status == SpeechToText.notListeningStatus) {
              onStopped?.call();
            }
          },
          onError: (SpeechRecognitionError e) {
            onError?.call(e.errorMsg, permanent: e.permanent && _isPermissionError(e.errorMsg));
          },
        );
      } catch (e) {
        debugPrint('Lesly speech init failed: $e');
        _ready = false;
      }
      if (_ready) {
        final locales = await _speech.locales();
        final wanted = filipino ? ['fil_PH', 'tl_PH', 'en_PH'] : ['en_US', 'en_PH'];
        for (final id in wanted) {
          if (locales.any((l) => l.localeId == id)) {
            _localeId = id;
            break;
          }
        }
      }
    }
    await _initTts(filipino: filipino);
    return _ready;
  }

  static bool _isPermissionError(String msg) =>
      msg.contains('permission') || msg.contains('not_allowed') || msg.contains('denied');

  Future<void> _initTts({required bool filipino}) async {
    if (_ttsReady) return;
    _ttsReady = true;
    try {
      await _tts.awaitSpeakCompletion(true);
      if (defaultTargetPlatform == TargetPlatform.iOS) {
        // Play through the speaker and keep the mic usable right after speaking.
        await _tts.setSharedInstance(true);
        await _tts.setIosAudioCategory(
          IosTextToSpeechAudioCategory.playAndRecord,
          [
            IosTextToSpeechAudioCategoryOptions.defaultToSpeaker,
            IosTextToSpeechAudioCategoryOptions.allowBluetooth,
            IosTextToSpeechAudioCategoryOptions.allowBluetoothA2DP,
          ],
          IosTextToSpeechAudioMode.voicePrompt,
        );
      }
      await _tts.setLanguage(filipino ? 'fil-PH' : 'en-US');
      await _tts.setSpeechRate(defaultTargetPlatform == TargetPlatform.iOS ? 0.52 : 0.95);
      await _tts.setPitch(1.05);
      await _pickNaturalVoice(filipino: filipino);
    } catch (e) {
      debugPrint('Lesly TTS setup failed: $e');
    }
  }

  /// Prefers the device's best-sounding female voice (Siri-like on iOS).
  Future<void> _pickNaturalVoice({required bool filipino}) async {
    final raw = await _tts.getVoices;
    if (raw is! List) return;
    final voices = [
      for (final v in raw)
        if (v is Map) v.map((k, val) => MapEntry('$k', '$val')),
    ];
    final locales = filipino ? ['fil-PH', 'en-US'] : ['en-US', 'en-GB', 'en-AU'];
    const preferred = ['Ava', 'Samantha', 'Zoe', 'Allison', 'Susan', 'Karen', 'Serena'];
    Map<String, String>? pick;
    for (final locale in locales) {
      final inLocale = voices.where((v) => v['locale'] == locale).toList();
      if (inLocale.isEmpty) continue;
      int score(Map<String, String> v) {
        final name = v['name'] ?? '';
        final quality = '${v['quality'] ?? ''}${v['identifier'] ?? ''}'.toLowerCase();
        var s = 0;
        if (quality.contains('premium')) s += 4;
        if (quality.contains('enhanced')) s += 3;
        final p = preferred.indexWhere(name.contains);
        if (p >= 0) s += 10 - p;
        if ((v['gender'] ?? '').toLowerCase() == 'female') s += 2;
        return s;
      }

      inLocale.sort((a, b) => score(b).compareTo(score(a)));
      pick = inLocale.first;
      break;
    }
    if (pick != null && pick['name'] != null && pick['locale'] != null) {
      await _tts.setVoice({'name': pick['name']!, 'locale': pick['locale']!});
    }
  }

  /// Listens once. [onWords] gets partial and final text; [isFinal] marks the end.
  Future<void> listen({
    required void Function(String words, {required bool isFinal}) onWords,
    Duration listenFor = const Duration(seconds: 15),
    Duration pauseFor = const Duration(seconds: 3),
  }) async {
    if (!_ready) return;
    if (_speech.isListening) await _speech.stop();
    // Never start the recogniser while Lesly is still talking, and let the
    // audio route switch from speaker output back to the microphone.
    await _tts.stop();
    await Future<void>.delayed(const Duration(milliseconds: 250));
    await _speech.listen(
      onResult: (SpeechRecognitionResult r) =>
          onWords(r.recognizedWords, isFinal: r.finalResult),
      listenOptions: SpeechListenOptions(
        localeId: _localeId,
        listenFor: listenFor,
        pauseFor: pauseFor,
        partialResults: true,
        cancelOnError: true,
        listenMode: ListenMode.dictation,
      ),
    );
  }

  Future<void> stopListening() async {
    if (_speech.isListening) await _speech.cancel();
  }

  Future<void> speak(String text) async {
    final clean = text
        .replaceAll('•', '')
        .replaceAllMapped(
          RegExp(r'₱\s?([\d,]+(?:\.\d+)?)'),
          (m) => '${m[1]} pesos',
        )
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (clean.isEmpty) return;
    try {
      await _tts.stop();
      await _tts.speak(clean);
    } catch (e) {
      debugPrint('Lesly could not speak: $e');
    }
  }

  Future<void> stopSpeaking() async {
    try {
      await _tts.stop();
    } catch (_) {}
  }
}
