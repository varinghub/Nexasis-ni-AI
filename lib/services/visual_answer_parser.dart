import 'dart:convert';

enum VisualKind { steps, flowchart, comparison, timeline, chart }

class VisualItem {
  const VisualItem({required this.label, this.detail = '', this.value});
  final String label;
  final String detail;
  final double? value;
}

class VisualSpec {
  const VisualSpec({
    required this.kind,
    required this.title,
    required this.items,
  });
  final VisualKind kind;
  final String title;
  final List<VisualItem> items;
}

class VisualAnswerDocument {
  const VisualAnswerDocument({required this.markdown, required this.visuals});
  final String markdown;
  final List<VisualSpec> visuals;
}

class VisualAnswerParser {
  const VisualAnswerParser();

  static final _visualBlock = RegExp(
    r'```visual\s*([\s\S]*?)```',
    caseSensitive: false,
  );
  static final _jsonBlock = RegExp(
    r'```json\s*([\s\S]*?)```',
    caseSensitive: false,
  );

  VisualAnswerDocument parse(String answer, {String question = ''}) {
    final visuals = <VisualSpec>[];
    for (final match in _visualBlock.allMatches(answer)) {
      final parsed = _parseJson(match.group(1)?.trim() ?? '');
      if (parsed != null) visuals.add(parsed);
    }
    var markdown = answer.replaceAll(_visualBlock, '').trim();
    final requestedVisual = _requestsVisual(question);
    for (final match in _jsonBlock.allMatches(markdown).toList().reversed) {
      final parsed = _parseJson(match.group(1)?.trim() ?? '');
      if (parsed == null) continue;
      // Some models ignore the requested fence name and emit the visual schema
      // as ordinary JSON. Render it only after an explicit visual request;
      // otherwise remove the unsolicited machine-readable appendix.
      if (requestedVisual) visuals.add(parsed);
      markdown = markdown.replaceRange(match.start, match.end, '').trim();
    }
    if (visuals.isEmpty && requestedVisual) {
      final inferred = _infer(markdown, question);
      if (inferred != null) visuals.add(inferred);
    }
    return VisualAnswerDocument(markdown: markdown, visuals: visuals);
  }

  VisualSpec? _parseJson(String raw) {
    try {
      final data = jsonDecode(raw);
      if (data is! Map<String, dynamic>) return null;
      final kind = _kind(data['type']?.toString());
      final source = data['items'];
      if (kind == null || source is! List) return null;
      final items = source
          .whereType<Map<String, dynamic>>()
          .map(
            (item) => VisualItem(
              label: _clean(item['label']?.toString() ?? ''),
              detail: _clean(item['detail']?.toString() ?? ''),
              value: item['value'] is num
                  ? (item['value'] as num).toDouble()
                  : double.tryParse(item['value']?.toString() ?? ''),
            ),
          )
          .where((item) => item.label.isNotEmpty)
          .take(12)
          .toList();
      if (items.length < 2) return null;
      return VisualSpec(
        kind: kind,
        title: _clean(data['title']?.toString() ?? 'Visual summary'),
        items: items,
      );
    } on FormatException {
      return null;
    }
  }

  VisualSpec? _infer(String markdown, String question) {
    final lower = question.toLowerCase();
    if (_has(lower, const [
      'compare',
      'comparison',
      'versus',
      ' vs ',
      'tulna',
    ])) {
      final items = _tableItems(markdown);
      if (items.length >= 2) {
        return VisualSpec(
          kind: VisualKind.comparison,
          title: 'Visual comparison',
          items: items,
        );
      }
    }
    final numbered = RegExp(r'^\s*\d+[.)]\s+(.+)$', multiLine: true)
        .allMatches(markdown)
        .map((match) {
          final text = _clean(match.group(1) ?? '');
          final split = text.indexOf(':');
          return VisualItem(
            label: split > 0 ? text.substring(0, split) : text,
            detail: split > 0 ? text.substring(split + 1).trim() : '',
          );
        })
        .where((item) => item.label.isNotEmpty)
        .take(10)
        .toList();
    if (numbered.length < 2) return null;
    final kind = _has(lower, const ['timeline', 'chronology'])
        ? VisualKind.timeline
        : _has(lower, const ['flowchart', 'flow chart', 'workflow'])
        ? VisualKind.flowchart
        : VisualKind.steps;
    return VisualSpec(
      kind: kind,
      title: kind == VisualKind.timeline
          ? 'Visual timeline'
          : kind == VisualKind.flowchart
          ? 'Process flow'
          : 'Step-by-step visual',
      items: numbered,
    );
  }

  List<VisualItem> _tableItems(String markdown) {
    final lines = markdown.split('\n');
    for (var i = 0; i + 2 < lines.length; i++) {
      if (!lines[i].contains('|') ||
          !RegExp(r'^\s*\|?\s*:?-{3,}').hasMatch(lines[i + 1])) {
        continue;
      }
      final headers = _cells(lines[i]);
      final result = <VisualItem>[];
      for (
        var row = i + 2;
        row < lines.length && lines[row].contains('|');
        row++
      ) {
        final cells = _cells(lines[row]);
        if (cells.isEmpty) continue;
        final details = <String>[];
        for (var c = 1; c < cells.length && c < headers.length; c++) {
          details.add('${headers[c]}: ${cells[c]}');
        }
        result.add(VisualItem(label: cells.first, detail: details.join(' · ')));
      }
      if (result.length >= 2) return result.take(8).toList();
    }
    return const [];
  }

  List<String> _cells(String line) {
    var value = line.trim();
    if (value.startsWith('|')) value = value.substring(1);
    if (value.endsWith('|')) value = value.substring(0, value.length - 1);
    return value
        .split('|')
        .map(_clean)
        .where((cell) => cell.isNotEmpty)
        .toList();
  }

  bool _requestsVisual(String question) => _has(question.toLowerCase(), const [
    'visual',
    'diagram',
    'flowchart',
    'flow chart',
    'timeline',
    'graph',
    'chart',
    'comparison',
    'compare',
    'step-by-step',
    'step by step',
    'math steps',
    'visually',
    'samjhao',
    'samjhaao',
    'tulna',
  ]);

  bool _has(String value, List<String> choices) => choices.any(value.contains);

  VisualKind? _kind(String? value) => switch (value?.toLowerCase()) {
    'steps' || 'math' || 'process' => VisualKind.steps,
    'flowchart' || 'flow' => VisualKind.flowchart,
    'comparison' || 'compare' => VisualKind.comparison,
    'timeline' => VisualKind.timeline,
    'chart' || 'graph' => VisualKind.chart,
    _ => null,
  };

  String _clean(String value) => value
      .replaceAll(RegExp(r'[*_`#]'), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}
