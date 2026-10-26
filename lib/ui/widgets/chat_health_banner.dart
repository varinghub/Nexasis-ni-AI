import 'package:flutter/material.dart';

import '../../models/app_models.dart';

class ChatHealthBanner extends StatelessWidget {
  const ChatHealthBanner({
    super.key,
    required this.health,
    required this.contextLabel,
    required this.showWarning,
    required this.onContinueInNewChat,
    required this.onClearContext,
    required this.onDismiss,
    required this.onRemindLater,
  });

  final ChatHealth health;
  final String contextLabel;
  final bool showWarning;
  final VoidCallback onContinueInNewChat;
  final VoidCallback onClearContext;
  final VoidCallback onDismiss;
  final VoidCallback onRemindLater;

  @override
  Widget build(BuildContext context) {
    final (label, color, icon) = switch (health.level) {
      ChatHealthLevel.healthy => ('Healthy', Colors.teal, Icons.eco_outlined),
      ChatHealthLevel.growing => (
        'Growing',
        Colors.blue,
        Icons.trending_up_rounded,
      ),
      ChatHealthLevel.heavy => ('Heavy', Colors.orange, Icons.speed_rounded),
      ChatHealthLevel.critical => (
        'Critical',
        Colors.red,
        Icons.warning_amber_rounded,
      ),
    };
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 9, 8, 9),
      decoration: BoxDecoration(
        color: color.withValues(alpha: showWarning ? 0.12 : 0.07),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: color),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  'Chat $label · ${health.exchanges} exchanges · ~${health.estimatedTokens} tokens · $contextLabel',
                  style: Theme.of(context).textTheme.labelMedium
                      ?.copyWith(fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
          if (showWarning) ...[
            const SizedBox(height: 7),
            const Text(
              'This conversation is becoming large. A fresh chat with a structured handoff can improve loading and response performance.',
            ),
            const SizedBox(height: 7),
            Wrap(
              spacing: 7,
              runSpacing: 7,
              children: [
                FilledButton.tonalIcon(
                  onPressed: onContinueInNewChat,
                  icon: const Icon(Icons.move_to_inbox_outlined),
                  label: const Text('Continue in New Chat'),
                ),
                OutlinedButton(
                  onPressed: onClearContext,
                  child: const Text('Clear AI Context'),
                ),
                TextButton(
                  onPressed: onRemindLater,
                  child: const Text('Remind Later'),
                ),
                TextButton(
                  onPressed: onDismiss,
                  child: const Text("Don't Remind Again"),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
