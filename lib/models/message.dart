import 'dart:io';

class Message {
  final String sender;
  final String? text;
  final File? image;
  final String? path;
  final String? language;
  final String? cleanedText;

  const Message({
    required this.sender,
    this.text,
    this.image,
    this.path,
    this.language,
    this.cleanedText,
  });

  Map<String, dynamic> toMap() {
    return {
      'sender': sender,
      'text': text,
      'image': image,
      'path': path,
      'language': language,
      'cleanedText': cleanedText,
    };
  }
}
