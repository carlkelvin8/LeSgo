import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lesgo/core/services/lesly/lesly_voice.dart';

class _RecordingTts extends FlutterTts {
  final calls = <Object>[];

  @override
  Future<dynamic> stop() async => calls.add('stop');

  @override
  Future<dynamic> awaitSpeakCompletion(bool awaitCompletion) async => 1;

  @override
  Future<dynamic> setVolume(double volume) async => calls.add(volume);

  @override
  Future<dynamic> setIosAudioCategory(
    IosTextToSpeechAudioCategory category,
    List<IosTextToSpeechAudioCategoryOptions> options, [
    IosTextToSpeechAudioMode mode = IosTextToSpeechAudioMode.defaultMode,
  ]) async => calls.add(category);

  @override
  Future<dynamic> setSharedInstance(bool sharedSession) async =>
      calls.add(sharedSession ? 'activate' : 'deactivate');

  @override
  Future<dynamic> speak(String text, {bool focus = false}) async {
    calls.add(text);
    return 1;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('iOS returns to playback before every Lesly reply', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    final tts = _RecordingTts();
    final voice = LeslyVoice(tts: tts);

    await voice.speak('Hi there.');
    await voice.speak('How can I help?');

    const audioSetup = [
      'stop',
      1.0,
      IosTextToSpeechAudioCategory.playback,
      'activate',
    ];
    expect(tts.calls, [
      ...audioSetup,
      'Hi there.',
      ...audioSetup,
      'How can I help?',
    ]);
  });

  group('Android Lesly voice', () {
    const channel = MethodChannel('com.lesgo.app/lesly_audio');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

    setUp(() => debugDefaultTargetPlatformOverride = TargetPlatform.android);
    tearDown(() {
      debugDefaultTargetPlatformOverride = null;
      messenger.setMockMethodCallHandler(channel, null);
    });

    test(
      'a stopped boosted reply does not restart through normal TTS',
      () async {
        final started = Completer<int>();
        final done = Completer<bool>();
        var stopped = false;
        messenger.setMockMethodCallHandler(channel, (call) async {
          if (call.method == 'speak') {
            expect(call.arguments['text'], 'Hi there.');
            started.complete(call.arguments['id'] as int);
            return done.future;
          }
          expect(call.method, 'stop');
          expect(call.arguments, await started.future);
          stopped = true;
          done.complete(false);
          return null;
        });
        final tts = _RecordingTts();
        final voice = LeslyVoice(tts: tts);

        final reply = voice.speak('Hi there.');
        await started.future;
        await voice.stopSpeaking();
        await reply;

        expect(stopped, isTrue);
        expect(tts.calls, ['stop', 'stop']);
      },
    );

    test('uses normal TTS when Android cannot boost the reply', () async {
      messenger.setMockMethodCallHandler(channel, (_) async {
        throw PlatformException(code: 'speech_format');
      });
      final tts = _RecordingTts();

      await LeslyVoice(tts: tts).speak('Hi there.');

      expect(tts.calls, ['stop', 'stop', 1.0, 'Hi there.']);
    });
  });
}
