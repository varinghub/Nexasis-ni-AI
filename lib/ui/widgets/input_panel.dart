import 'package:flutter/material.dart';

import '../../controllers/chat_controller.dart';
import '../../models/app_models.dart';

class InputPanel extends StatelessWidget {
  const InputPanel({
    super.key,
    required this.controller,
    required this.textController,
    required this.onChooseAttachment,
  });

  final ChatController controller;
  final TextEditingController textController;
  final VoidCallback onChooseAttachment;

  @override
  Widget build(BuildContext context) {
    final attachment = controller.attachment;
    return Card(
      margin: EdgeInsets.zero,
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: textController,
              enabled: !controller.isBusy && !controller.modelOperationBusy,
              minLines: 2,
              maxLines: 5,
              textCapitalization: TextCapitalization.sentences,
              keyboardType: TextInputType.multiline,
              textInputAction: TextInputAction.newline,
              decoration: const InputDecoration(
                hintText: 'Ask anything…',
                alignLabelWithHint: true,
                border: OutlineInputBorder(),
                contentPadding: EdgeInsets.all(14),
              ),
            ),
            if (attachment != null) ...[
              const SizedBox(height: 10),
              _AttachmentPreview(
                attachment: attachment,
                onRemove: controller.removeAttachment,
              ),
            ],
            const SizedBox(height: 8),
            Row(
              children: [
                IconButton(
                  tooltip: 'Attach file or image',
                  onPressed: controller.isBusy ? null : onChooseAttachment,
                  icon: const Icon(Icons.attach_file_rounded),
                ),
                IconButton(
                  tooltip: controller.isListening
                      ? 'Stop listening'
                      : 'Voice input',
                  onPressed: controller.isBusy
                      ? null
                      : () => controller.toggleListening(textController.text),
                  color: controller.isListening ? Colors.red : null,
                  icon: Icon(
                    controller.isListening
                        ? Icons.stop_circle_outlined
                        : Icons.mic_none_rounded,
                  ),
                ),
                const Spacer(),
                if (controller.isBusy)
                  FilledButton.tonalIcon(
                    onPressed: controller.cancelRequest,
                    icon: const Icon(Icons.stop_rounded),
                    label: const Text('Cancel'),
                  )
                else
                  FilledButton.icon(
                    onPressed: controller.modelOperationBusy
                        ? null
                        : () => controller.send(textController.text),
                    icon: const Icon(Icons.send_rounded),
                    label: const Text('Send'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _AttachmentPreview extends StatelessWidget {
  const _AttachmentPreview({required this.attachment, required this.onRemove});

  final SelectedAttachment attachment;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final icon = switch (attachment.kind) {
      AttachmentKind.image => Icons.image_outlined,
      AttachmentKind.pdf => Icons.picture_as_pdf_outlined,
      AttachmentKind.text => Icons.description_outlined,
      AttachmentKind.document => Icons.description_outlined,
      AttachmentKind.audio => Icons.audio_file_outlined,
      AttachmentKind.video => Icons.video_file_outlined,
    };
    final size = attachment.sizeBytes < 1024
        ? '${attachment.sizeBytes} B'
        : attachment.sizeBytes < 1024 * 1024
        ? '${(attachment.sizeBytes / 1024).toStringAsFixed(1)} KB'
        : '${(attachment.sizeBytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    return Container(
      padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.secondaryContainer
            .withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        children: [
          Icon(icon),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  attachment.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
                Text(size, style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ),
          IconButton(
            tooltip: 'Remove attachment',
            onPressed: onRemove,
            icon: const Icon(Icons.close_rounded),
          ),
        ],
      ),
    );
  }
}
