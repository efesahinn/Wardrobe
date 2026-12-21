import 'package:flutter/material.dart';

class OutfitPromptField extends StatelessWidget {
  const OutfitPromptField({
    super.key,
    this.controller,
    this.onChanged,
    this.aiOnly = false,
  });

  final TextEditingController? controller;
  final ValueChanged<String>? onChanged;
  final bool aiOnly;

  @override
  Widget build(BuildContext context) => TextField(
    controller: controller,
    minLines: 2,
    maxLines: 4,
    maxLength: 600,
    onChanged: onChanged,
    decoration: InputDecoration(
      labelText: aiOnly
          ? 'Describe your outfit...'
          : 'Optional AI Stylist request',
      floatingLabelBehavior: FloatingLabelBehavior.always,
      hintText:
          "I'm going to university. Create a comfortable casual outfit for me.",
      hintMaxLines: 3,
      helperText: aiOnly ? null : 'Leave blank for local outfit ideas.',
    ),
  );
}

Future<bool> requestStylistConsent(BuildContext context) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Share with AI Stylist?'),
        content: const Text(
          'Your request, clothing item IDs and metadata, and current weather will be sent to the AI service. Clothing photos and calendar events are never sent.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Use rule-based outfits'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Continue'),
          ),
        ],
      ),
    ) ??
    false;
