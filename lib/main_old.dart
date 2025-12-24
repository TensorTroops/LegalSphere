// ignore_for_file: deprecated_member_use, empty_catches

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart'; // For compute()
import 'package:flutter_native_splash/flutter_native_splash.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:image_picker/image_picker.dart';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_gemini/flutter_gemini.dart';
import 'dart:math';
import 'package:translator/translator.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:record/record.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:audioplayers/audioplayers.dart';
import 'dart:async';
import 'package:flutter_dotenv/flutter_dotenv.dart';

// Isolate helper functions (must be top-level)
List<Map<String, dynamic>> _parseJsonInIsolate(String jsonString) {
  final parsed = json.decode(jsonString) as List;
  return parsed.map((item) => item as Map<String, dynamic>).toList();
}

// Cosine similarity computation in isolate
Map<String, dynamic> _computeSimilaritiesInIsolate(Map<String, dynamic> params) {
  final queryVector = params['queryVector'] as List<num>;
  final documentVectors = params['documentVectors'] as List<List<num>>;
  
  double _cosineSimilarity(List<num> vec1, List<num> vec2) {
    double dotProduct = 0.0;
    double normA = 0.0;
    double normB = 0.0;

    for (int i = 0; i < vec1.length; i++) {
      dotProduct += vec1[i] * vec2[i];
      normA += vec1[i] * vec1[i];
      normB += vec2[i] * vec2[i];
    }

    normA = sqrt(normA);
    normB = sqrt(normB);

    if (normA == 0.0 || normB == 0.0) return 0.0;
    return dotProduct / (normA * normB);
  }
  
  double highestSimilarity = -10000;
  double sHighestsimilarity = -10000;
  int bestMatchIndex = -1;
  int sBestmatchindex = -1;
  int tBestmatchindex = -1;

  for (int i = 0; i < documentVectors.length; i++) {
    if (documentVectors[i].isEmpty) continue;
    
    double similarity = _cosineSimilarity(queryVector, documentVectors[i]);
    if (similarity > highestSimilarity) {
      sHighestsimilarity = highestSimilarity;
      highestSimilarity = similarity;
      tBestmatchindex = sBestmatchindex;
      sBestmatchindex = bestMatchIndex;
      bestMatchIndex = i;
    } else if (similarity > sHighestsimilarity) {
      sHighestsimilarity = similarity;
      tBestmatchindex = sBestmatchindex;
      sBestmatchindex = i;
    }
  }

  return {
    'bestMatchIndex': bestMatchIndex,
    'sBestmatchindex': sBestmatchindex,
    'tBestmatchindex': tBestmatchindex,
  };
}

// Regex cleaning in isolate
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
      // Remove placeholder patterns like $1, $2, [X], [Y], etc.
      .replaceAll(RegExp(r'\$\d+'), 'Section')
      .replaceAll(RegExp(r'\[X\]|\[Y\]|\[Z\]|\[Number\]', caseSensitive: false), '')
      .trim();
}

// Extract section numbers from matching laws and inject into response if missing
String _injectSectionNumbers(String response, String matchingLaws) {
  // Extract all section numbers from matching laws
  final sectionPattern = RegExp(r'BNS Section Number:\s*(Sec\.\s*\d+)', multiLine: true);
  final matches = sectionPattern.allMatches(matchingLaws);
  final sections = matches.map((m) => m.group(1)!).toList();
  
  if (sections.isEmpty) return response;
  
  // Replace "- Section -" or "- Section" with actual section numbers
  var result = response;
  int sectionIndex = 0;
  
  // Pattern to find "- Section -" or "- Section" at the start of applicable laws section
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

Future<void> main() async {
  WidgetsBinding widgetsBinding = WidgetsFlutterBinding.ensureInitialized();
  FlutterNativeSplash.preserve(widgetsBinding: widgetsBinding);
  
  // Load environment variables
  try {
    await dotenv.load(fileName: ".env");
    print('✅ Environment variables loaded successfully');
  } catch (e) {
    print('⚠️ Could not load .env file: $e');
  }
  
  // Initialize Gemini with the API key from .env
  try {
    final geminiKey = dotenv.env['GEMINI_API_KEY'] ?? '';
    if (geminiKey.isNotEmpty) {
      Gemini.init(apiKey: geminiKey);
      print('✅ Gemini API initialized successfully');
    } else {
      print('⚠️ GEMINI_API_KEY not found in .env file');
    }
  } catch (e) {
    print('⚠️ Gemini API initialization failed: $e');
    print('📌 Image analysis and embeddings will be unavailable.');
  }

  runApp(const MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'LegalSphere',
      theme: ThemeData(
        scaffoldBackgroundColor: Colors.grey[900],
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepPurple),
        useMaterial3: true,
      ),
      debugShowCheckedModeBanner: false,
      home: const ChatScreen(),
    );
  }
}

class ChatScreen extends StatefulWidget {
  const ChatScreen({super.key});

  @override
  State<ChatScreen> createState() => _ChatScreenState();
}
class CustomRecordingWaveWidget extends StatefulWidget {
  const CustomRecordingWaveWidget({super.key});

  @override
  State<CustomRecordingWaveWidget> createState() => _RecordingWaveWidgetState();
}

class _RecordingWaveWidgetState extends State<CustomRecordingWaveWidget> {
  final List<double> _heights = [0.05, 0.07, 0.1, 0.07, 0.05];
  Timer? _timer;

  @override
  void initState() {
    _startAnimating();
    super.initState();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _startAnimating() {
    _timer = Timer.periodic(const Duration(milliseconds: 150), (timer) {
      setState(() {
        _heights.add(_heights.removeAt(0));
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.1,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: _heights.map((height) {
          return AnimatedContainer(
            duration: const Duration(milliseconds: 300),
            width: 20,
            height: MediaQuery.sizeOf(context).height * height,
            margin: const EdgeInsets.only(right: 10),
            decoration: BoxDecoration(
              color: Colors.blue,
              borderRadius: BorderRadius.circular(50),
            ),
          );
        }).toList(),
      ),
    );
  }
}

class CustomRecordingButton extends StatelessWidget {
  const CustomRecordingButton({
    super.key,
    required this.isRecording,
    required this.onPressed,
  });

  final bool isRecording;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      height: 50,
      width: 50,
      duration: const Duration(milliseconds: 300),
      decoration: BoxDecoration(
        color: isRecording ? Colors.red : Colors.blue,
        shape: BoxShape.circle,
      ),
      child: InkWell(
        onTap: onPressed,
        child: Center( // Ensures the icon is centered
          child: Icon(
            isRecording ? Icons.stop : Icons.mic,
            color: Colors.white,
            size: 20, // Icon size
          ),
        ),
      ),
    );
  }
}

class _ChatScreenState extends State<ChatScreen> {
  final TextEditingController _controller = TextEditingController();
  bool isRecording = false;
  final _record = AudioRecorder();
  final player = AudioPlayer();

  final List<Map<String, dynamic>> _messages = [];
  File? _selectedImage;
  final ImagePicker _picker = ImagePicker();
  List<Map<String, dynamic>> documents = [];
  List<Map<String, dynamic>> filteredDocuments = [];
  List<List<num>> documentVectors = [];

  // FREE Speech-to-Text Service (uses device/browser native API)
  final stt.SpeechToText _speechToText = stt.SpeechToText();
  bool _speechEnabled = false;

  // FREE Translation Service (no API key needed)
  final GoogleTranslator translator = GoogleTranslator();

  // FREE Text-to-Speech Service (uses device native voice)
  final FlutterTts _flutterTts = FlutterTts();

  // Flag to track if APIs are configured
  bool _areApisConfigured = true; // All free services work by default!
  bool _isLoadingEmbeddings = true; // Track embedding generation status

  @override
  void initState() {
    super.initState();
    // Defer heavy initialization until after first frame
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _initializeApp();
    });
  }

  Future<void> _initializeApp() async {
    // Request microphone permissions first
    await requestPermissions();
    
    // Initialize FREE speech-to-text service
    try {
      _speechEnabled = await _speechToText.initialize(
        onError: (error) {
          print('❌ Speech recognition error: $error');
          // Show user-friendly message for timeout errors
          if (error.errorMsg.contains('timeout')) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('Voice input timeout - emulator mic quality issue. Please type your query instead or test on a real device.'),
                    duration: Duration(seconds: 4),
                  ),
                );
              }
            });
          }
        },
        onStatus: (status) => print('📊 Speech status: $status'),
      );
      if (_speechEnabled) {
        print('✅ Speech-to-Text initialized (FREE - no API key needed)');
        // Check available locales
        final locales = await _speechToText.locales();
        print('📍 Available locales: ${locales.length}');
      } else {
        print('❌ Speech-to-Text not available on this device');
      }
    } catch (e) {
      print('⚠️ Speech-to-Text initialization failed: $e');
      _speechEnabled = false;
    }

    // Initialize FREE text-to-speech service
    try {
      await _flutterTts.setLanguage('en-US');
      await _flutterTts.setSpeechRate(0.5);
      await _flutterTts.setVolume(1.0);
      await _flutterTts.setPitch(1.0);
      print('✅ Text-to-Speech initialized (FREE - uses device voice)');
    } catch (e) {
      print('⚠️ Text-to-Speech initialization failed: $e');
    }

    print('✅ Translation service ready (FREE - no API key needed)');

    // Remove splash screen immediately
    FlutterNativeSplash.remove();
    
    // Load embeddings in background without blocking UI
    _loadEmbeddings();
  }

  Future<void> _loadEmbeddings() async {
    setState(() {
      _isLoadingEmbeddings = true;
    });
    
    try {
      final jsonString = await DefaultAssetBundle.of(context).loadString(
          'assets/train.json');
      
      // Parse JSON in background isolate to prevent UI freeze
      documents = await compute(_parseJsonInIsolate, jsonString);
      
      filteredDocuments = documents.where((doc) =>
          doc.containsKey('Description') &&
          doc['Description'] != null).toList();

      print('📚 Loaded ${filteredDocuments.length} legal documents (keyword matching enabled)');
      
      // Skip embedding generation - using keyword matching instead
      // This makes the app load instantly without API calls
      documentVectors = []; // Not needed for keyword matching
        
      setState(() {
        _isLoadingEmbeddings = false;
      });
      print('✅ Legal database ready - using fast keyword search');
    } catch (e) {
      print('⚠️ Warning: Could not load train.json: $e');
      print('📌 The app will run but legal document retrieval will be limited.');
      setState(() {
        documents = [];
        filteredDocuments = [];
        documentVectors = [];
        _isLoadingEmbeddings = false;
      });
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
    if (text == '') {
      return 'en';
    }
    try {
      // Simple language detection based on character ranges
      if (text.contains(RegExp(r'[\u0900-\u097F]'))) return 'hi'; // Hindi
      if (text.contains(RegExp(r'[\u0B80-\u0BFF]'))) return 'ta'; // Tamil
      if (text.contains(RegExp(r'[\u0B00-\u0B7F]'))) return 'or'; // Oriya
      if (text.contains(RegExp(r'[\u0A80-\u0AFF]'))) return 'gu'; // Gujarati
      return 'en'; // Default to English
    } catch (e) {
      print('Language detection error: $e');
      return 'en';
    }
  }

  bool _isLegalQuery(String text) {
    // Remove common greetings and casual messages
    final lowerText = text.toLowerCase().trim();
    
    // Ignore very short messages
    if (lowerText.length < 5) return false;
    
    // Ignore common greetings
    final casualPhrases = ['hi', 'hello', 'hey', 'thanks', 'thank you', 'ok', 'okay', 'bye'];
    if (casualPhrases.contains(lowerText)) return false;
    
    // Check for legal keywords
    final legalKeywords = [
      'law', 'legal', 'crime', 'offense', 'section', 'ipc', 'bns',
      'harassment', 'assault', 'violence', 'abuse', 'threat', 'rape',
      'theft', 'fraud', 'complaint', 'fir', 'police', 'court',
      'rights', 'arrest', 'bail', 'punishment', 'fine', 'imprisonment'
    ];
    
    return legalKeywords.any((keyword) => lowerText.contains(keyword));
  }

  Future<void> _sendMessage(String prompt) async {
    if (_isLoadingEmbeddings) {
      // Show loading message if embeddings not ready
      setState(() {
        _messages.add({
          'sender': 'bot',
          'text': 'Please wait, I\'m still loading legal database... This will only take a moment.',
          'language': 'en',
        });
      });
      return;
    }
    
    final sourceLanguage = await detectLanguage(prompt);

    final translatedPrompt = sourceLanguage != 'en'
        ? await translateText(prompt, 'en')
        : prompt;

    String extractedText = '';
    if (_selectedImage != null) {
      extractedText = await _sendImageToGemini(_selectedImage!);
    }

    setState(() {
      _messages.add({
        'sender': 'user',
        'text': prompt,
        'image': _selectedImage,
      });
      _selectedImage = null;
    });

    // Check if it's a legal query
    final isLegal = _isLegalQuery(translatedPrompt) || extractedText.isNotEmpty;
    
    if (!isLegal) {
      // Handle casual conversation
      final casualResponse = sourceLanguage != 'en'
          ? await translateText(
              "Hello! I'm LegalSphere, your AI legal assistant. I can help you with Indian legal matters, laws, and guidance. Please ask me about any legal issue you're facing.",
              sourceLanguage)
          : "Hello! I'm LegalSphere, your AI legal assistant. I can help you with Indian legal matters, laws, and guidance. Please ask me about any legal issue you're facing.";
      
      setState(() {
        _messages.add({
          'sender': 'bot',
          'text': casualResponse,
          'language': sourceLanguage,
        });
      });
      return;
    }

    setState(() {
      _messages.add({'sender': 'bot', 'text': "Generating Response...."});
    });

    String combinedPrompt = extractedText.isNotEmpty
        ? "$extractedText $translatedPrompt"
        : translatedPrompt;
    
    // If image analysis exists, prepend it for better context
    String fullContext = extractedText.isNotEmpty 
        ? "IMAGE ANALYSIS:\n$extractedText\n\nUSER QUERY: $translatedPrompt"
        : translatedPrompt;

    // Find the best match document using cosine similarity
    final bestMatch = await _getBestMatchingDocument(fullContext);


    final customInstr = '''
    You are a legal advisor specializing in women's safety and Indian law. Analyze the situation and provide guidance using the matching laws below.

    CRITICAL INSTRUCTION FOR SECTION NUMBERS:
    - Each matching law below has a line "BNS Section Number: Sec. XX"
    - You MUST copy that EXACT text (e.g., "Sec. 74", "Sec. 351") into your response
    - DO NOT write just "Section" - you must include the number
    - Look for the line that says "BNS Section Number:" and copy what comes after it

    EXAMPLE OF CORRECT FORMAT:
    If matching law says "BNS Section Number: Sec. 74", your response should say:
    "- Sec. 74 - Assault or use of criminal force..."
    
    If matching law says "BNS Section Number: Sec. 351", your response should say:
    "- Sec. 351 - Criminal intimidation..."

    FORMAT YOUR RESPONSE:
    
    1. APPLICABLE LAWS
    
    - [Write the exact BNS section number here, like Sec. 74] - [Brief description]
    - Punishment: [Punishment details]
    
    - [Write the exact BNS section number here, like Sec. 351] - [Brief description]  
    - Punishment: [Punishment details]
    
    2. FILE COMPLAINT
    
    - Go to nearest police station or women's cell
    - File FIR with incident details
    - Preserve evidence (photos, messages, witnesses)
    
    3. HELPLINES
    
    - Women Helpline: 181
    - Police: 112
    - NCW: 1091
    - Tamil Nadu Women Helpline: 1098
      
    REMEMBER: Copy the section numbers EXACTLY as shown in "BNS Section Number:" lines below. Do not skip the numbers!''';


    final inputToGemini = '''
    
    $customInstr
    
    ${extractedText.isNotEmpty ? '--- IMAGE ANALYSIS ---\n$extractedText\n\n--- USER QUESTION ---\n$translatedPrompt\n' : '--- USER QUESTION ---\n$translatedPrompt\n'}
    
    --- MATCHING LAWS ---
    $bestMatch
    ''';

    final response = await _sendMessageToGemini(inputToGemini);

    // Comprehensive markdown and formatting cleanup (in isolate)
    final cleanedResponse = await compute(_cleanResponseInIsolate, response);
    
    // Inject section numbers if they're missing
    final responseWithSections = _injectSectionNumbers(cleanedResponse, bestMatch);

    final finalResponse = sourceLanguage != 'en'
        ? await translateText(responseWithSections, sourceLanguage)
        : responseWithSections;

    setState(() {
      _messages.removeLast();
    });

    setState(() {
      _messages.add({
        'sender': 'bot',
        'text': finalResponse,
        'language': sourceLanguage,
        'cleanedText': responseWithSections, // Store cleaned English version for TTS
      });
    });

    // TTS removed - will be triggered by speaker icon
  }

  Future<void> texttoVoice(String s, String lang) async {
    try {
      // Set language for TTS
      String ttsLang = lang;
      if (lang == 'hi') ttsLang = 'hi-IN';
      else if (lang == 'ta') ttsLang = 'ta-IN';
      else if (lang == 'gu') ttsLang = 'gu-IN';
      else ttsLang = 'en-US';
      
      await _flutterTts.setLanguage(ttsLang);
      await _flutterTts.speak(s);
    } catch (e) {
      print('Text-to-Speech error: $e');
    }
  }

  Future<String> _sendImageToGemini(File image) async {
    try {
      final result = await Gemini.instance.textAndImage(
        text: '''
        Analyze this image to identify if it shows any form of violence, harassment, assault, or threatening situation affecting women's safety.
        
        Provide a clear, factual description in this EXACT format:
        
        SITUATION: [Describe what is visible - physical actions, gestures, body language, expressions]
        
        ASSESSMENT: [State if this appears to be: Physical Assault, Sexual Harassment, Verbal Abuse, Threatening Behavior, Stalking, Domestic Violence, or None]
        
        CONCERN LEVEL: [High/Medium/Low/None]
        
        KEY INDICATORS: [List specific visible signs like: distress on face, defensive posture, aggressive gesture, invasion of personal space, etc.]
        
        SUGGESTED LEGAL CATEGORY: [If applicable: assault, harassment, sexual abuse, criminal intimidation, domestic violence, or state "General inquiry" if no threat detected]
        
        Keep descriptions factual and focused on visible evidence. Do not make assumptions beyond what is clearly shown.
        ''',
        images: [image.readAsBytesSync()],
      );
      var temp = result?.content?.parts?.last;
      if (temp is TextPart) {
        return temp.text;
      }
      else {
        return '';
      }
    } catch (e) {
      return '';
    }
  }

  Future<List<num>> _embedTextToVector(String text) async {
    int maxTries = 3; // Reduced from 10 to 3 for faster failure
    while (maxTries > 0) {
      try {
        final response = await Gemini.instance.embedContent(text).timeout(
          const Duration(seconds: 5),
          onTimeout: () {
            throw TimeoutException('Embedding request timed out');
          },
        );
        return response!;
      } catch (error) {
        maxTries = maxTries - 1;
        if (maxTries == 0) {
          print('⚠️ Failed to generate embedding after 3 attempts: $error');
        }
      }
    }
    return [];
  }

  Future<void> _selectImage() async {
    try {
      final XFile? pickedImage = await _picker.pickImage(
          source: ImageSource.gallery);
      if (pickedImage != null) {
        setState(() {
          _selectedImage = File(pickedImage.path);
        });
      }
    } catch (e) {
    }
  }

  void _clearSelectedImage() {
    setState(() {
      _selectedImage = null;
    });
  }

  // Find the best match document using keyword matching (fast, no API calls)
  Future<String> _getBestMatchingDocument(String query) async {
    if (filteredDocuments.isEmpty) {
      return 'No legal documents available. Please check the configuration.';
    }

    try {
      // Keyword-based matching - fast and no API calls!
      final queryLower = query.toLowerCase();
      
      // Extract section numbers from query (e.g., "section 71", "sec 71", "71")
      final sectionPattern = RegExp(r'\b(?:section|sec\.?)\s*(\d+)\b|\b(\d+)\b');
      final matches = sectionPattern.allMatches(queryLower);
      final sectionNumbers = <String>[];
      
      for (var match in matches) {
        final sectionNum = match.group(1) ?? match.group(2);
        if (sectionNum != null && sectionNum.isNotEmpty) {
          sectionNumbers.add(sectionNum);
        }
      }
      
      final keywords = queryLower.split(RegExp(r'\s+'));
      
      // Score each document based on keyword matches
      final List<MapEntry<int, int>> scoredDocs = [];
      
      for (int i = 0; i < filteredDocuments.length; i++) {
        final doc = filteredDocuments[i];
        final bnsSection = (doc['Section in BNS'] ?? '').toString().toLowerCase();
        final ipcSection = (doc['Section in IPC'] ?? '').toString().toLowerCase();
        final description = (doc['Description'] ?? '').toString().toLowerCase();
        final docText = '$bnsSection $ipcSection $description';
        
        int score = 0;
        
        // Check for exact section number matches (HIGHEST priority)
        for (var sectionNum in sectionNumbers) {
          // Direct section number match in BNS or IPC
          if (bnsSection.contains('sec. $sectionNum') || 
              bnsSection.contains('section $sectionNum') ||
              bnsSection == 'sec. $sectionNum' ||
              ipcSection.contains(sectionNum)) {
            score += 1000; // Very high score for exact section match
            break; // Found exact match, no need to continue
          }
        }
        
        // Regular keyword matching
        for (var keyword in keywords) {
          if (keyword.length > 2) { // Ignore short words like "is", "in"
            if (docText.contains(keyword)) {
              score += keyword.length; // Longer keywords = higher score
            }
          }
        }
        
        // Check for exact phrase matches
        if (score < 1000 && docText.contains(queryLower)) {
          score += 50;
        }
        
        if (score > 0) {
          scoredDocs.add(MapEntry(i, score));
        }
      }
      
      // Sort by score descending
      scoredDocs.sort((a, b) => b.value.compareTo(a.value));
      
      // Get top 3 matches
      final topMatches = scoredDocs.take(3);

      // Format the results
      final StringBuffer result = StringBuffer();
      int lawNumber = 1;
      for (var match in topMatches) {
        final doc = filteredDocuments[match.key];
        result.writeln('LAW $lawNumber:');
        result.writeln('BNS Section Number: ${doc['Section in BNS']}');
        result.writeln('Description: ${doc['Description']}');
        result.writeln('IPC Equivalent: ${doc['Section in IPC']}');
        result.writeln('---');
        lawNumber++;
      }

      return result.isEmpty
          ? 'No relevant legal sections found for your query.'
          : result.toString();
    } catch (e) {
      print('Error in document matching: $e');
      return 'Error retrieving legal information.';
    }
  }

  Future<String> _sendMessageToGemini(String text) async {
    try {
      // Use Gemini's text generation API for legal advice
      final result = await Gemini.instance.text(text);
      
      if (result?.content?.parts?.isNotEmpty ?? false) {
        final textPart = result!.content!.parts!.first;
        if (textPart is TextPart) {
          return textPart.text;
        }
      }
      
      return 'Error: Unable to generate response from Gemini';
    } catch (error) {
      print('Gemini Error: $error');
      return "Error: Failed to get response from Gemini. Please check your API key and try again.";
    }
  }

  Future<void> requestPermissions() async {
    await Permission.microphone.request();
    await Permission.storage.request();
  }

  Future<void> transcribe(String filePath) async {
    // Note: speech_to_text works with live microphone, not audio files
    // The recording itself will be transcribed in real-time during _startRecording
    print('Transcription handled during recording');
  }

  Future<void> _startRecording() async {
    if (!_speechEnabled) {
      print('❌ Speech recognition not available');
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Speech recognition not available on this device')),
      );
      return;
    }

    // Check microphone permission
    final micStatus = await Permission.microphone.status;
    if (!micStatus.isGranted) {
      print('❌ Microphone permission not granted');
      final result = await Permission.microphone.request();
      if (!result.isGranted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Microphone permission required for voice input')),
        );
        return;
      }
      print('✅ Microphone permission granted');
    }

    setState(() {
      isRecording = true;
      _controller.text = ''; // Clear previous text
    });

    // Start live speech recognition
    try {
      // Get available locales and use the first available one
      final locales = await _speechToText.locales();
      String? localeId;
      
      if (locales.isNotEmpty) {
        // Try to find English locale first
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
          setState(() {
            _controller.text = result.recognizedWords;
          });
          if (result.recognizedWords.isNotEmpty) {
            print('✅ Updated text field: "${result.recognizedWords}"');
          }
        },
        localeId: localeId,
        listenFor: const Duration(seconds: 60), // Increased from 30
        pauseFor: const Duration(seconds: 5), // Increased from 3 to allow longer pauses
        partialResults: true,
        onSoundLevelChange: (level) {
          // Show sound level feedback
          if (level > 0.1) {
            print('🔊 Sound detected: $level');
          }
        },
        listenMode: stt.ListenMode.dictation, // Changed from confirmation to dictation
        cancelOnError: false, // Don't cancel on errors
        listenOptions: stt.SpeechListenOptions(
          onDevice: false, // Use online recognition for better accuracy
          listenMode: stt.ListenMode.dictation,
          cancelOnError: false,
        ),
      );
      
      print('✅ Speech recognition started - speak now!');
    } catch (e) {
      print('❌ Error starting speech recognition: $e');
      setState(() {
        isRecording = false;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Error: $e')),
      );
    }
  }

  Future<void> _stopRecording() async {
    if (_speechToText.isListening) {
      await _speechToText.stop();
    }
    
    setState(() {
      isRecording = false;
    });

    // If text was recognized, it's already in _controller.text
    // User can now click send to process it
  }





  void handleMicButton() async {
    if (isRecording) {
      await _stopRecording();
    } else {
      await _startRecording();
    }
  }


final _isPlaying = <String, bool>{}; // Tracks playing state for each audio

void _playAudio(String filePath) async {
  if (_isPlaying[filePath] == true) {
    await player.pause();
    setState(() {
      _isPlaying[filePath] = false; // Set to paused
    });
  } else {
    await player.play(
      filePath.contains('1.m4a')
          ? AssetSource('1.m4a')
          : DeviceFileSource(filePath),
    );
    setState(() {
      _isPlaying[filePath] = true; // Set to playing
    });

    // Listen for when playback completes
    player.onPlayerComplete.listen((event) {
      setState(() {
        _isPlaying[filePath] = false; // Reset to paused
      });
    });
  }
}

  @override
Widget build(BuildContext context) {
  return Scaffold(
    appBar: AppBar(
      title: Row(
        children: [
          Image.asset('assets/Logo_inv.png', height: 50, width: 50),
          const SizedBox(width: 10),
          const Text(
            'LegalSphere',
            style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
          ),
        ],
      ),
      backgroundColor: Colors.grey[900],
    ),
    body: Column(
      children: [
        // Loading Embeddings Banner
        if (_isLoadingEmbeddings)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            color: Colors.blue[900],
            child: Row(
              children: [
                const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                  ),
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Text(
                    'Loading legal database... You can start typing, queries will be processed shortly.',
                    style: TextStyle(color: Colors.white, fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
        // API Configuration Warning Banner
        if (!_areApisConfigured)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            color: Colors.orange[900],
            child: Row(
              children: [
                const Icon(Icons.warning, color: Colors.white, size: 20),
                const SizedBox(width: 8),
                const Expanded(
                  child: Text(
                    'APIs not configured. Voice & translation features limited.',
                    style: TextStyle(color: Colors.white, fontSize: 12),
                  ),
                ),
                TextButton(
                  onPressed: () {
                    // You could show a dialog with setup instructions
                    showDialog(
                      context: context,
                      builder: (context) => AlertDialog(
                        title: const Text('API Configuration Required'),
                        content: const Text(
                          'To enable all features, please configure:\n\n'
                          '1. Gemini API Key\n'
                          '2. Google Cloud Service Account\n'
                          '3. Google Translate API Key\n'
                          '4. Google TTS API Key\n'
                          '5. DeepSeek API Key\n\n'
                          'See API_KEYS_SETUP.md for instructions.',
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => Navigator.pop(context),
                            child: const Text('OK'),
                          ),
                        ],
                      ),
                    );
                  },
                  child: const Text(
                    'INFO',
                    style: TextStyle(color: Colors.white),
                  ),
                ),
              ],
            ),
          ),
        if (isRecording) const CustomRecordingWaveWidget(), // Show recording animation
        Expanded(
          child: ListView.builder(
            itemCount: _messages.length,
            itemBuilder: (context, index) {
              final message = _messages[index];
              final isPlaying = _isPlaying[message['path']] == true;

              return Align(
                alignment: message['sender'] == 'user'
                    ? Alignment.centerRight
                    : Alignment.centerLeft,
                child: Container(
                  constraints: BoxConstraints(
                    maxWidth: MediaQuery.of(context).size.width * 0.8,
                  ),
                  margin: const EdgeInsets.symmetric(vertical: 5, horizontal: 10),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.grey[850],
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (message['image'] != null)
                        Image.file(
                          message['image'],
                          width: 100,
                          height: 100,
                          fit: BoxFit.cover,
                        ),
                      if (message['text'] != null)
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SelectableText(
                              message['text'],
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 15,
                                height: 1.5,
                                letterSpacing: 0.2,
                              ),
                            ),
                            // Add speaker icon for bot messages
                            if (message['sender'] == 'bot' && message['text'] != "Generating Response....")
                              Padding(
                                padding: const EdgeInsets.only(top: 8.0),
                                child: Row(
                                  children: [
                                    InkWell(
                                      onTap: () {
                                        final textToSpeak = message['cleanedText'] ?? message['text'];
                                        final lang = message['language'] ?? 'en';
                                        texttoVoice(textToSpeak, lang);
                                      },
                                      child: Container(
                                        padding: const EdgeInsets.all(8),
                                        decoration: BoxDecoration(
                                          color: Colors.blue[700],
                                          borderRadius: BorderRadius.circular(20),
                                        ),
                                        child: const Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              Icons.volume_up,
                                              color: Colors.white,
                                              size: 20,
                                            ),
                                            SizedBox(width: 5),
                                            Text(
                                              'Listen',
                                              style: TextStyle(
                                                color: Colors.white,
                                                fontSize: 12,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      if (message['path'] != null) // Display audio messages
                        GestureDetector(
                          onTap: () => _playAudio(message['path']),
                          child: Container(
                            margin: const EdgeInsets.only(top: 8),
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: isPlaying ? Colors.green : Colors.blue, 
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  isPlaying ? Icons.pause : Icons.audiotrack,
                                  color: Colors.white,
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  isPlaying ? "Playing..." : "Audio Message",
                                  style: const TextStyle(color: Colors.white),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        if (_selectedImage != null)
          Container(
            margin: const EdgeInsets.all(8.0),
            padding: const EdgeInsets.all(8.0),
            decoration: BoxDecoration(
              color: Colors.grey[800],
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                Image.file(
                  _selectedImage!,
                  width: 50,
                  height: 50,
                  fit: BoxFit.cover,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    "Image selected",
                    style: const TextStyle(color: Colors.white),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.cancel, color: Colors.red),
                  onPressed: _clearSelectedImage,
                ),
              ],
            ),
          ),
        Padding(
          padding: const EdgeInsets.all(8.0),
          child: Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _controller,
                  style: const TextStyle(color: Colors.white),
                  decoration: InputDecoration(
                    hintText: 'Enter your message...',
                    hintStyle: TextStyle(color: Colors.grey[500]),
                    filled: true,
                    fillColor: Colors.grey[800],
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.image, color: Colors.white),
                onPressed: _selectImage,
              ),
              CustomRecordingButton(
                isRecording: isRecording,
                onPressed: handleMicButton,
              ),
              IconButton(
                icon: const Icon(Icons.send, color: Colors.white),
                onPressed: () {
                  if (_controller.text.isNotEmpty || _selectedImage != null) {
                    _sendMessage(_controller.text);
                    _controller.clear();
                  }
                },
              ),
            ],
          ),
        ),
      ],
    ),
  );
}


  bool isPlaying = false;

}