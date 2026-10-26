import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../services/visual_answer_parser.dart';

class VisualAnswerRenderer extends StatelessWidget {
  const VisualAnswerRenderer({super.key, required this.visuals});
  final List<VisualSpec> visuals;

  static const palette = [
    Color(0xFF4F46E5),
    Color(0xFF0891B2),
    Color(0xFF059669),
    Color(0xFFD97706),
    Color(0xFFDB2777),
    Color(0xFF7C3AED),
  ];

  @override
  Widget build(BuildContext context) {
    if (visuals.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 22),
        Row(
          children: [
            Icon(
              Icons.auto_graph_rounded,
              color: Theme.of(context).colorScheme.primary,
            ),
            const SizedBox(width: 8),
            Text(
              'Visual explanation',
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w800),
            ),
          ],
        ),
        const SizedBox(height: 10),
        for (final visual in visuals) ...[
          _VisualCard(spec: visual),
          const SizedBox(height: 12),
        ],
      ],
    );
  }
}

class _VisualCard extends StatelessWidget {
  const _VisualCard({required this.spec});
  final VisualSpec spec;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(
      gradient: LinearGradient(
        colors: [
          Theme.of(context).colorScheme.primaryContainer.withValues(alpha: .52),
          Theme.of(context).colorScheme.tertiaryContainer
              .withValues(alpha: .34),
        ],
      ),
      borderRadius: BorderRadius.circular(18),
      border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          spec.title,
          style: Theme.of(context).textTheme.titleSmall
              ?.copyWith(fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 12),
        if (spec.kind == VisualKind.chart)
          _Bars(items: spec.items)
        else if (spec.kind == VisualKind.comparison)
          _Comparison(items: spec.items)
        else
          _Flow(items: spec.items, timeline: spec.kind == VisualKind.timeline),
      ],
    ),
  );
}

class _Flow extends StatelessWidget {
  const _Flow({required this.items, required this.timeline});
  final List<VisualItem> items;
  final bool timeline;

  @override
  Widget build(BuildContext context) => Column(
    children: [
      for (var i = 0; i < items.length; i++) ...[
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: VisualAnswerRenderer.palette[i % 6].withValues(alpha: .11),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: VisualAnswerRenderer.palette[i % 6].withValues(alpha: .42),
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CircleAvatar(
                radius: 16,
                backgroundColor: VisualAnswerRenderer.palette[i % 6],
                foregroundColor: Colors.white,
                child: Text(
                  '${i + 1}',
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      items[i].label,
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                    if (items[i].detail.isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(items[i].detail),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
        if (i < items.length - 1)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Icon(
              timeline ? Icons.south_rounded : Icons.arrow_downward_rounded,
              color: VisualAnswerRenderer.palette[(i + 1) % 6],
            ),
          ),
      ],
    ],
  );
}

class _Comparison extends StatelessWidget {
  const _Comparison({required this.items});
  final List<VisualItem> items;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 10,
    runSpacing: 10,
    children: [
      for (var i = 0; i < items.length; i++)
        Container(
          width: math.min(
            280,
            math.max(150, (MediaQuery.sizeOf(context).width - 86) / 2),
          ),
          constraints: const BoxConstraints(minHeight: 105),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: VisualAnswerRenderer.palette[i % 6].withValues(alpha: .12),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: VisualAnswerRenderer.palette[i % 6].withValues(alpha: .46),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                items[i].label,
                style: TextStyle(
                  fontWeight: FontWeight.w800,
                  color: VisualAnswerRenderer.palette[i % 6],
                ),
              ),
              if (items[i].detail.isNotEmpty) ...[
                const SizedBox(height: 7),
                Text(items[i].detail),
              ],
            ],
          ),
        ),
    ],
  );
}

class _Bars extends StatelessWidget {
  const _Bars({required this.items});
  final List<VisualItem> items;

  @override
  Widget build(BuildContext context) {
    final valued = items.where((item) => item.value != null).toList();
    if (valued.length < 2) return _Flow(items: items, timeline: false);
    final maximum = valued
        .map((item) => item.value!.abs())
        .fold<double>(0, math.max);
    return Column(
      children: [
        for (var i = 0; i < valued.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        valued[i].label,
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    Text('${valued[i].value}'),
                  ],
                ),
                const SizedBox(height: 5),
                LayoutBuilder(
                  builder: (context, limits) => Align(
                    alignment: Alignment.centerLeft,
                    child: Container(
                      width: maximum == 0
                          ? 0
                          : limits.maxWidth * valued[i].value!.abs() / maximum,
                      height: 16,
                      decoration: BoxDecoration(
                        color: VisualAnswerRenderer.palette[i % 6],
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}
