import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class MarkdownRenderer extends StatelessWidget {
  const MarkdownRenderer({super.key, required this.markdown});

  final String markdown;

  @override
  Widget build(BuildContext context) {
    final lines = markdown.replaceAll('\r\n', '\n').split('\n');
    final widgets = <Widget>[];
    var index = 0;

    while (index < lines.length) {
      final line = lines[index];
      if (line.trim().isEmpty) {
        index++;
        continue;
      }

      if (line.trimLeft().startsWith('```')) {
        final language = line.trimLeft().substring(3).trim();
        final code = <String>[];
        index++;
        while (index < lines.length &&
            !lines[index].trimLeft().startsWith('```')) {
          code.add(lines[index]);
          index++;
        }
        if (index < lines.length) index++;
        widgets.add(CodeBlock(code: code.join('\n'), language: language));
        continue;
      }

      final heading = RegExp(r'^(#{1,6})\s+(.+)$').firstMatch(line);
      if (heading != null) {
        final level = heading.group(1)!.length;
        final style = switch (level) {
          1 => Theme.of(context).textTheme.headlineSmall,
          2 => Theme.of(context).textTheme.titleLarge,
          3 => Theme.of(context).textTheme.titleMedium,
          _ => Theme.of(context).textTheme.titleSmall,
        };
        widgets.add(
          Padding(
            padding: const EdgeInsets.only(top: 10, bottom: 5),
            child: _InlineText(heading.group(2)!, style: style),
          ),
        );
        index++;
        continue;
      }

      if (_isTableStart(lines, index)) {
        final rows = <List<String>>[_splitTableRow(lines[index])];
        index += 2;
        while (index < lines.length &&
            lines[index].contains('|') &&
            lines[index].trim().isNotEmpty) {
          rows.add(_splitTableRow(lines[index]));
          index++;
        }
        widgets.add(_MarkdownTable(rows: rows));
        continue;
      }

      if (RegExp(r'^\s*[-*+]\s+').hasMatch(line)) {
        final items = <String>[];
        while (index < lines.length) {
          final match = RegExp(r'^\s*[-*+]\s+(.+)$').firstMatch(lines[index]);
          if (match == null) break;
          items.add(match.group(1)!);
          index++;
        }
        widgets.add(_MarkdownList(items: items, numbered: false));
        continue;
      }

      if (RegExp(r'^\s*\d+\.\s+').hasMatch(line)) {
        final items = <String>[];
        while (index < lines.length) {
          final match = RegExp(r'^\s*\d+\.\s+(.+)$').firstMatch(lines[index]);
          if (match == null) break;
          items.add(match.group(1)!);
          index++;
        }
        widgets.add(_MarkdownList(items: items, numbered: true));
        continue;
      }

      if (line.trimLeft().startsWith('>')) {
        final quote = <String>[];
        while (index < lines.length &&
            lines[index].trimLeft().startsWith('>')) {
          quote.add(lines[index].trimLeft().substring(1).trimLeft());
          index++;
        }
        widgets.add(
          Container(
            width: double.infinity,
            margin: const EdgeInsets.symmetric(vertical: 6),
            padding: const EdgeInsets.fromLTRB(12, 9, 10, 9),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.primaryContainer
                  .withValues(alpha: 0.45),
              border: Border(
                left: BorderSide(
                  color: Theme.of(context).colorScheme.primary,
                  width: 4,
                ),
              ),
            ),
            child: _InlineText(quote.join('\n')),
          ),
        );
        continue;
      }

      final paragraph = <String>[line.trim()];
      index++;
      while (index < lines.length &&
          lines[index].trim().isNotEmpty &&
          !_startsSpecialBlock(lines, index)) {
        paragraph.add(lines[index].trim());
        index++;
      }
      widgets.add(
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 5),
          child: _InlineText(paragraph.join(' ')),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: widgets,
    );
  }

  bool _startsSpecialBlock(List<String> lines, int index) {
    final line = lines[index];
    return line.trimLeft().startsWith('```') ||
        RegExp(r'^#{1,6}\s+').hasMatch(line) ||
        RegExp(r'^\s*[-*+]\s+').hasMatch(line) ||
        RegExp(r'^\s*\d+\.\s+').hasMatch(line) ||
        line.trimLeft().startsWith('>') ||
        _isTableStart(lines, index);
  }

  bool _isTableStart(List<String> lines, int index) {
    if (index + 1 >= lines.length || !lines[index].contains('|')) return false;
    final separator = _splitTableRow(lines[index + 1]);
    return separator.isNotEmpty &&
        separator.every((cell) => RegExp(r'^:?-{3,}:?$').hasMatch(cell.trim()));
  }

  List<String> _splitTableRow(String line) {
    var value = line.trim();
    if (value.startsWith('|')) value = value.substring(1);
    if (value.endsWith('|')) value = value.substring(0, value.length - 1);
    return value.split('|').map((cell) => cell.trim()).toList();
  }
}

class _InlineText extends StatelessWidget {
  const _InlineText(this.text, {this.style});

  final String text;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    final base = style ?? Theme.of(context).textTheme.bodyMedium;
    final spans = <InlineSpan>[];
    final expression = RegExp(r'(`[^`]+`|\*\*[^*]+\*\*|__[^_]+__)');
    var cursor = 0;
    for (final match in expression.allMatches(text)) {
      if (match.start > cursor) {
        spans.add(TextSpan(text: text.substring(cursor, match.start)));
      }
      final token = match.group(0)!;
      if (token.startsWith('`')) {
        spans.add(
          TextSpan(
            text: token.substring(1, token.length - 1),
            style: base?.copyWith(
              fontFamily: 'monospace',
              backgroundColor: Theme.of(context)
                  .colorScheme
                  .surfaceContainerHighest,
              color: Theme.of(context).colorScheme.primary,
            ),
          ),
        );
      } else {
        spans.add(
          TextSpan(
            text: token.substring(2, token.length - 2),
            style: base?.copyWith(fontWeight: FontWeight.w700),
          ),
        );
      }
      cursor = match.end;
    }
    if (cursor < text.length) spans.add(TextSpan(text: text.substring(cursor)));
    return Text.rich(
      TextSpan(style: base?.copyWith(height: 1.45), children: spans),
    );
  }
}

class _MarkdownList extends StatelessWidget {
  const _MarkdownList({required this.items, required this.numbered});

  final List<String> items;
  final bool numbered;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Column(
      children: [
        for (var index = 0; index < items.length; index++)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 3),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 28,
                  child: Text(numbered ? '${index + 1}.' : '•'),
                ),
                Expanded(child: _InlineText(items[index])),
              ],
            ),
          ),
      ],
    ),
  );
}

class _MarkdownTable extends StatelessWidget {
  const _MarkdownTable({required this.rows});

  final List<List<String>> rows;

  @override
  Widget build(BuildContext context) {
    final columns = rows.fold<int>(
      0,
      (max, row) => row.length > max ? row.length : max,
    );
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        border: Border.all(color: Theme.of(context).dividerColor),
        borderRadius: BorderRadius.circular(10),
      ),
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Table(
          defaultColumnWidth: const IntrinsicColumnWidth(),
          border: TableBorder.symmetric(
            inside: BorderSide(color: Theme.of(context).dividerColor),
          ),
          children: [
            for (var rowIndex = 0; rowIndex < rows.length; rowIndex++)
              TableRow(
                decoration: BoxDecoration(
                  color: rowIndex == 0
                      ? Theme.of(context).colorScheme.surfaceContainerHighest
                      : null,
                ),
                children: [
                  for (var column = 0; column < columns; column++)
                    ConstrainedBox(
                      constraints: const BoxConstraints(
                        minWidth: 110,
                        maxWidth: 280,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: _InlineText(
                          column < rows[rowIndex].length
                              ? rows[rowIndex][column]
                              : '',
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(
                                fontWeight: rowIndex == 0
                                    ? FontWeight.w700
                                    : FontWeight.normal,
                              ),
                        ),
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class CodeBlock extends StatelessWidget {
  const CodeBlock({super.key, required this.code, required this.language});

  final String code;
  final String language;

  @override
  Widget build(BuildContext context) {
    final label = language.isEmpty ? 'code' : language.toLowerCase();
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF101827),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF26364F)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            color: const Color(0xFF18243A),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    label,
                    style: const TextStyle(
                      color: Color(0xFFB7C5DA),
                      fontSize: 12,
                    ),
                  ),
                ),
                TextButton.icon(
                  onPressed: () async {
                    await Clipboard.setData(ClipboardData(text: code));
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Code copied')),
                      );
                    }
                  },
                  icon: const Icon(Icons.copy_rounded, size: 16),
                  label: const Text('Copy'),
                  style: TextButton.styleFrom(
                    foregroundColor: const Color(0xFF9EC5FF),
                  ),
                ),
              ],
            ),
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.all(14),
            child: Text(
              code,
              style: const TextStyle(
                color: Color(0xFFE5EDF8),
                fontFamily: 'monospace',
                fontSize: 13,
                height: 1.45,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
