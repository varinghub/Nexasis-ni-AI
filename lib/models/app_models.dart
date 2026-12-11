enum AssistantState { idle, listening, thinking, responding, error, cancelled }

enum ContextMode { fast, balanced, detailed, custom }

enum OllamaContextWindow { auto, ctx4096, ctx8192, ctx16384 }

enum ModelSelectionMode { auto, manual }

enum ChatHealthLevel { healthy, growing, heavy, critical }

class ChatHealth {
  const ChatHealth({
    required this.level,
    required this.exchanges,
    required this.estimatedTokens,
    required this.attachments,
  });

  final ChatHealthLevel level;
  final int exchanges;
  final int estimatedTokens;
  final int attachments;
}

enum FailureType {
  serverUnreachable,
  firewallOrNetwork,
  connectionTimeout,
  modelNotInstalled,
  emptyModelResponse,
  unsupportedAttachment,
  modelDoesNotSupportImages,
  contextWindowExceeded,
  malformedOllamaResponse,
  invalidOllamaResponse,
  ollamaServerError,
  requestCancelled,
  permissionDenied,
  unknown,
}

class AssistantFailure implements Exception {
  const AssistantFailure(
    this.type,
    this.message, {
    this.cause,
    this.httpStatus,
  });

  final FailureType type;
  final String message;
  final Object? cause;
  final int? httpStatus;

  @override
  String toString() => message;
}

enum AttachmentKind { image, pdf, text, audio, video, document }

class SelectedAttachment {
  const SelectedAttachment({
    required this.path,
    required this.name,
    required this.mimeType,
    required this.sizeBytes,
    required this.kind,
    this.pageCount,
  });

  final String path;
  final String name;
  final String mimeType;
  final int sizeBytes;
  final AttachmentKind kind;
  final int? pageCount;

  SelectedAttachment copyWith({int? pageCount}) => SelectedAttachment(
    path: path,
    name: name,
    mimeType: mimeType,
    sizeBytes: sizeBytes,
    kind: kind,
    pageCount: pageCount ?? this.pageCount,
  );
}

class PreparedAttachment {
  const PreparedAttachment({
    required this.promptNote,
    this.images = const [],
    this.pagesProcessed,
    this.optimizedImageWidth,
    this.optimizedImageHeight,
    this.optimizedImageSizeBytes,
  });

  final String promptNote;
  final List<String> images;
  final int? pagesProcessed;
  final int? optimizedImageWidth;
  final int? optimizedImageHeight;
  final int? optimizedImageSizeBytes;
}

class ChatMessage {
  const ChatMessage({
    required this.role,
    required this.content,
    required this.createdAt,
    this.contextContent,
    this.requestId,
    this.attachmentName,
    this.attachmentPath,
    this.attachmentKind,
    this.attachmentUsesMedia = false,
    this.pagesProcessed,
    this.responseModel,
    this.responseMilliseconds,
    this.responseTokens,
  });

  final String role;
  final String content;
  final String? contextContent;
  final String? requestId;
  final DateTime createdAt;
  final String? attachmentName;
  final String? attachmentPath;
  final String? attachmentKind;
  final bool attachmentUsesMedia;
  final int? pagesProcessed;
  final String? responseModel;
  final int? responseMilliseconds;
  final int? responseTokens;

  String? get responseMetadata {
    final parts = [
      ?responseModel,
      if (responseMilliseconds != null)
        '${(responseMilliseconds! / 1000).toStringAsFixed(1)}s',
      if (responseTokens != null) '$responseTokens tokens',
    ];
    return parts.isEmpty ? null : parts.join(' · ');
  }

  Map<String, dynamic> toJson() => {
    'role': role,
    if (requestId != null) 'requestId': requestId,
    'content': content,
    if (contextContent != null) 'contextContent': contextContent,
    'createdAt': createdAt.toIso8601String(),
    if (attachmentName != null) 'attachmentName': attachmentName,
    if (attachmentPath != null) 'attachmentPath': attachmentPath,
    if (attachmentKind != null) 'attachmentKind': attachmentKind,
    if (attachmentUsesMedia) 'attachmentUsesMedia': true,
    if (pagesProcessed != null) 'pagesProcessed': pagesProcessed,
    if (responseModel != null) 'responseModel': responseModel,
    if (responseMilliseconds != null)
      'responseMilliseconds': responseMilliseconds,
    if (responseTokens != null) 'responseTokens': responseTokens,
  };

  factory ChatMessage.fromJson(Map<String, dynamic> json) => ChatMessage(
    role: json['role'] as String? ?? 'user',
    requestId: json['requestId'] as String?,
    content: json['content'] as String? ?? '',
    contextContent: json['contextContent'] as String?,
    createdAt:
        DateTime.tryParse(json['createdAt'] as String? ?? '') ?? DateTime.now(),
    attachmentName: json['attachmentName'] as String?,
    attachmentPath: json['attachmentPath'] as String?,
    attachmentKind: json['attachmentKind'] as String?,
    attachmentUsesMedia: json['attachmentUsesMedia'] == true,
    pagesProcessed: json['pagesProcessed'] as int?,
    responseModel: json['responseModel'] as String?,
    responseMilliseconds: json['responseMilliseconds'] as int?,
    responseTokens: json['responseTokens'] as int?,
  );
}

class ChatSession {
  const ChatSession({
    required this.id,
    required this.title,
    required this.messages,
    required this.updatedAt,
    this.contextStartIndex = 0,
    this.healthWarningDismissed = false,
  });

  final String id;
  final String title;
  final List<ChatMessage> messages;
  final DateTime updatedAt;
  final int contextStartIndex;
  final bool healthWarningDismissed;

  ChatSession copyWith({
    String? title,
    List<ChatMessage>? messages,
    DateTime? updatedAt,
    int? contextStartIndex,
    bool? healthWarningDismissed,
  }) => ChatSession(
    id: id,
    title: title ?? this.title,
    messages: messages ?? this.messages,
    updatedAt: updatedAt ?? this.updatedAt,
    contextStartIndex: contextStartIndex ?? this.contextStartIndex,
    healthWarningDismissed:
        healthWarningDismissed ?? this.healthWarningDismissed,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'updatedAt': updatedAt.toIso8601String(),
    'messages': messages.map((message) => message.toJson()).toList(),
    'contextStartIndex': contextStartIndex,
    'healthWarningDismissed': healthWarningDismissed,
  };

  factory ChatSession.fromJson(Map<String, dynamic> json) => ChatSession(
    id: json['id'] as String,
    title: json['title'] as String? ?? 'New Chat',
    updatedAt:
        DateTime.tryParse(json['updatedAt'] as String? ?? '') ?? DateTime.now(),
    messages: (json['messages'] as List<dynamic>? ?? [])
        .whereType<Map<String, dynamic>>()
        .map(ChatMessage.fromJson)
        .toList(),
    contextStartIndex: json['contextStartIndex'] as int? ?? 0,
    healthWarningDismissed: json['healthWarningDismissed'] as bool? ?? false,
  );
}

enum ModelVisionCapability { yes, no, unknown }

class OllamaModel {
  const OllamaModel({
    required this.name,
    this.visionCapability = ModelVisionCapability.unknown,
    this.family,
    this.parameterSize,
    this.contextLength,
  });

  final String name;
  final ModelVisionCapability visionCapability;
  final String? family;
  final String? parameterSize;
  final int? contextLength;

  bool get isVisionCapable => visionCapability == ModelVisionCapability.yes;

  OllamaModel copyWith({
    ModelVisionCapability? visionCapability,
    String? family,
    String? parameterSize,
    int? contextLength,
  }) => OllamaModel(
    name: name,
    visionCapability: visionCapability ?? this.visionCapability,
    family: family ?? this.family,
    parameterSize: parameterSize ?? this.parameterSize,
    contextLength: contextLength ?? this.contextLength,
  );
}

class AppSettings {
  const AppSettings({
    required this.displayName,
    required this.baseUrl,
    this.selectedTextModel,
    this.selectedVisionModel,
    this.temperature = 0.3,
    this.numPredict = 2000,
    this.contextMode = ContextMode.balanced,
    this.customContextExchanges = 8,
    this.modelSelectionMode = ModelSelectionMode.auto,
    this.ollamaContextWindow = OllamaContextWindow.auto,
    this.autoTextModel,
    this.autoVisionModel,
  });

  final String displayName;
  final String baseUrl;
  // These are manual preferences and remain preserved across Auto mode.
  final String? selectedTextModel;
  final String? selectedVisionModel;
  final double temperature;
  final int numPredict;
  final ContextMode contextMode;
  final int customContextExchanges;
  final ModelSelectionMode modelSelectionMode;
  final OllamaContextWindow ollamaContextWindow;
  final String? autoTextModel;
  final String? autoVisionModel;

  AppSettings copyWith({
    String? displayName,
    String? baseUrl,
    String? selectedTextModel,
    String? selectedVisionModel,
    double? temperature,
    int? numPredict,
    ContextMode? contextMode,
    int? customContextExchanges,
    ModelSelectionMode? modelSelectionMode,
    OllamaContextWindow? ollamaContextWindow,
    String? autoTextModel,
    String? autoVisionModel,
    bool clearTextModel = false,
    bool clearVisionModel = false,
    bool clearAutoTextModel = false,
    bool clearAutoVisionModel = false,
  }) => AppSettings(
    displayName: displayName ?? this.displayName,
    baseUrl: baseUrl ?? this.baseUrl,
    selectedTextModel: clearTextModel
        ? null
        : selectedTextModel ?? this.selectedTextModel,
    selectedVisionModel: clearVisionModel
        ? null
        : selectedVisionModel ?? this.selectedVisionModel,
    temperature: temperature ?? this.temperature,
    numPredict: numPredict ?? this.numPredict,
    contextMode: contextMode ?? this.contextMode,
    customContextExchanges:
        customContextExchanges ?? this.customContextExchanges,
    modelSelectionMode: modelSelectionMode ?? this.modelSelectionMode,
    ollamaContextWindow: ollamaContextWindow ?? this.ollamaContextWindow,
    autoTextModel: clearAutoTextModel
        ? null
        : autoTextModel ?? this.autoTextModel,
    autoVisionModel: clearAutoVisionModel
        ? null
        : autoVisionModel ?? this.autoVisionModel,
  );

  Map<String, dynamic> toJson() => {
    'displayName': displayName,
    'baseUrl': baseUrl,
    'selectedTextModel': selectedTextModel,
    'selectedVisionModel': selectedVisionModel,
    'temperature': temperature,
    'numPredict': numPredict,
    'contextMode': contextMode.name,
    'customContextExchanges': customContextExchanges,
    'modelSelectionMode': modelSelectionMode.name,
    'ollamaContextWindow': switch (ollamaContextWindow) {
      OllamaContextWindow.auto => 'auto',
      OllamaContextWindow.ctx4096 => '4096',
      OllamaContextWindow.ctx8192 => '8192',
      OllamaContextWindow.ctx16384 => '16384',
    },
    'autoTextModel': autoTextModel,
    'autoVisionModel': autoVisionModel,
  };

  factory AppSettings.fromJson(
    Map<String, dynamic> json,
    AppSettings defaults,
  ) {
    final rawPredict = (json['numPredict'] as num?)?.toInt();
    return AppSettings(
      displayName: json['displayName'] as String? ?? defaults.displayName,
      baseUrl: json['baseUrl'] as String? ?? defaults.baseUrl,
      selectedTextModel: json['selectedTextModel'] as String?,
      selectedVisionModel: json['selectedVisionModel'] as String?,
      temperature:
          (json['temperature'] as num?)
              ?.toDouble()
              .clamp(0.0, 1.0)
              .toDouble() ??
          defaults.temperature,
      numPredict: rawPredict == null
          ? defaults.numPredict
          : rawPredict.clamp(256, 8192).toInt(),
      contextMode: ContextMode.values.firstWhere(
        (mode) => mode.name == json['contextMode'],
        orElse: () => defaults.contextMode,
      ),
      customContextExchanges:
          ((json['customContextExchanges'] as num?)?.toInt() ??
                  defaults.customContextExchanges)
              .clamp(1, 30),
      // Missing fields intentionally migrate v1.1.1 users to Auto while
      // preserving selectedTextModel/selectedVisionModel as Manual preferences.
      modelSelectionMode: ModelSelectionMode.values.firstWhere(
        (mode) => mode.name == json['modelSelectionMode'],
        orElse: () => ModelSelectionMode.auto,
      ),
      ollamaContextWindow: switch (json['ollamaContextWindow']) {
        '4096' || 'ctx4096' => OllamaContextWindow.ctx4096,
        '8192' || 'ctx8192' => OllamaContextWindow.ctx8192,
        '16384' || 'ctx16384' => OllamaContextWindow.ctx16384,
        _ => OllamaContextWindow.auto,
      },
      autoTextModel: json['autoTextModel'] as String?,
      autoVisionModel: json['autoVisionModel'] as String?,
    );
  }
}
