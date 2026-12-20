import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';

/// Plays Lesly's replies and support chat read-aloud through the same path.
class LeslyPlayback {
  LeslyPlayback(this._tts);

  static const _android = MethodChannel('com.lesgo.app/lesly_audio');
  static int _sequence = 0;

  final FlutterTts _tts;
  int? _activeRequest;

  bool get _isAndroid =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<bool> speak(
    String text, {
    String? locale,
    String? voice,
    double? rate,
    double? pitch,
  }) async {
    final previous = _activeRequest;
    final request = ++_sequence;
    _activeRequest = request;
    try {
      if (_isAndroid) {
        try {
          await _stopAndroid(previous);
          await _tts.stop();
          if (_activeRequest != request || _sequence != request) return false;
          return await _android.invokeMethod<bool>('speak', {
                'id': request,
                'text': text,
                if (locale != null) 'locale': locale,
                if (voice != null) 'voice': voice,
                if (rate != null) 'rate': rate,
                if (pitch != null) 'pitch': pitch,
              }) ??
              false;
        } on PlatformException catch (error) {
          debugPrint('Lesly Android playback failed: ${error.code}');
        } on MissingPluginException {
          // A host without the Android channel can still use device speech.
        }
        if (_activeRequest != request || _sequence != request) return false;
      }

      await _tts.stop();
      await _tts.awaitSpeakCompletion(true);
      await _tts.setVolume(1.0);
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.iOS) {
        // Recognition changes and deactivates the shared audio session.
        await _tts.setIosAudioCategory(
          IosTextToSpeechAudioCategory.playback,
          [],
        );
        await _tts.setSharedInstance(true);
      }
      if (_activeRequest != request || _sequence != request) return false;
      return await _tts.speak(text) == 1;
    } finally {
      if (_activeRequest == request) _activeRequest = null;
    }
  }

  Future<void> stop() async {
    final request = _activeRequest;
    _activeRequest = null;
    if (_isAndroid) {
      await _stopAndroid(request);
      if (request != null && _sequence != request) return;
    }
    await _tts.stop();
  }

  Future<void> _stopAndroid(int? request) async {
    if (request == null) return;
    try {
      await _android.invokeMethod<void>('stop', request);
    } on MissingPluginException {
      // The request may be using device speech instead.
    }
  }
}
