import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'config/app_config.dart';
import 'controllers/chat_controller.dart';
import 'services/attachment_service.dart';
import 'services/model_service.dart';
import 'services/ollama_service.dart';
import 'services/platform_service.dart';
import 'services/repositories.dart';
import 'ui/screens/chat_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);
  runApp(const LocalAiBootstrap());
}

class LocalAiBootstrap extends StatefulWidget {
  const LocalAiBootstrap({super.key});

  @override
  State<LocalAiBootstrap> createState() => _LocalAiBootstrapState();
}

class _LocalAiBootstrapState extends State<LocalAiBootstrap> {
  late final ChatController _controller;

  @override
  void initState() {
    super.initState();
    final platform = PlatformService();
    final ollama = OllamaService();
    _controller = ChatController(
      platform: platform,
      settingsRepository: SettingsRepository(platform),
      historyRepository: HistoryRepository(platform),
      attachmentService: AttachmentService(platform),
      ollamaService: ollama,
      modelService: ModelService(ollama),
    );
    _controller.initialize();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: AppConfig.displayName,
    debugShowCheckedModeBanner: false,
    themeMode: ThemeMode.system,
    theme: _theme(Brightness.light),
    darkTheme: _theme(Brightness.dark),
    home: ChatScreen(controller: _controller),
  );

  ThemeData _theme(Brightness brightness) {
    final scheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF2457D6),
      brightness: brightness,
    );
    return ThemeData(
      useMaterial3: true,
      colorScheme: scheme,
      scaffoldBackgroundColor: brightness == Brightness.light
          ? const Color(0xFFF4F6FA)
          : const Color(0xFF0E1117),
      appBarTheme: AppBarTheme(
        centerTitle: false,
        backgroundColor: brightness == Brightness.light
            ? const Color(0xFFF4F6FA)
            : const Color(0xFF0E1117),
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        color: scheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(color: scheme.outlineVariant),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: scheme.surfaceContainerLowest,
      ),
    );
  }
}
