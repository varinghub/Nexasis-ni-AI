import 'package:flutter/material.dart';

import '../../models/app_models.dart';

class StatusBanner extends StatelessWidget {
  const StatusBanner({
    super.key,
    required this.state,
    this.failure,
    this.progress,
  });

  final AssistantState state;
  final AssistantFailure? failure;
  final String? progress;

  @override
  Widget build(BuildContext context) {
    final (icon, label, color) = switch (state) {
      AssistantState.idle => (
        Icons.check_circle_outline,
        'Ready for a question',
        Colors.teal,
      ),
      AssistantState.listening => (
        Icons.mic_rounded,
        'Listening… tap microphone to stop',
        Colors.red,
      ),
      AssistantState.thinking => (
        Icons.auto_awesome_rounded,
        progress ?? 'Processing request…',
        Colors.indigo,
      ),
      AssistantState.responding => (
        Icons.task_alt_rounded,
        'Answer ready',
        Colors.teal,
      ),
      AssistantState.error => (
        Icons.error_outline_rounded,
        failure?.message ?? 'An error occurred',
        Colors.red,
      ),
      AssistantState.cancelled => (
        Icons.cancel_outlined,
        failure?.message ?? 'Request cancelled',
        Colors.orange,
      ),
    };
    return Semantics(
      liveRegion: true,
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.09),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: color.withValues(alpha: 0.28)),
        ),
        child: Row(
          children: [
            if (state == AssistantState.thinking)
              SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(strokeWidth: 2, color: color),
              )
            else
              Icon(icon, size: 18, color: color),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                label,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color:
                      state == AssistantState.error ||
                          state == AssistantState.cancelled
                      ? color
                      : null,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
