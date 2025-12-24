import 'package:flutter/foundation.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:flutter_tts/flutter_tts.dart';
import 'package:translator/translator.dart';
import 'package:permission_handler/permission_handler.dart';

// Isolate helper for text cleaning
String _cleanResponseInIsolate(String response) {
  return response
      .replaceAll(RegExp(r'\*\*\*(.+?)\*\*\*'), r'$1')
      .replaceAll(RegExp(r'\*\*(.+?)\*\*'), r'$1')
      .replaceAll(RegExp(r'\*(.+?)\*'), r'$1')
      .replaceAll(RegExp(r'__(.+?)__'), r'$1')
      .replaceAll(RegExp(r'_(.+?)_'), r'$1')
      .replaceAll(RegExp(r'^#{1,6}\s+', multiLine: true), '')
      .replaceAll(RegExp(r'^[-*_]{3,}\s*$', multiLine: true), '')
      .replaceAll(RegExp(r'\|'), '')
      .replaceAll(RegExp(r'^[:\-\s]+$', multiLine: true), '')
      .replaceAll(RegExp(r'\n{3,}'), '\n\n')
      .replaceAll(RegExp(r' {2,}'), ' ')
      .replaceAll(RegExp(r'\$\d+'), 'Section')
      .replaceAll(RegExp(r'\[X\]|\[Y\]|\[Z\]|\[Number\]', caseSensitive: false), '')
      .trim();
}

String _injectSectionNumbers(String response, String matchingLaws) {
  final sectionPattern = RegExp(r'BNS Section Number:\s*(Sec\.\s*\d+)', multiLine: true);
  final matches = sectionPattern.allMatches(matchingLaws);
  final sections = matches.map((m) => m.group(1)!).toList();
  
  if (sections.isEmpty) return response;
  
  var result = response;
  int sectionIndex = 0;
  
  final replacementPattern = RegExp(r'^(\s*-\s*)Section(\s*-)', multiLine: true);
  result = result.replaceAllMapped(replacementPattern, (match) {
    if (sectionIndex < sections.length) {
      final section = sections[sectionIndex];
      sectionIndex++;
      return '${match.group(1)}$section${match.group(2)}';
    }
    return match.group(0)!;
  });
  
  return result;
}

class SpeechService {
  final stt.SpeechToText _speechToText = stt.SpeechToText();
  final FlutterTts _flutterTts = FlutterTts();
  final GoogleTranslator translator = GoogleTranslator();
  
  bool _speechEnabled = false;
  bool get isSpeechEnabled => _speechEnabled;
  
  VoidCallback? _completionHandler;

  Future<void> initialize() async {
    // Request permissions with error handling
    try {
      await Permission.microphone.request();
      await Permission.storage.request();
    } catch (e) {
      print('⚠️ Permission request failed: $e');
    }

    // Initialize speech-to-text
    try {
      _speechEnabled = await _speechToText.initialize(
        onError: (error) => print('❌ Speech recognition error: $error'),
        onStatus: (status) => print('📊 Speech status: $status'),
      );
      if (_speechEnabled) {
        print('✅ Speech-to-Text initialized (FREE - no API key needed)');
        final locales = await _speechToText.locales();
        print('📍 Available locales: ${locales.length}');
      } else {
        print('❌ Speech-to-Text not available on this device');
      }
    } catch (e) {
      print('⚠️ Speech-to-Text initialization failed: $e');
      _speechEnabled = false;
    }

    // Initialize text-to-speech with completion handler
    try {
      await _flutterTts.setLanguage('en-US');
      await _flutterTts.setSpeechRate(0.5);
      await _flutterTts.setVolume(1.0);
      await _flutterTts.setPitch(1.0);
      
      // Check if TTS is available
      try {
        final engines = await _flutterTts.getEngines;
        print('📢 Available TTS engines: $engines');
        
        final voices = await _flutterTts.getVoices;
        print('🎤 Available voices: ${voices?.length ?? 0}');
      } catch (e) {
        print('⚠️ Could not query TTS engines: $e');
      }
      
      // Set completion handler
      _flutterTts.setCompletionHandler(() {
        print('✅ TTS completed');
        _completionHandler?.call();
      });
      
      print('✅ Text-to-Speech initialized (FREE - uses device voice)');
    } catch (e) {
      print('⚠️ Text-to-Speech initialization failed: $e');
    }

    print('✅ Translation service ready (FREE - no API key needed)');
  }

  Future<void> startListening({
    required Function(String) onResult,
    required Function() onError,
  }) async {
    if (!_speechEnabled) {
      print('❌ Speech recognition not available');
      onError();
      return;
    }

    final micStatus = await Permission.microphone.status;
    if (!micStatus.isGranted) {
      print('❌ Microphone permission not granted');
      final result = await Permission.microphone.request();
      if (!result.isGranted) {
        onError();
        return;
      }
      print('✅ Microphone permission granted');
    }

    try {
      final locales = await _speechToText.locales();
      String? localeId;
      
      if (locales.isNotEmpty) {
        final enLocale = locales.firstWhere(
          (locale) => locale.localeId.startsWith('en'),
          orElse: () => locales.first,
        );
        localeId = enLocale.localeId;
        print('🌐 Using locale: $localeId');
      }

      print('🎤 Starting to listen... Speak clearly into the microphone');
      await _speechToText.listen(
        onResult: (result) {
          print('🎤 Got result - Final: ${result.finalResult}, Words: "${result.recognizedWords}"');
          onResult(result.recognizedWords);
          if (result.recognizedWords.isNotEmpty) {
            print('✅ Updated text field: "${result.recognizedWords}"');
          }
        },
        localeId: localeId,
        listenFor: const Duration(seconds: 60),
        pauseFor: const Duration(seconds: 5),
        partialResults: true,
        onSoundLevelChange: (level) {
          if (level > 0.1) {
            print('🔊 Sound detected: $level');
          }
        },
        listenMode: stt.ListenMode.dictation,
        cancelOnError: false,
        listenOptions: stt.SpeechListenOptions(
          onDevice: false,
          listenMode: stt.ListenMode.dictation,
          cancelOnError: false,
        ),
      );
      
      print('✅ Speech recognition started - speak now!');
    } catch (e) {
      print('❌ Error starting speech recognition: $e');
      onError();
    }
  }

  Future<void> stopListening() async {
    if (_speechToText.isListening) {
      await _speechToText.stop();
    }
  }

  bool get isListening => _speechToText.isListening;

  void setCompletionHandler(VoidCallback handler) {
    _completionHandler = handler;
  }

  Future<void> speak(String text, String lang) async {
    try {
      String ttsLang = lang;
      if (lang == 'hi') ttsLang = 'hi-IN';
      else if (lang == 'ta') ttsLang = 'ta-IN';
      else if (lang == 'gu') ttsLang = 'gu-IN';
      else ttsLang = 'en-US';
      
      print('🔊 Starting TTS - Language: $ttsLang, Text length: ${text.length} chars');
      
      await _flutterTts.setLanguage(ttsLang);
      await _flutterTts.setSpeechRate(0.5);
      await _flutterTts.setVolume(1.0); // Max volume
      await _flutterTts.setPitch(1.0);
      
      // Add started handler
      _flutterTts.setStartHandler(() {
        print('🎙️ TTS started speaking');
      });
      
      // Add error handler
      _flutterTts.setErrorHandler((msg) {
        print('❌ TTS error: $msg');
        _completionHandler?.call();
      });
      
      final result = await _flutterTts.speak(text);
      if (result == 1) {
        print('✅ TTS speak command successful');
      } else {
        print('⚠️ TTS speak command returned: $result');
      }
    } catch (e) {
      print('❌ Text-to-Speech error: $e');
      _completionHandler?.call();
    }
  }

  Future<void> stopSpeaking() async {
    try {
      await _flutterTts.stop();
      print('⏸️ TTS stopped');
    } catch (e) {
      print('Error stopping TTS: $e');
    }
  }

  Future<String> translateText(String text, String targetLanguage) async {
    try {
      final translation = await translator.translate(text, to: targetLanguage);
      return translation.text;
    } catch (e) {
      print('Translation error: $e');
      return text;
    }
  }

  Future<String> detectLanguage(String text) async {
    if (text == '') return 'en';
    
    try {
      if (text.contains(RegExp(r'[\u0900-\u097F]'))) return 'hi';
      if (text.contains(RegExp(r'[\u0B80-\u0BFF]'))) return 'ta';
      if (text.contains(RegExp(r'[\u0B00-\u0B7F]'))) return 'or';
      if (text.contains(RegExp(r'[\u0A80-\u0AFF]'))) return 'gu';
      return 'en';
    } catch (e) {
      print('Language detection error: $e');
      return 'en';
    }
  }

  Future<String> cleanResponse(String response) async {
    return await compute(_cleanResponseInIsolate, response);
  }

  String injectSectionNumbers(String response, String matchingLaws) {
    return _injectSectionNumbers(response, matchingLaws);
  }
}
