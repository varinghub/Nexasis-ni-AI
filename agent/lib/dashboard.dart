import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

typedef Sample = Map<String, dynamic>;
const severity = [
  'None',
  'Light',
  'Moderate',
  'Severe',
  'Critical',
  'Emergency',
  'Shutdown',
];
String report(Sample s) {
  final notes = <String>[];
  if (s['low'] == true)
    notes.add(
      'Android reports low RAM. Unload the model or close unused apps.',
    );
  if (s['thermal'] >= 3)
    notes.add('High thermal stress. Pause heavy tasks and let the phone cool.');
  if (s['diskTotal'] > 0 && s['disk'] / s['diskTotal'] < 0.1)
    notes.add('Less than 10% free storage on the data partition.');
  if (s['battery'] != null && s['battery'] < 15)
    notes.add('Battery below 15%.');
  if (s['temperature'] == null) notes.add('Battery temperature unavailable.');
  return notes.isEmpty
      ? 'No low RAM, storage, battery level or severe thermal alerts in this sample.'
      : notes.join('\n');
}

class Dashboard extends StatefulWidget {
  final List<Sample> samples;
  final Future<void> Function() save;
  final bool live;
  const Dashboard({
    super.key,
    required this.samples,
    required this.save,
    required this.live,
  });
  @override
  State<Dashboard> createState() => _DashboardState();
}

class _DashboardState extends State<Dashboard> with WidgetsBindingObserver {
  Timer? timer;
  bool reading = false, stopped = false;
  String? error;
  @override
  void initState() {
    super.initState();
    if (widget.live) {
      WidgetsBinding.instance.addObserver(this);
      refresh();
      timer = Timer.periodic(const Duration(seconds: 5), (_) => refresh());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed &&
        state != AppLifecycleState.inactive)
      stop();
  }

  void stop() {
    if (stopped) return;
    stopped = true;
    timer?.cancel();
    if (mounted && ModalRoute.of(context)?.isCurrent == true)
      Navigator.pop(context);
  }

  Future<void> refresh() async {
    if (reading ||
        stopped ||
        !mounted ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed)
      return;
    reading = true;
    try {
      final s = await const MethodChannel('nexasis/agent')
          .invokeMapMethod<String, dynamic>('snapshot');
      if (!mounted || stopped || s == null) return;
      setState(() {
        widget.samples.add(s);
        if (widget.samples.length > 360) widget.samples.removeAt(0);
        error = null;
      });
      if (widget.samples.length % 6 == 0 || widget.samples.length == 1)
        await widget.save();
    } catch (e) {
      if (mounted)
        setState(() => error = 'Could not read or save this sample.');
    } finally {
      reading = false;
    }
  }

  @override
  void dispose() {
    stopped = true;
    timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Widget metric(String key, String title, String unit) {
    final values = widget.samples
        .map((e) => (e[key] as num?)?.toDouble())
        .toList();
    final available = values.whereType<double>().toList();
    if (available.isEmpty) return Text('$title unavailable');
    final low = available.reduce((a, b) => a < b ? a : b);
    final high = available.reduce((a, b) => a > b ? a : b);
    final color = Theme.of(context).colorScheme.primary;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '$title  ${values.last?.toStringAsFixed(1) ?? "—"} $unit',
            style: Theme.of(context).textTheme.titleSmall,
          ),
          SizedBox(
            height: 48,
            width: double.infinity,
            child: CustomPaint(painter: Trend(values, low, high, color)),
          ),
          Text(
            'Min ${low.toStringAsFixed(1)}   Max ${high.toStringAsFixed(1)}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.samples.lastOrNull;
    return AlertDialog(
      title: Text(widget.live ? 'Live diagnostics' : 'Saved readings'),
      content: SizedBox(
        width: 380,
        child: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (error != null) Text(error!),
              if (s == null)
                Text(widget.live ? 'Sampling…' : 'No saved readings yet.'),
              if (s != null) ...[
                Text(
                  'Last sample • ${DateTime.fromMillisecondsSinceEpoch(s["time"]).toString().split(".").first}',
                ),
                Text(
                  '${widget.samples.length} samples • oldest to newest, gaps between sessions omitted',
                ),
                const Divider(),
                Text(report(s)),
                Text(
                  'Thermal severity • ${severity.elementAtOrNull(s["thermal"]) ?? "Unknown"}',
                ),
                Text('Power saver • ${s["saver"] ? "On" : "Off"}'),
                metric('temperature', 'Battery sensor', '°C'),
                metric('battery', 'Battery level', '%'),
                metric('thermal', 'Thermal severity', '/ 6'),
                metric('ram', 'Available RAM', 'GiB'),
                metric('disk', 'Free storage', 'GiB'),
                const Text(
                  'Android battery, power and memory services • storage on the data partition. Each graph uses its own scale.',
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        FilledButton(
          onPressed: stop,
          child: Text(widget.live ? 'Stop' : 'Close'),
        ),
      ],
    );
  }
}

class Trend extends CustomPainter {
  final List<double?> values;
  final double low, high;
  final Color color;
  Trend(this.values, this.low, this.high, this.color);
  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint()
      ..color = color
      ..strokeWidth = 2;
    Offset? previous;
    for (var i = 0; i < values.length; i++) {
      final v = values[i];
      if (v == null) {
        previous = null;
        continue;
      }
      final point = Offset(
        values.length == 1
            ? size.width / 2
            : i * size.width / (values.length - 1),
        high == low
            ? size.height / 2
            : 4 + (high - v) / (high - low) * (size.height - 8),
      );
      if (previous != null) canvas.drawLine(previous, point, pen);
      if (i == values.length - 1 || previous == null)
        canvas.drawCircle(point, 3, pen);
      previous = point;
    }
  }

  @override
  bool shouldRepaint(Trend old) => true;
}
