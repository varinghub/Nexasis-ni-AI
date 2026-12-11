import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../config/app_config.dart';
import '../models/app_models.dart';
import '../services/attachment_service.dart';
import '../services/model_service.dart';
import '../services/ollama_service.dart';
import '../services/platform_service.dart';
import '../services/repositories.dart';
import '../services/visual_answer_parser.dart';

class ChatController extends ChangeNotifier {
  ChatController({
    required PlatformService platform,
    required SettingsRepository settingsRepository,
    required HistoryRepository historyRepository,
    required AttachmentService attachmentService,
    required OllamaService ollamaService,
    required ModelService modelService,
  }) : this._internal(
         platform,
         settingsRepository,
         historyRepository,
         attachmentService,
         ollamaService,
         modelService,
       );

  ChatController._internal(
    this._platform,
    this._settingsRepository,
    this._historyRepository,
    this._attachmentService,
    this._ollamaService,
    this._modelService,
  ) {
    _speechSubscription = _platform.speechUpdates.listen(
      _onSpeechUpdate,
      onError: (Object error) {
        state = AssistantState.error;
        failure = AssistantFailure(
          FailureType.unknown,
          'Speech recognition error: $error',
        );
        notifyListeners();
      },
    );
    _hostClosedSubscription = _platform.hostClosures.listen((_) {
      if (!isBusy) newChat();
    });
    _ttsSubscription = _platform.ttsUpdates.listen((speaking) {
      isSpeaking = speaking;
      notifyListeners();
    });
    _backgroundCancelSubscription = _platform.backgroundCancellations.listen((
      id,
    ) {
      if (id == _activeRequestId) cancelRequest();
    });
    _generationSubscription = _platform.localGenerationUpdates.listen((update) {
      if (update['requestId'] != _activeRequestId || _activeRequestId == null) {
        return;
      }
      generationStage = update['phase'] as String? ?? generationStage;
      generationModel = update['model'] as String? ?? generationModel;
      _receivedGenerationTokens |= update['tokens'] is num;
      generationTokens =
          (update['tokens'] as num?)?.toInt() ?? generationTokens;
      final text = update['text'] as String? ?? '';
      if (text.isNotEmpty) {
        answer = text;
        generationRevision++;
      }
      notifyListeners();
    });
  }

  final PlatformService _platform;
  final SettingsRepository _settingsRepository;
  final HistoryRepository _historyRepository;
  final AttachmentService _attachmentService;
  final OllamaService _ollamaService;
  final ModelService _modelService;

  late StreamSubscription<void> _hostClosedSubscription;
  late StreamSubscription<String> _backgroundCancelSubscription;
  late StreamSubscription<SpeechUpdate> _speechSubscription;
  late StreamSubscription<bool> _ttsSubscription;
  late StreamSubscription<Map<String, dynamic>> _generationSubscription;
  Timer? _generationTimer;
  Map<String, dynamic>? _pendingJournal;
  bool _checkpointBusy = false;
  Future<void> _checkpoint() async {
    if (_checkpointBusy || _pendingJournal == null) return;
    _checkpointBusy = true;
    try {
      await _historyRepository.savePending({
        ..._pendingJournal!,
        'response': answer,
        'responseModel': generationModel,
        'responseMilliseconds': _generationClock.elapsedMilliseconds,
        'responseTokens': _receivedGenerationTokens ? generationTokens : null,
      });
    } catch (error) {
      failure = AssistantFailure(
        FailureType.unknown,
        'Recovery checkpoint failed: $error',
      );
      notifyListeners();
    } finally {
      _checkpointBusy = false;
    }
  }

  int generationSeconds = 0;
  int generationTokens = 0;
  String? generationModel;
  bool _receivedGenerationTokens = false;
  final Stopwatch _generationClock = Stopwatch();
  int generationRevision = 0;
  String generationStage = 'prompt';
  String get pendingQuestion =>
      isBusy && !_retrySavedQuestion ? _lastRequestText : '';
  String get generationStatus => switch (generationStage) {
    'attachment' => 'Reading attachment… · ${generationSeconds}s',
    'media' => 'Analyzing media… · ${generationSeconds}s',
    'prompt' => 'Reading prompt… · ${generationSeconds}s',
    _ => 'Generating… · $generationTokens tokens · ${generationSeconds}s',
  };

  bool initialized = false;
  AssistantState state = AssistantState.idle;
  AssistantFailure? failure;
  AppSettings settings = AppSettings(
    displayName: AppConfig.displayName,
    baseUrl: AppConfig.defaultBaseUrl,
  );
  List<ChatSession> sessions = [];
  ChatSession? currentSession;
  SelectedAttachment? attachment;
  String answer = '';
  String speechText = '';
  int speechRevision = 0;
  int responseRevision = 0;
  String draftText = '';
  int draftRevision = 0;
  bool isSpeaking = false;
  String? activeModel;
  String? fallbackModel;
  String? selectionReason;
  String activeRequestType = 'text';
  String connectionSummary = 'Not tested';

  bool _acceptSpeech = false;
  bool _historyUnavailable = false;
  String _speechPrefix = '';
  String _lastRequestText = '';
  bool _retrySavedQuestion = false;
  String? _retryText;
  SelectedAttachment? _retryAttachment;
  bool _retryUsesMedia = false;
  List<Map<String, dynamic>>? _retryMessages;
  bool get canRetry =>
      !isBusy && !modelOperationBusy && _lastRequestText.isNotEmpty;
  String? _activeRequestId;
  final List<Duration> _recentResponseDurations = [];
  int _healthWarningSnoozedUntilExchange = 0;

  bool get isBusy => state == AssistantState.thinking;
  bool get isListening => state == AssistantState.listening;
  List<OllamaModel> get models => _modelService.models;
  String get requestTypeLabel => switch (activeRequestType) {
    'pdf' => 'PDF model',
    'image' => 'vision model',
    _ => 'text model',
  };
  String get lastDisplayedQuestion =>
      currentSession?.messages
          .where((message) => message.role == 'user')
          .map((message) => message.content)
          .lastOrNull ??
      _lastRequestText;
  String get writtenAnswer => const VisualAnswerParser()
      .parse(answer, question: lastDisplayedQuestion)
      .markdown;
  ChatHealth get chatHealth {
    final messages = currentSession?.messages ?? const <ChatMessage>[];
    final exchanges = messages
        .where((message) => message.role == 'assistant')
        .length;
    final characters = messages.fold<int>(
      0,
      (sum, message) => sum + message.content.length,
    );
    final attachments = messages
        .where((message) => message.attachmentName != null)
        .length;
    final estimatedTokens = (characters / 4).ceil();
    final averageSeconds = _recentResponseDurations.isEmpty
        ? 0
        : _recentResponseDurations.fold<int>(
                0,
                (sum, duration) => sum + duration.inSeconds,
              ) /
              _recentResponseDurations.length;
    final level = exchanges >= 25 || estimatedTokens >= 25000
        ? ChatHealthLevel.critical
        : exchanges >= 15 || estimatedTokens >= 12500 || attachments >= 5
        ? ChatHealthLevel.heavy
        : exchanges >= 8 ||
              estimatedTokens >= 5000 ||
              (exchanges >= 4 && averageSeconds >= 45)
        ? ChatHealthLevel.growing
        : ChatHealthLevel.healthy;
    return ChatHealth(
      level: level,
      exchanges: exchanges,
      estimatedTokens: estimatedTokens,
      attachments: attachments,
    );
  }

  bool get shouldShowHealthWarning =>
      currentSession != null &&
      !currentSession!.healthWarningDismissed &&
      chatHealth.exchanges >= _healthWarningSnoozedUntilExchange &&
      chatHealth.level.index >= ChatHealthLevel.heavy.index;
  int get contextExchangeLimit => switch (settings.contextMode) {
    ContextMode.fast => 4,
    ContextMode.balanced => 8,
    ContextMode.detailed => 12,
    ContextMode.custom => settings.customContextExchanges,
  };

  Future<void> initialize() async {
    settings = await _settingsRepository.load();
    try {
      sessions = await _historyRepository.load();
      _historyUnavailable = false;
      final pending = await _historyRepository.loadPending();
      if (pending != null && pending['requestId'] is String) {
        final id = pending['requestId'] as String;
        final committed = sessions.any(
          (session) =>
              session.messages.any((message) => message.requestId == id),
        );
        if (!committed) {
          currentSession = sessions
              .where((session) => session.id == pending['sessionId'])
              .firstOrNull;
          final partial = pending['response'] as String? ?? '';
          final name = pending['attachmentName'] as String?;
          await _commitSuccessfulExchange(
            question: pending['question'] as String? ?? 'Interrupted request',
            response: partial.isEmpty
                ? '[Request interrupted before an answer was saved. Please retry.]'
                : '$partial\n\nResponse incomplete — tap Retry to continue.',
            selectedAttachment: name == null
                ? null
                : SelectedAttachment(
                    path: pending['attachmentPath'] as String? ?? '',
                    name: name,
                    mimeType: '',
                    sizeBytes: 0,
                    kind:
                        AttachmentKind.values
                            .where(
                              (kind) => kind.name == pending['attachmentKind'],
                            )
                            .firstOrNull ??
                        AttachmentKind.text,
                  ),
            pagesProcessed: null,
            requestId: id,
            contextContent: pending['contextContent'] as String?,
            reuseSavedQuestion: pending['reuseSavedQuestion'] == true,
            attachmentUsesMedia: pending['attachmentUsesMedia'] == true,
            responseModel: pending['responseModel'] as String?,
            responseMilliseconds: pending['responseMilliseconds'] as int?,
            responseTokens: pending['responseTokens'] as int?,
          );
        }
        await _historyRepository.clearPending();
      }
      newChat();
    } catch (error) {
      _historyUnavailable = true;
      _setFailure(
        AssistantFailure(
          FailureType.unknown,
          'Could not restore saved chat. Existing files were preserved. $error',
        ),
      );
    }
    initialized = true;
    notifyListeners();
    modelOperationBusy = true;
    notifyListeners();
    try {
      await _platform.restoreLocalModel();
      await refreshLocalModels();
    } catch (error) {
      connectionSummary = 'Offline · model not loaded';
      _setFailure(
        AssistantFailure(
          FailureType.unknown,
          'Model restore failed; saved chats remain available. ${error is PlatformException ? error.message : error}',
        ),
      );
    } finally {
      modelOperationBusy = false;
      notifyListeners();
    }
  }

  List<Map<String, dynamic>> localModels = [];
  bool modelOperationBusy = false;
  Future<void> refreshLocalModels() async {
    localModels = await _platform.listLocalModels();
    activeModel = localModels
        .where((m) => m['loaded'] == true)
        .map((m) => m['name'] as String)
        .firstOrNull;
    connectionSummary = activeModel == null
        ? 'Offline · no model loaded'
        : 'Offline · $activeModel';
    notifyListeners();
  }

  Future<void> localModelAction(String action, [String? name]) async {
    if (isBusy || modelOperationBusy) return;
    modelOperationBusy = true;
    notifyListeners();
    try {
      switch (action) {
        case 'import':
          await _platform.importLocalModel();
        case 'load':
          await _platform.loadLocalModel(name!);
        case 'pair':
          await _platform.pairLocalProjector(name!);
        case 'unpair':
          await _platform.removeLocalProjector(name!);
        case 'delete':
          await _platform.deleteLocalModel(name!);
        case 'unload':
          await _platform.unloadLocalModel();
      }
    } finally {
      try {
        await refreshLocalModels();
      } finally {
        modelOperationBusy = false;
        notifyListeners();
      }
    }
  }

  Future<String> testConnection(String rawAddress) async {
    final baseUrl = AppConfig.normalizeOllamaAddress(rawAddress);
    final version = await _ollamaService.testConnection(baseUrl);
    connectionSummary = 'Connected · Ollama $version';
    notifyListeners();
    return connectionSummary;
  }

  Future<void> refreshModels({String? rawAddress}) async {
    final baseUrl = AppConfig.normalizeOllamaAddress(
      rawAddress ?? settings.baseUrl,
    );
    final version = await _ollamaService.testConnection(baseUrl);
    await _modelService.refresh(baseUrl);

    String? textModel = settings.selectedTextModel;
    if (textModel != null && !models.any((model) => model.name == textModel)) {
      textModel = null;
    }
    String? visionModel = settings.selectedVisionModel;
    if (visionModel != null &&
        !models.any((model) => model.name == visionModel)) {
      visionModel = null;
    }
    // Do not replace a valid saved preference during refresh. Auto mode uses
    // its own ranking and only stores explicit Auto candidates.
    settings = settings.copyWith(
      baseUrl: baseUrl,
      selectedTextModel: textModel,
      selectedVisionModel: visionModel,
      clearTextModel: textModel == null,
      clearVisionModel: visionModel == null,
    );
    await _settingsRepository.save(settings);
    connectionSummary =
        'Connected · Ollama $version · ${models.length} model(s)';
    notifyListeners();
  }

  Future<void> saveSettings({
    required String displayName,
    required String rawAddress,
    required String? textModel,
    required String? visionModel,
    required double temperature,
    required int numPredict,
    required ContextMode contextMode,
    required int customContextExchanges,
    required ModelSelectionMode modelSelectionMode,
    required OllamaContextWindow ollamaContextWindow,
    String? autoTextModel,
    String? autoVisionModel,
  }) async {
    final baseUrl = AppConfig.normalizeOllamaAddress(rawAddress);
    settings = settings.copyWith(
      displayName: displayName.trim().isEmpty
          ? AppConfig.displayName
          : displayName.trim(),
      baseUrl: baseUrl,
      selectedTextModel: textModel,
      selectedVisionModel: visionModel,
      clearTextModel: textModel == null,
      clearVisionModel: visionModel == null,
      temperature: temperature.clamp(0.0, 1.0).toDouble(),
      numPredict: numPredict.clamp(256, 8192).toInt(),
      contextMode: contextMode,
      customContextExchanges: customContextExchanges.clamp(1, 30).toInt(),
      modelSelectionMode: modelSelectionMode,
      ollamaContextWindow: ollamaContextWindow,
      autoTextModel: autoTextModel,
      autoVisionModel: autoVisionModel,
      clearAutoTextModel: autoTextModel == null,
      clearAutoVisionModel: autoVisionModel == null,
    );
    await _settingsRepository.save(settings);
    notifyListeners();
  }

  Future<void> chooseAttachment(String source) async {
    if (isBusy) return;
    try {
      final selected = switch (source) {
        'camera' => await _attachmentService.captureImage(),
        'gallery' => await _attachmentService.pickGalleryImage(),
        _ => await _attachmentService.pickDocument(),
      };
      if (selected != null) {
        attachment = selected;
        failure = null;
        if (state == AssistantState.error ||
            state == AssistantState.cancelled) {
          state = AssistantState.idle;
        }
        notifyListeners();
      }
    } on PlatformException catch (error) {
      _setFailure(
        AssistantFailure(
          error.code == 'PERMISSION_DENIED'
              ? FailureType.permissionDenied
              : FailureType.unsupportedAttachment,
          error.message ?? 'Unable to select the attachment.',
        ),
      );
    } on AssistantFailure catch (error) {
      _setFailure(error);
    }
  }

  void removeAttachment() {
    if (isBusy) return;
    attachment = null;
    notifyListeners();
  }

  Future<void> clearInput() async {
    if (isBusy) return;
    final wasListening = isListening;
    _acceptSpeech = false;
    _speechPrefix = '';
    speechText = '';
    draftText = '';
    draftRevision++;
    attachment = null;
    if (wasListening) state = AssistantState.idle;
    notifyListeners();
    if (wasListening) await _platform.stopListening();
  }

  Future<void> toggleListening(String currentInput) async {
    if (isBusy) return;
    if (isListening) {
      await _platform.stopListening();
      state = AssistantState.idle;
      notifyListeners();
      return;
    }
    try {
      _acceptSpeech = true;
      _speechPrefix = currentInput.trimRight();
      await _platform.startListening();
      state = AssistantState.listening;
      failure = null;
      notifyListeners();
    } on PlatformException catch (error) {
      _setFailure(
        AssistantFailure(
          error.code == 'PERMISSION_DENIED'
              ? FailureType.permissionDenied
              : FailureType.unknown,
          error.message ?? 'Unable to start speech recognition.',
        ),
      );
    }
  }

  void _onSpeechUpdate(SpeechUpdate update) {
    if (!_acceptSpeech || isBusy) return;
    final separator = _speechPrefix.isEmpty ? '' : ' ';
    speechText = '$_speechPrefix$separator${update.text}'.trim();
    speechRevision++;
    if (update.isFinal) state = AssistantState.idle;
    notifyListeners();
  }

  Future<void> send(
    String rawInput, {
    String? forcedModel,
    bool retrying = false,
  }) async {
    if (isBusy || modelOperationBusy) return;
    final selectedAttachment = retrying ? _retryAttachment : attachment;
    final input = rawInput.trim();
    final question = input.isNotEmpty
        ? input
        : switch (selectedAttachment?.kind) {
            AttachmentKind.image => 'Describe the attached image.',
            AttachmentKind.audio => 'Summarize the attached audio.',
            AttachmentKind.video => 'Describe the attached video.',
            null => '',
            _ => 'Summarize the attached file.',
          };
    if (question.isEmpty) return;
    if (_historyUnavailable) {
      _setFailure(
        const AssistantFailure(
          FailureType.unknown,
          'Saved history could not be loaded. Sending is paused to protect your old chats.',
        ),
      );
      return;
    }
    final wasListening = isListening;
    _acceptSpeech = false;
    if (wasListening) unawaited(_platform.stopListening());
    draftText = '';
    draftRevision++;
    if (!retrying) {
      _retrySavedQuestion = false;
      _retryText = null;
      _retryMessages = null;
      _retryAttachment = selectedAttachment;
      _retryUsesMedia = false;
    }
    final useMedia = retrying && _retryText != null
        ? _retryUsesMedia
        : _usesNativeMedia(selectedAttachment?.kind, question);
    _lastRequestText = question;
    failure = null;
    state = AssistantState.thinking;
    final requestId = _newId('local');
    _activeRequestId = requestId;
    answer = '';
    generationSeconds = 0;
    generationTokens = 0;
    generationModel = null;
    _receivedGenerationTokens = false;
    _generationClock
      ..reset()
      ..start();
    generationStage = 'prompt';
    _generationTimer?.cancel();
    _generationTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      generationSeconds = _generationClock.elapsed.inSeconds;
      if (generationSeconds % 2 == 0) unawaited(_checkpoint());
      notifyListeners();
    });
    selectionReason = 'On-device llama.cpp · no network · no RAG';
    notifyListeners();
    try {
      _pendingJournal = {
        'requestId': requestId,
        'sessionId': currentSession?.id,
        'question': question,
        'reuseSavedQuestion': _retrySavedQuestion,
        'attachmentName': selectedAttachment?.name,
        'attachmentPath': selectedAttachment?.path,
        'attachmentKind': selectedAttachment?.kind.name,
        'attachmentUsesMedia': useMedia,
        'response': '',
      };
      await _platform.beginBackgroundTask(requestId);
      if (_activeRequestId != requestId) return;
      await _historyRepository.savePending(_pendingJournal!);
      if (_activeRequestId != requestId) return;
      if (selectedAttachment != null) {
        generationStage = 'attachment';
        notifyListeners();
      }
      final prepared =
          useMedia ||
              (retrying && _retryText != null) ||
              selectedAttachment == null
          ? null
          : await _attachmentService.prepare(selectedAttachment);
      if (_activeRequestId != requestId) return;
      generationStage = 'prompt';
      notifyListeners();
      final requestText = retrying && _retryText != null
          ? _retryText!
          : question + (prepared?.promptNote ?? '');
      _pendingJournal!['contextContent'] = requestText;
      await _historyRepository.savePending({
        ..._pendingJournal!,
        'response': answer,
      });
      if (_activeRequestId != requestId) return;
      final messages = retrying && _retryMessages != null
          ? _retryMessages!
                .map((message) => Map<String, dynamic>.from(message))
                .toList()
          : (_contextMessages()..add({'role': 'user', 'content': requestText}));
      if (messages.isNotEmpty && messages.first['role'] == 'system') {
        final base = messages.first['content']?.toString() ?? '';
        final alreadyHasLanguageRule =
            base.contains('LANGUAGE RULE:') ||
            base.contains('LANGUAGE OVERRIDE:');
        messages[0] = {
          'role': 'system',
          'content': alreadyHasLanguageRule
              ? base
              : '$base\n\n${AppConfig.languageInstruction(question)}',
        };
      }
      _retryText = requestText;
      _retryUsesMedia = useMedia;
      _retryMessages = messages
          .map((message) => Map<String, dynamic>.from(message))
          .toList();
      final response = await _platform.generateLocal(
        messages,
        settings.temperature,
        requestId: requestId,
        media: useMedia ? selectedAttachment : null,
      );
      if (_activeRequestId != requestId) return;
      _generationClock.stop();
      generationSeconds = _generationClock.elapsed.inSeconds;
      if (response.trim().isEmpty) {
        throw PlatformException(
          code: 'EMPTY_RESPONSE',
          message: 'Empty model response. Try a shorter question.',
        );
      }
      await _commitSuccessfulExchange(
        question: question,
        response: response,
        selectedAttachment: selectedAttachment,
        pagesProcessed: prepared?.pagesProcessed,
        contextContent: selectedAttachment == null ? null : requestText,
        requestId: requestId,
        reuseSavedQuestion: _retrySavedQuestion,
        attachmentUsesMedia: useMedia,
        responseModel: generationModel,
        responseMilliseconds: _generationClock.elapsedMilliseconds,
        responseTokens: _receivedGenerationTokens ? generationTokens : null,
      );
      _retrySavedQuestion = true;
      _pendingJournal = null;
      await _historyRepository.clearPending();
      attachment = null;
      answer = response;
      responseRevision++;
      state = AssistantState.responding;
      _recentResponseDurations.add(_generationClock.elapsed);
      if (_recentResponseDurations.length > 5) {
        _recentResponseDurations.removeAt(0);
      }
    } catch (error) {
      if (_activeRequestId != requestId) return;
      _setFailure(
        AssistantFailure(
          FailureType.unknown,
          error is PlatformException
              ? error.message ?? error.code
              : error.toString(),
        ),
      );
    } finally {
      await _platform.endBackgroundTask(requestId).catchError((Object _) {});
      if (_activeRequestId == requestId) {
        _generationClock.stop();
        _generationTimer?.cancel();
        _activeRequestId = null;
        notifyListeners();
      }
    }
  }

  Future<void> retryWithAlternative() => retry();

  bool _usesNativeMedia(AttachmentKind? kind, String question) {
    if (kind == AttachmentKind.audio || kind == AttachmentKind.video) {
      return true;
    }
    if (kind != AttachmentKind.image && kind != AttachmentKind.pdf) {
      return false;
    }
    final vision = localModels.any(
      (m) => m['loaded'] == true && m['vision'] == true,
    );
    final visualRequest = RegExp(
      r'\b(describe|diagrams?|visual|kaisa|kaisi|dikhta|dikhti|dikh|dikhai)\b|दिख|वर्णन',
      caseSensitive: false,
    ).hasMatch(question);
    final textRequest = RegExp(
      r'\b(ocr|text|error|errors|transcribe|likha|likhe)\b|लिखा',
      caseSensitive: false,
    ).hasMatch(question);
    if (visualRequest) return true;
    if (textRequest) return false;
    return kind == AttachmentKind.image || vision;
  }

  List<Map<String, dynamic>> _contextMessages({
    bool reduced = false,
    int? endExclusive,
  }) {
    final result = <Map<String, dynamic>>[
      {'role': 'system', 'content': AppConfig.systemPrompt.trim()},
    ];
    final session = currentSession;
    final allMessages = session?.messages ?? const <ChatMessage>[];
    final start = (session?.contextStartIndex ?? 0).clamp(
      0,
      allMessages.length,
    );
    final messages = allMessages
        .take(endExclusive ?? allMessages.length)
        .skip(start)
        .toList();
    final maxMessages = (contextExchangeLimit * 2).clamp(2, 60);
    final normalCharacters = switch (settings.contextMode) {
      ContextMode.fast => 16000,
      ContextMode.balanced => 32000,
      ContextMode.detailed => 48000,
      ContextMode.custom => (settings.customContextExchanges * 4000).clamp(
        8000,
        64000,
      ),
    };
    final maxCharacters = reduced
        ? (normalCharacters ~/ 2).clamp(4000, 32000)
        : normalCharacters;
    var characters = 0;
    final selected = <ChatMessage>[];
    for (final message in messages.reversed) {
      if (message.role == 'assistant' &&
          selected.lastOrNull?.role == 'assistant') {
        continue;
      }
      if (selected.length >= maxMessages) break;
      if (characters + message.content.length > maxCharacters) {
        break;
      }
      selected.add(message);
      characters += message.content.length;
    }
    for (final message in selected.reversed) {
      result.add({
        'role': message.role,
        'content': message.contextContent ?? message.content,
      });
    }
    return result;
  }

  Future<void> _commitSuccessfulExchange({
    required String question,
    required String response,
    required SelectedAttachment? selectedAttachment,
    required int? pagesProcessed,
    String? contextContent,
    String? requestId,
    bool reuseSavedQuestion = false,
    bool attachmentUsesMedia = false,
    String? responseModel,
    int? responseMilliseconds,
    int? responseTokens,
  }) async {
    final now = DateTime.now();
    final userMessage = ChatMessage(
      role: 'user',
      content: question,
      requestId: requestId,
      contextContent: contextContent,
      createdAt: now,
      attachmentName: selectedAttachment?.name,
      attachmentPath: selectedAttachment?.path,
      attachmentKind: selectedAttachment?.kind.name,
      attachmentUsesMedia: attachmentUsesMedia,
      pagesProcessed: pagesProcessed,
    );
    final assistantMessage = ChatMessage(
      role: 'assistant',
      content: response,
      createdAt: now,
      requestId: requestId,
      responseModel: responseModel,
      responseMilliseconds: responseMilliseconds,
      responseTokens: responseTokens,
    );

    if (currentSession == null) {
      currentSession = ChatSession(
        id: _newId('chat'),
        title: titleFromQuestion(
          question,
          attachmentName: selectedAttachment?.name,
        ),
        messages: [userMessage, assistantMessage],
        updatedAt: now,
      );
      sessions.insert(0, currentSession!);
    } else {
      final nextMessages = [
        ...currentSession!.messages,
        if (!reuseSavedQuestion) userMessage,
        assistantMessage,
      ];
      var title = currentSession!.title;
      if (title == 'New Chat' && isMeaningfulQuestion(question)) {
        title = titleFromQuestion(question);
      }
      currentSession = currentSession!.copyWith(
        title: title,
        messages: nextMessages,
        updatedAt: now,
      );
      sessions.removeWhere((session) => session.id == currentSession!.id);
      sessions.insert(0, currentSession!);
    }
    await _historyRepository.save(sessions);
  }

  static bool isMeaningfulQuestion(String question) {
    final normalized = question.trim().toLowerCase().replaceAll(
      RegExp(r'[^a-z0-9\u0900-\u097f]+'),
      '',
    );
    const generic = {'hi', 'hello', 'hey', 'ok', 'okay', 'thanks', 'thankyou'};
    return normalized.length >= 5 && !generic.contains(normalized);
  }

  static String titleFromQuestion(String question, {String? attachmentName}) {
    if (!isMeaningfulQuestion(question)) {
      if (attachmentName != null && attachmentName.trim().isNotEmpty) {
        return 'Analyse ${attachmentName.trim()}';
      }
      return 'New Chat';
    }
    final oneLine = question.replaceAll(RegExp(r'\s+'), ' ').trim();
    return oneLine.length <= 54 ? oneLine : '${oneLine.substring(0, 51)}…';
  }

  void newChat() {
    if (isBusy) return;
    unawaited(clearInput());
    currentSession = null;
    _lastRequestText = '';
    _retrySavedQuestion = false;
    _retryText = null;
    _retryMessages = null;
    _retryAttachment = null;
    _retryUsesMedia = false;
    answer = '';
    failure = null;
    state = AssistantState.idle;
    attachment = null;
    draftText = '';
    draftRevision++;
    selectionReason = null;
    _modelService.resetSessionFailures();
    notifyListeners();
  }

  void selectSession(ChatSession session) {
    if (isBusy) return;
    currentSession = session;
    final lastUser = session.messages.lastIndexWhere(
      (message) => message.role == 'user',
    );
    _lastRequestText = lastUser < 0 ? '' : session.messages[lastUser].content;
    _retrySavedQuestion = lastUser >= 0;
    _retryText = null;
    _retryMessages = null;
    _retryAttachment = null;
    _retryUsesMedia = false;
    if (lastUser >= 0) {
      final user = session.messages[lastUser];
      _retryUsesMedia = user.attachmentUsesMedia;
      _retryText =
          user.contextContent ??
          (user.attachmentName == null ? user.content : null);
      if (user.attachmentName != null) {
        _retryAttachment = SelectedAttachment(
          path: user.attachmentPath ?? '',
          name: user.attachmentName!,
          mimeType: '',
          sizeBytes: 0,
          kind:
              AttachmentKind.values
                  .where((kind) => kind.name == user.attachmentKind)
                  .firstOrNull ??
              AttachmentKind.text,
        );
      }
      if (_retryText != null) {
        _retryMessages = _contextMessages(endExclusive: lastUser)
          ..add({'role': 'user', 'content': _retryText});
      }
    }
    answer =
        session.messages
            .where((message) => message.role == 'assistant')
            .map((message) => message.content)
            .lastOrNull ??
        '';
    failure = null;
    state = answer.isEmpty ? AssistantState.idle : AssistantState.responding;
    attachment = null;
    draftText = '';
    draftRevision++;
    selectionReason = null;
    _modelService.resetSessionFailures();
    notifyListeners();
  }

  Future<void> deleteSession(String id) async {
    sessions.removeWhere((session) => session.id == id);
    if (currentSession?.id == id) newChat();
    await _historyRepository.save(sessions);
    notifyListeners();
  }

  Future<void> clearAllHistory() async {
    sessions = [];
    currentSession = null;
    answer = '';
    state = AssistantState.idle;
    await _historyRepository.save(sessions);
    notifyListeners();
  }

  Future<void> clearCurrentAiContext() async {
    if (currentSession == null || isBusy) return;
    currentSession = currentSession!.copyWith(
      contextStartIndex: currentSession!.messages.length,
      healthWarningDismissed: true,
    );
    _replaceCurrentSession();
    await _historyRepository.save(sessions);
    notifyListeners();
  }

  Future<void> dismissHealthWarning() async {
    if (currentSession == null) return;
    currentSession = currentSession!.copyWith(healthWarningDismissed: true);
    _replaceCurrentSession();
    await _historyRepository.save(sessions);
    notifyListeners();
  }

  void snoozeHealthWarning() {
    _healthWarningSnoozedUntilExchange = chatHealth.exchanges + 3;
    notifyListeners();
  }

  String buildHandoffPrompt() {
    final session = currentSession;
    if (session == null) return '';
    final userQuestions = session.messages
        .where((message) => message.role == 'user')
        .map((message) => '- ${_compact(message.content, 220)}')
        .take(12)
        .join('\n');
    final recent = session.messages.reversed
        .take(6)
        .toList()
        .reversed
        .map((message) {
          final role = message.role == 'user' ? 'User' : 'Assistant';
          return '### $role\n${_compact(message.content, 700)}';
        })
        .join('\n\n');
    final attachments = session.messages
        .where((message) => message.attachmentName != null)
        .map(
          (message) =>
              '- ${message.attachmentName} (${message.attachmentKind ?? 'file'})',
        )
        .toSet()
        .join('\n');
    return '''# Continue Previous Conversation

Continue the project/conversation using this structured handoff. Verify uncertain details before acting.

## Previous conversation
- Title: ${session.title}
- Local reference: ${session.id}
- Exchanges: ${session.messages.where((message) => message.role == 'assistant').length}

## Questions and objectives discussed
$userQuestions

${attachments.isEmpty ? '' : '## Referenced attachments\n$attachments\n\n'}## Recent essential context
$recent

## Next action
Continue from the latest pending requirement. Preserve confirmed decisions and ask before making assumptions.''';
  }

  void continueInNewChat(String handoffPrompt) {
    if (isBusy || handoffPrompt.trim().isEmpty) return;
    currentSession = null;
    answer = '';
    failure = null;
    attachment = null;
    state = AssistantState.idle;
    draftText = handoffPrompt.trim();
    draftRevision++;
    _healthWarningSnoozedUntilExchange = 0;
    notifyListeners();
  }

  void _replaceCurrentSession() {
    final session = currentSession;
    if (session == null) return;
    sessions.removeWhere((item) => item.id == session.id);
    sessions.insert(0, session);
  }

  static String _compact(String value, int maxLength) {
    final compact = value.replaceAll(RegExp(r'\s+'), ' ').trim();
    return compact.length <= maxLength
        ? compact
        : '${compact.substring(0, maxLength - 1)}…';
  }

  void cancelRequest() {
    final requestId = _activeRequestId;
    if (requestId == null) return;
    _activeRequestId = null;
    _generationClock.stop();
    _generationTimer?.cancel();
    unawaited(_checkpoint());
    unawaited(_platform.cancelLocalGeneration().catchError((Object _) {}));
    unawaited(_platform.endBackgroundTask(requestId).catchError((Object _) {}));
    failure = const AssistantFailure(
      FailureType.requestCancelled,
      'Request cancelled. Your selected attachment has been kept.',
    );
    state = AssistantState.cancelled;
    notifyListeners();
  }

  Future<void> retry() =>
      send(_lastRequestText, forcedModel: activeModel, retrying: true);

  Future<void> toggleSpeaking() async {
    try {
      if (isSpeaking) {
        await _platform.stopSpeaking();
        isSpeaking = false;
      } else if (answer.isNotEmpty) {
        await _platform.speak(_plainText(writtenAnswer));
        isSpeaking = true;
      }
      notifyListeners();
    } on PlatformException catch (error) {
      _setFailure(
        AssistantFailure(
          FailureType.unknown,
          error.message ?? 'Text-to-speech is unavailable.',
        ),
      );
    }
  }

  Future<void> shareAnswer() async {
    try {
      if (answer.isNotEmpty) await _platform.shareText(writtenAnswer);
    } on PlatformException catch (error) {
      _setFailure(
        AssistantFailure(
          FailureType.unknown,
          error.message ?? 'Unable to share the answer.',
        ),
      );
    }
  }

  void _setFailure(AssistantFailure error) {
    failure = error;
    state = AssistantState.error;
    notifyListeners();
  }

  String _plainText(String markdown) => markdown
      .replaceAll(RegExp(r'```[^\n]*\n?'), '')
      .replaceAll('`', '')
      .replaceAll(RegExp(r'^#{1,6}\s+', multiLine: true), '')
      .replaceAll(RegExp(r'^>\s?', multiLine: true), '')
      .replaceAll(RegExp(r'[*_~]'), '');

  String _newId(String prefix) =>
      '$prefix-${DateTime.now().microsecondsSinceEpoch}-${Random.secure().nextInt(1 << 20)}';

  @override
  void dispose() {
    _generationTimer?.cancel();
    _hostClosedSubscription.cancel();
    _backgroundCancelSubscription.cancel();
    _generationSubscription.cancel();
    _speechSubscription.cancel();
    _ttsSubscription.cancel();
    _ollamaService.dispose();
    _platform.dispose();
    super.dispose();
  }
}

extension FirstOrNullExtension<T> on Iterable<T> {
  T? get firstOrNull => isEmpty ? null : first;
  T? get lastOrNull => isEmpty ? null : last;
}
