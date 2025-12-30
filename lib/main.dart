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
  bool _isSending = false; // Track if message is being sent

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

    // Set loading state immediately
    setState(() {
      _isSending = true;
    });

    try {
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

      // Reset loading state after message is added to chat
      setState(() {
        _isSending = false;
      });

    // Check for casual greetings/non-legal queries
    final queryLower = translatedPrompt.toLowerCase().trim();
    final casualPhrases = ['hi', 'hello', 'hey', 'thanks', 'thank you', 'ok', 'okay', 'bye', 'good morning', 'good evening', 'good night'];
    
    // Check for helpline number queries
    if ((queryLower.contains('helpline') || queryLower.contains('help line') || queryLower.contains('emergency number')) && extractedText.isEmpty) {
      final helplineResponse = '''Women's Safety Helpline Numbers in India:

🆘 NATIONAL HELPLINES:
• Women Helpline: 181
• Police Emergency: 112
• National Commission for Women (NCW): 1091
• Women Helpline (Domestic Abuse): 181

📱 STATE-SPECIFIC:
• Tamil Nadu Women Helpline: 1098
• Delhi Women Helpline: 181
• Mumbai Women Helpline: 103

🏥 OTHER IMPORTANT NUMBERS:
• Childline (for children): 1098
• Senior Citizen Helpline: 14567
• Mental Health Helpline: 08046110007

All these numbers are toll-free and available 24/7.''';
      
      final finalHelplineResponse = sourceLanguage != 'en'
          ? await _speechService.translateText(helplineResponse, sourceLanguage)
          : helplineResponse;
      
      _addMessage(Message(
        sender: 'bot',
        text: finalHelplineResponse,
        language: sourceLanguage,
      ));
      return;
    }
    
    if (casualPhrases.contains(queryLower) && extractedText.isEmpty) {
      final casualResponse = sourceLanguage != 'en'
          ? await _speechService.translateText(
              "Hello! I'm LegalSphere, your AI legal assistant. I can help you with Indian legal matters, laws, and women's safety guidance. Please ask me any legal question.",
              sourceLanguage)
          : "Hello! I'm LegalSphere, your AI legal assistant. I can help you with Indian legal matters, laws, and women's safety guidance. Please ask me any legal question.";
      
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
    final customInstr = _buildPromptInstructions(translatedPrompt, extractedText);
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
    } catch (e) {
      print('❌ Error sending message: $e');
      setState(() {
        _isSending = false;
      });
      _addMessage(const Message(
        sender: 'bot',
        text: 'Sorry, an error occurred. Please try again.',
        language: 'en',
      ));
    }
  }

  String _buildPromptInstructions(String query, String imageContext) {
    final queryLower = query.toLowerCase();
    
    // Detect if user is asking about a specific section
    final isSpecificSectionQuery = RegExp(r'\b(?:section|sec\.?)\s*\d+\b').hasMatch(queryLower) ||
                                    queryLower.contains('what is sec') ||
                                    queryLower.contains('tell me about section');
    
    // Detect if it's a general informational query
    final isInformationalQuery = queryLower.contains('what is') || 
                                  queryLower.contains('explain') || 
                                  queryLower.contains('define') ||
                                  queryLower.contains('meaning of') ||
                                  queryLower.contains('tell me about') && !isSpecificSectionQuery;
    
    // Detect if it's a situation/incident query
    final isSituationQuery = imageContext.isNotEmpty || 
                             queryLower.contains('harassment') || 
                             queryLower.contains('assault') || 
                             queryLower.contains('violence') ||
                             queryLower.contains('threat') ||
                             queryLower.contains('abuse') ||
                             queryLower.contains('rape') ||
                             queryLower.contains('help me') ||
                             queryLower.contains('file complaint') ||
                             queryLower.contains('what should i do');
    
    if (isSpecificSectionQuery && !isSituationQuery) {
      // For queries like "what is sec 17 in bns?" - return exact section from JSON
      return '''
You are a legal advisor. The user is asking about a specific law section.

CRITICAL INSTRUCTIONS:
- Use ONLY the data from "MATCHING LAWS" section below
- Copy the BNS Section Number EXACTLY (e.g., "Sec. 17", "Sec. 74")  
- Copy the Description EXACTLY as written in the matching laws
- Copy the Punishment details EXACTLY as written

FORMAT YOUR ANSWER:
Section [exact number from matching laws] of the Bharatiya Nyaya Sanhita (BNS) defines: [exact description from matching laws]

Punishment: [exact punishment details from matching laws]

DO NOT add complaint filing steps or helplines unless explicitly asked.
DO NOT make up information - use ONLY what's in the matching laws below.''';
    } else if (isInformationalQuery && !isSituationQuery) {
      // For queries like "what is BNS?" or "explain justice"
      return '''
You are a legal advisor. The user is asking for information.

INSTRUCTIONS:
- Answer directly and concisely (2-3 sentences)
- Use simple language
- If matching laws are relevant, you can reference them briefly
- DO NOT add complaint procedures or helplines unless asked

Keep the answer focused on exactly what the user asked.''';
    } else {
      // For situation/incident queries - full structured response
      return '''
You are a legal advisor specializing in women's safety and Indian law.

CRITICAL INSTRUCTIONS:
- Use EXACT data from "MATCHING LAWS" section below
- Copy BNS Section Numbers EXACTLY (e.g., "Sec. 74", "Sec. 351")
- Copy descriptions and punishments EXACTLY as written

FORMAT YOUR RESPONSE:

1. APPLICABLE LAWS

- [Exact BNS section from matching laws] - [Exact description from matching laws]
- Punishment: [Exact punishment from matching laws]

2. FILE COMPLAINT

- Go to nearest police station or women's cell
- File FIR with incident details
- Preserve evidence (photos, messages, witnesses)

3. HELPLINES

CRITICAL - COPY THESE PHONE NUMBERS EXACTLY:
- Women Helpline: 181 (NOT "Section" - this is a phone number!)
- Police Emergency: 112 (NOT "Section" - this is a phone number!)
- NCW (National Commission for Women): 1091 (NOT "Section" - this is a phone number!)
- Tamil Nadu Women Helpline: 1098 (NOT "Section" - this is a phone number!)

IMPORTANT: The numbers 181, 112, 1091, 1098 are PHONE NUMBERS, not section numbers. Always write them as numbers.

DO NOT make up section numbers - use ONLY what's provided in matching laws below.''';
    }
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
                  icon: _isSending 
                      ? const SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.send, color: Colors.white),
                  onPressed: _isSending ? null : () {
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
