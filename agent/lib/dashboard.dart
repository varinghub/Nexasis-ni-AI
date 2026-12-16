import 'planner.dart';

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class Dashboard extends StatefulWidget {
  const Dashboard({super.key});
  @override
  State<Dashboard> createState() => _DashboardState();
}

class _DashboardState extends State<Dashboard> with WidgetsBindingObserver {
  Timer? timer;
  bool reading = false;
  String data = 'Reading…';
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    refresh();
    timer = Timer.periodic(const Duration(seconds: 5), (_) => refresh());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed &&
        state != AppLifecycleState.inactive &&
        mounted &&
        ModalRoute.of(context)?.isCurrent == true)
      Navigator.pop(context);
  }

  Future<void> refresh() async {
    if (reading ||
        !mounted ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed)
      return;
    reading = true;
    try {
      final values = await Future.wait(
        ['battery', 'thermal', 'ram', 'storage'].map(
          (key) =>
              const MethodChannel('nexasis/agent')
                  .invokeMethod<String>(key)
                  .then((v) => sourcedReading(key, v ?? 'Unavailable')),
        ),
      );
      if (mounted) setState(() => data = values.join('\n\n'));
    } catch (e) {
      if (mounted) setState(() => data = 'Reading unavailable.');
    } finally {
      reading = false;
    }
  }

  @override
  void dispose() {
    timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Live diagnostics'),
    scrollable: true,
    content: Text(data),
    actions: [
      FilledButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Stop'),
      ),
    ],
  );
}
