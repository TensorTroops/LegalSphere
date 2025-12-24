// ignore_for_file: deprecated_member_use

import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_native_splash/flutter_native_splash.dart';
import 'package:image_picker/image_picker.dart';
import 'dart:io';
import 'package:flutter_gemini/flutter_gemini.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';

// Import organized modules
import 'models/message.dart';
import 'services/speech_service.dart';
import 'services/legal_service.dart';
import 'widgets/recording_wave.dart';
import 'widgets/recording_button.dart';
import 'widgets/message_bubble.dart';

Future<void> main() async {
  // Wrap everything in error handling to prevent crashes
  runZonedGuarded(() async {
    try {
      WidgetsBinding widgetsBinding = WidgetsFlutterBinding.ensureInitialized();
      
      // Try to preserve splash screen, but don't fail if it doesn't work
      try {
        FlutterNativeSplash.preserve(widgetsBinding: widgetsBinding);
      } catch (e) {
        print('⚠️ Splash screen initialization failed: $e');
      }
      
      // Load environment variables with error handling
      try {
        await dotenv.load(fileName: ".env");
        print('✅ Environment variables loaded successfully');
      } catch (e) {
        print('⚠️ Could not load .env file: $e');
        print('📌 App will continue with default configuration');
      }
      
      // Initialize Gemini with error handling
      try {
        final geminiKey = dotenv.env['GEMINI_API_KEY'] ?? '';
        if (geminiKey.isNotEmpty) {
          Gemini.init(apiKey: geminiKey);
          print('✅ Gemini API initialized successfully');
        } else {
          print('⚠️ GEMINI_API_KEY not found - using default configuration');
        }
      } catch (e) {
        print('⚠️ Gemini API initialization failed: $e');
        print('📌 Some features may be limited');
      }

      runApp(const MyApp());
    } catch (e, stackTrace) {
      print('❌ Critical error during initialization: $e');
      print('Stack trace: $stackTrace');
      // Run app anyway with minimal configuration
      runApp(const MyApp());
    }
  }, (error, stackTrace) {
    print('❌ Uncaught error: $error');
    print('Stack trace: $stackTrace');
  });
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

class _ChatScreenState extends State<ChatScreen> {
  final TextEditingController _controller = TextEditingController();
  final List<Message> _messages = [];
  final AudioPlayer player = AudioPlayer();
  final ImagePicker _picker = ImagePicker();
  final Map<String, bool> _isPlaying = {};
  final Map<int, bool> _isSpeaking = {}; // Track TTS speaking state per message
  
  late final SpeechService _speechService;
  late final LegalService _legalService;
  
  bool isRecording = false;
  File? _selectedImage;
  bool _isLoadingDocuments = true;

  @override
  void initState() {
    super.initState();
    _speechService = SpeechService();
    _legalService = LegalService();
    
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _initializeApp();
    });
  }

  Future<void> _initializeApp() async {
    try {
      // Initialize services in parallel with timeout
      await Future.wait([
        _speechService.initialize(),
        _legalService.loadDocuments(),
      ]).timeout(
        const Duration(seconds: 10),
        onTimeout: () {
          print('⚠️ Initialization timeout - continuing anyway');
          return [];
        },
      );
      
      if (mounted) {
        setState(() {
          _isLoadingDocuments = false;
        });
      }
      
      // Remove splash screen
      try {
        FlutterNativeSplash.remove();
      } catch (e) {
        print('⚠️ Could not remove splash screen: $e');
      }
    } catch (e, stackTrace) {
      print('❌ Initialization error: $e');
      print('Stack trace: $stackTrace');
      if (mounted) {
        setState(() {
          _isLoadingDocuments = false;
        });
      }
      // Try to remove splash anyway
      try {
        FlutterNativeSplash.remove();
      } catch (e) {
        print('⚠️ Could not remove splash screen: $e');
      }
    }
  }

  Future<void> _sendMessage(String prompt) async {
    if (_isLoadingDocuments) {
      _addMessage(const Message(
        sender: 'bot',
        text: 'Please wait, loading legal database...',
        language: 'en',
      ));
      return;
    }
    
    final sourceLanguage = await _speechService.detectLanguage(prompt);
    final translatedPrompt = sourceLanguage != 'en'
        ? await _speechService.translateText(prompt, 'en')
        : prompt;

    String extractedText = '';
    if (_selectedImage != null) {
      extractedText = await _legalService.analyzeImage(_selectedImage!);
    }

    _addMessage(Message(
      sender: 'user',
      text: prompt,
      image: _selectedImage,
    ));
    _selectedImage = null;

    final isLegal = _legalService.isLegalQuery(translatedPrompt) || extractedText.isNotEmpty;
    
    if (!isLegal) {
      final casualResponse = sourceLanguage != 'en'
          ? await _speechService.translateText(
              "Hello! I'm LegalSphere, your AI legal assistant. I can help you with Indian legal matters.",
              sourceLanguage)
          : "Hello! I'm LegalSphere, your AI legal assistant. I can help you with Indian legal matters.";
      
      _addMessage(Message(
        sender: 'bot',
        text: casualResponse,
        language: sourceLanguage,
      ));
      return;
    }

    _addMessage(const Message(sender: 'bot', text: "Generating Response...."));

    String fullContext = extractedText.isNotEmpty 
        ? "IMAGE ANALYSIS:\n$extractedText\n\nUSER QUERY: $translatedPrompt"
        : translatedPrompt;

    final bestMatch = await _legalService.getBestMatchingDocument(fullContext);
    final customInstr = _buildPromptInstructions();
    final inputToGemini = _buildGeminiInput(customInstr, extractedText, translatedPrompt, bestMatch);

    final response = await _legalService.generateResponse(inputToGemini);
    final cleanedResponse = await _speechService.cleanResponse(response);
    final responseWithSections = _speechService.injectSectionNumbers(cleanedResponse, bestMatch);

    final finalResponse = sourceLanguage != 'en'
        ? await _speechService.translateText(responseWithSections, sourceLanguage)
        : responseWithSections;

    setState(() {
      _messages.removeLast();
    });

    _addMessage(Message(
      sender: 'bot',
      text: finalResponse,
      language: sourceLanguage,
      cleanedText: responseWithSections,
    ));
  }

  String _buildPromptInstructions() {
    return '''
    You are a legal advisor specializing in women's safety and Indian law.

    CRITICAL - COPY EXACT SECTION NUMBERS:
    - Each law has "BNS Section Number: Sec. XX"
    - COPY THE EXACT TEXT (e.g., "Sec. 74", "Sec. 351")
    - DO NOT write just "Section"

    FORMAT:
    1. APPLICABLE LAWS
    - [Exact BNS section] - [Description]
    - Punishment: [Details]
    
    2. FILE COMPLAINT
    - Police station or women's cell
    - File FIR with details
    - Preserve evidence
    
    3. HELPLINES
    - Women Helpline: 181
    - Police: 112
    - NCW: 1091
    - Tamil Nadu: 1098
    ''';
  }

  String _buildGeminiInput(String customInstr, String extractedText, String translatedPrompt, String bestMatch) {
    return '''
    $customInstr
    
    ${extractedText.isNotEmpty ? '--- IMAGE ANALYSIS ---\n$extractedText\n\n--- USER QUESTION ---\n$translatedPrompt\n' : '--- USER QUESTION ---\n$translatedPrompt\n'}
    
    --- MATCHING LAWS ---
    $bestMatch
    ''';
  }

  void _addMessage(Message message) {
    if (mounted) {
      setState(() {
        _messages.add(message);
      });
    }
  }

  Future<void> _selectImage() async {
    try {
      final XFile? pickedImage = await _picker.pickImage(source: ImageSource.gallery);
      if (pickedImage != null) {
        setState(() {
          _selectedImage = File(pickedImage.path);
        });
      }
    } catch (e) {
      print('Image picker error: $e');
    }
  }

  void _clearSelectedImage() {
    setState(() {
      _selectedImage = null;
    });
  }

  Future<void> _handleMicButton() async {
    if (isRecording) {
      await _speechService.stopListening();
      setState(() {
        isRecording = false;
      });
    } else {
      setState(() {
        isRecording = true;
        _controller.clear();
      });
      
      await _speechService.startListening(
        onResult: (text) {
          setState(() {
            _controller.text = text;
          });
        },
        onError: () {
          setState(() {
            isRecording = false;
          });
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('Voice input unavailable. Please type your query.')),
            );
          }
        },
      );
    }
  }

  void _playAudio(String filePath) async {
    if (_isPlaying[filePath] == true) {
      await player.pause();
      setState(() {
        _isPlaying[filePath] = false;
      });
    } else {
      await player.play(
        filePath.contains('1.m4a')
            ? AssetSource('1.m4a')
            : DeviceFileSource(filePath),
      );
      setState(() {
        _isPlaying[filePath] = true;
      });

      player.onPlayerComplete.listen((event) {
        setState(() {
          _isPlaying[filePath] = false;
        });
      });
    }
  }

  Future<void> _toggleTTS(int messageIndex, Message message) async {
    // If currently speaking, stop it
    if (_isSpeaking[messageIndex] == true) {
      await _speechService.stopSpeaking();
      setState(() {
        _isSpeaking[messageIndex] = false;
      });
      return;
    }

    // Stop any other message that might be speaking
    for (var key in _isSpeaking.keys.toList()) {
      if (_isSpeaking[key] == true) {
        await _speechService.stopSpeaking();
        setState(() {
          _isSpeaking[key] = false;
        });
      }
    }

    // Start speaking this message
    setState(() {
      _isSpeaking[messageIndex] = true;
    });

    final textToSpeak = message.cleanedText ?? message.text!;
    final lang = message.language ?? 'en';
    
    // Set completion handler
    _speechService.setCompletionHandler(() {
      if (mounted) {
        setState(() {
          _isSpeaking[messageIndex] = false;
        });
      }
    });

    await _speechService.speak(textToSpeak, lang);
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
          if (_isLoadingDocuments)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              color: Colors.blue[900],
              child: const Row(
                children: [
                  SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      valueColor: AlwaysStoppedAnimation<Color>(Colors.white),
                    ),
                  ),
                  SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Loading legal database...',
                      style: TextStyle(color: Colors.white, fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
          if (isRecording) const CustomRecordingWaveWidget(),
          Expanded(
            child: ListView.builder(
              itemCount: _messages.length,
              itemBuilder: (context, index) {
                final message = _messages[index];
                return MessageBubble(
                  message: message,
                  isPlaying: _isPlaying[message.path ?? ''] == true,
                  isSpeaking: _isSpeaking[index] == true,
                  onPlayAudio: message.path != null
                      ? () => _playAudio(message.path!)
                      : null,
                  onSpeak: message.sender == 'bot' && message.text != null && message.text != "Generating Response...."
                      ? () => _toggleTTS(index, message)
                      : null,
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
                  const Expanded(
                    child: Text(
                      "Image selected",
                      style: TextStyle(color: Colors.white),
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
                  onPressed: _handleMicButton,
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

  @override
  void dispose() {
    _controller.dispose();
    player.dispose();
    super.dispose();
  }
}
