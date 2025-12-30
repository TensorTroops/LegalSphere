import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_gemini/flutter_gemini.dart';

// Isolate helper function (must be top-level)
List<Map<String, dynamic>> _parseJsonInIsolate(String jsonString) {
  final parsed = json.decode(jsonString) as List;
  return parsed.map((item) => item as Map<String, dynamic>).toList();
}

class LegalService {
  List<Map<String, dynamic>> documents = [];
  List<Map<String, dynamic>> filteredDocuments = [];

  Future<void> loadDocuments() async {
    try {
      final jsonString = await rootBundle.loadString('assets/train.json');
      
      // Parse JSON in background isolate to prevent UI freeze
      documents = await compute(_parseJsonInIsolate, jsonString);
      
      filteredDocuments = documents.where((doc) =>
          doc.containsKey('Description') &&
          doc['Description'] != null).toList();

      print('📚 Loaded ${filteredDocuments.length} legal documents (keyword matching enabled)');
      print('✅ Legal database ready - using fast keyword search');
    } catch (e) {
      print('⚠️ Warning: Could not load train.json: $e');
      print('📌 Creating empty document list - app will continue with limited functionality');
      documents = [];
      filteredDocuments = [];
      // Don't rethrow - let app continue
    }
  }

  bool isLegalQuery(String text) {
    final lowerText = text.toLowerCase().trim();
    
    if (lowerText.length < 3) return false;
    
    final casualPhrases = ['hi', 'hello', 'hey', 'thanks', 'thank you', 'ok', 'okay', 'bye', 'good'];
    if (casualPhrases.contains(lowerText)) return false;
    
    final legalKeywords = [
      'law', 'legal', 'crime', 'offense', 'offence', 'section', 'ipc', 'bns',
      'harassment', 'assault', 'violence', 'abuse', 'threat', 'rape',
      'theft', 'fraud', 'complaint', 'fir', 'police', 'court',
      'rights', 'arrest', 'bail', 'punishment', 'fine', 'imprisonment',
      'justice', 'attorney', 'lawyer', 'advocate', 'judge', 'trial',
      'constitution', 'judiciary', 'act', 'statute', 'regulation',
      'what is', 'explain', 'define', 'meaning', 'difference'
    ];
    
    return legalKeywords.any((keyword) => lowerText.contains(keyword));
  }

  Future<String> getBestMatchingDocument(String query) async {
    if (filteredDocuments.isEmpty) {
      return 'No legal documents available. Please check the configuration.';
    }

    try {
      final queryLower = query.toLowerCase();
      
      // Extract section numbers - handle various formats
      final sectionPattern = RegExp(r'\b(?:section|sec\.?|bns)\s*(\d+)', caseSensitive: false);
      final matches = sectionPattern.allMatches(queryLower);
      final sectionNumbers = <String>[];
      
      for (var match in matches) {
        final sectionNum = match.group(1);
        if (sectionNum != null && sectionNum.isNotEmpty) {
          sectionNumbers.add(sectionNum);
          print('🔍 Looking for section: $sectionNum');
        }
      }
      
      final keywords = queryLower.split(RegExp(r'\s+'));
      
      final List<MapEntry<int, int>> scoredDocs = [];
      
      for (int i = 0; i < filteredDocuments.length; i++) {
        final doc = filteredDocuments[i];
        final bnsSection = (doc['Section in BNS'] ?? '').toString();
        final ipcSection = (doc['Section in IPC'] ?? '').toString();
        final description = (doc['Description'] ?? '').toString();
        
        int score = 0;
        
        // CRITICAL: Check for exact section number match (case-insensitive)
        for (var sectionNum in sectionNumbers) {
          // Check if BNS section contains this number
          // Pattern: "Sec. 71" or "Section 71" or "Sec.71"
          final bnsPattern = RegExp(r'\bsec\.?\s*' + sectionNum + r'\b', caseSensitive: false);
          
          if (bnsPattern.hasMatch(bnsSection)) {
            score += 10000; // VERY HIGH priority for exact section match
            print('✅ Found exact match: ${doc['Section in BNS']} for section $sectionNum');
            break;
          }
        }
        
        // Keyword matching (lower priority)
        final docTextLower = '$bnsSection $ipcSection $description'.toLowerCase();
        for (var keyword in keywords) {
          if (keyword.length > 2 && docTextLower.contains(keyword)) {
            score += keyword.length;
          }
        }
        
        // Full query match
        if (score < 10000 && docTextLower.contains(queryLower)) {
          score += 50;
        }
        
        if (score > 0) {
          scoredDocs.add(MapEntry(i, score));
        }
      }
      
      scoredDocs.sort((a, b) => b.value.compareTo(a.value));
      
      final topMatches = scoredDocs.take(3);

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

  Future<String> analyzeImage(File image) async {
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
      return '';
    } catch (e) {
      return '';
    }
  }

  Future<String> generateResponse(String inputPrompt) async {
    try {
      final result = await Gemini.instance.text(inputPrompt);
      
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
}
