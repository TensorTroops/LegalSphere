import 'package:flutter/material.dart';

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
        child: Center(
          child: Icon(
            isRecording ? Icons.stop : Icons.mic,
            color: Colors.white,
            size: 20,
          ),
        ),
      ),
    );
  }
}
