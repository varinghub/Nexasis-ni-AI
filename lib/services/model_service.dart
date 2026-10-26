import '../config/app_config.dart';
import '../models/app_models.dart';
import 'diagnostic_logger.dart';
import 'ollama_service.dart';

class ModelSelection {
  const ModelSelection({required this.model, required this.reason});

  final OllamaModel model;
  final String reason;
}

class ModelService {
  ModelService(this._ollama);

  final OllamaService _ollama;
  List<OllamaModel> _models = const [];
  final Set<String> _sessionFailedModels = <String>{};
  final Set<String> _sessionSuccessfulModels = <String>{};

  List<OllamaModel> get models => List.unmodifiable(_models);

  void resetSessionFailures() {
    _sessionFailedModels.clear();
    _sessionSuccessfulModels.clear();
  }

  void markSessionFailure(String model) {
    _sessionFailedModels.add(model);
    _sessionSuccessfulModels.remove(model);
  }

  void markSessionSuccess(String model) {
    _sessionFailedModels.remove(model);
    _sessionSuccessfulModels.add(model);
  }

  bool isKnownSessionFailure(String model) =>
      _sessionFailedModels.contains(model);

  Future<List<OllamaModel>> refresh(String baseUrl) async {
    final installed = await _ollama.fetchModels(baseUrl);
    final discovered = <OllamaModel>[];
    for (final model in installed) {
      try {
        final inspected = await _ollama.inspectModel(baseUrl, model);
        discovered.add(inspected);
      } catch (error) {
        DiagnosticLogger.warning(
          'MODEL_CAPABILITY_CHECK_FAILED',
          fields: {'model': model.name, 'failure_type': error.runtimeType},
        );
        // Preserve the model with unknown capability rather than falsely
        // classifying it as text-only.
        discovered.add(
          model.copyWith(visionCapability: ModelVisionCapability.unknown),
        );
      }
    }
    _models = discovered;
    DiagnosticLogger.info(
      'MODELS_REFRESHED',
      fields: {
        'model_count': _models.length,
        'vision_count': _models.where((model) => model.isVisionCapable).length,
      },
    );
    return models;
  }

  ModelSelection choosePrimary(
    AppSettings settings, {
    required bool requiresVision,
  }) {
    if (_models.isEmpty) {
      throw const AssistantFailure(
        FailureType.modelNotInstalled,
        'No installed Ollama models were found. Open Settings and refresh models.',
      );
    }

    if (settings.modelSelectionMode == ModelSelectionMode.manual) {
      final selectedName = requiresVision
          ? settings.selectedVisionModel
          : settings.selectedTextModel;
      if (selectedName == null) {
        throw AssistantFailure(
          FailureType.modelNotInstalled,
          'Select a ${requiresVision ? 'vision' : 'text'} model in Manual mode.',
        );
      }
      final model = _models.where((item) => item.name == selectedName);
      if (model.isEmpty) {
        throw AssistantFailure(
          FailureType.modelNotInstalled,
          'Selected model “$selectedName” is no longer installed. Refresh models in Settings.',
        );
      }
      final selected = model.first;
      if (requiresVision &&
          selected.visionCapability != ModelVisionCapability.yes) {
        throw AssistantFailure(
          FailureType.modelDoesNotSupportImages,
          selected.visionCapability == ModelVisionCapability.unknown
              ? 'Selected model “${selected.name}” has unknown vision capability. Ollama /api/show did not confirm image support.'
              : 'Selected model “${selected.name}” does not advertise vision capability.',
        );
      }
      return ModelSelection(model: selected, reason: 'manual_selection');
    }

    return requiresVision
        ? _chooseAutoVision(settings)
        : _chooseAutoText(settings);
  }

  static List<OllamaModel> rankVisionModels(
    List<OllamaModel> source, {
    String? preferred,
    Set<String> failed = const {},
    Set<String> successful = const {},
  }) {
    final candidates = source
        .where(
          (model) =>
              model.visionCapability == ModelVisionCapability.yes &&
              !failed.contains(model.name),
        )
        .toList();
    candidates.sort((a, b) {
      final aPreferred = preferred == a.name ? 1 : 0;
      final bPreferred = preferred == b.name ? 1 : 0;
      if (aPreferred != bPreferred) return bPreferred.compareTo(aPreferred);
      final aSuccess = successful.contains(a.name) ? 1 : 0;
      final bSuccess = successful.contains(b.name) ? 1 : 0;
      if (aSuccess != bSuccess) return bSuccess.compareTo(aSuccess);
      final bySize = _parameterScoreStatic(a)
          .compareTo(_parameterScoreStatic(b));
      return bySize != 0 ? bySize : a.name.compareTo(b.name);
    });
    return candidates;
  }

  static int _parameterScoreStatic(OllamaModel model) {
    final raw = model.parameterSize?.trim().toUpperCase() ?? '';
    final match = RegExp(r'(\d+(?:\.\d+)?)\s*([BKM])?').firstMatch(raw);
    if (match == null) return 1000000;
    final value = double.tryParse(match.group(1) ?? '') ?? 0;
    return switch (match.group(2)) {
      'K' => (value / 1000000).round(),
      'M' => (value / 1000).round(),
      _ => value.round(),
    };
  }

  ModelSelection _chooseAutoVision(AppSettings settings) {
    final candidates = rankVisionModels(
      _models,
      preferred: settings.autoVisionModel,
      failed: _sessionFailedModels,
      successful: _sessionSuccessfulModels,
    );
    if (candidates.isEmpty) {
      final failedVision = _models.where(
        (model) => model.visionCapability == ModelVisionCapability.yes,
      );
      if (failedVision.isNotEmpty) {
        throw const AssistantFailure(
          FailureType.modelDoesNotSupportImages,
          'All installed vision-capable models have failed during this chat session. Choose another model or start a New Chat.',
        );
      }
      throw const AssistantFailure(
        FailureType.modelDoesNotSupportImages,
        'No installed Ollama model has confirmed vision capability through /api/show.',
      );
    }

    final selected = candidates.first;
    final reason = _successScore(selected) > 0
        ? 'previous_success_no_known_failure'
        : 'vision_capable_smaller_model';
    return ModelSelection(model: selected, reason: reason);
  }

  ModelSelection _chooseAutoText(AppSettings settings) {
    final candidates = _models
        .where((model) => !_sessionFailedModels.contains(model.name))
        .toList();
    if (candidates.isEmpty) {
      throw const AssistantFailure(
        FailureType.modelNotInstalled,
        'All installed models have failed during this chat session. Start a New Chat or choose a model manually.',
      );
    }

    final preferred = settings.autoTextModel;
    if (preferred != null) {
      final preferredModel = candidates.where((m) => m.name == preferred);
      if (preferredModel.isNotEmpty) {
        return ModelSelection(
          model: preferredModel.first,
          reason: 'user_preferred_auto_candidate',
        );
      }
    }
    final configured = candidates.where(
      (model) => model.name == AppConfig.preferredTextModel,
    );
    if (configured.isNotEmpty) {
      return ModelSelection(
        model: configured.first,
        reason: 'configured_text_preference',
      );
    }
    final textOnly = candidates.where(
      (model) => model.visionCapability != ModelVisionCapability.yes,
    );
    final selected = (textOnly.isNotEmpty ? textOnly : candidates).toList()
      ..sort(_textComparator);
    return ModelSelection(
      model: selected.first,
      reason: textOnly.isNotEmpty
          ? 'text_capable_smallest_stable'
          : 'available_model_fallback',
    );
  }

  OllamaModel? chooseFallback({
    required String originalModel,
    required bool requiresVision,
  }) {
    final candidates = _models.where((model) {
      if (model.name == originalModel ||
          _sessionFailedModels.contains(model.name)) {
        return false;
      }
      return !requiresVision ||
          model.visionCapability == ModelVisionCapability.yes;
    }).toList();
    if (candidates.isEmpty) return null;
    candidates.sort(
      (a, b) => _interactiveSizeScore(a).compareTo(_interactiveSizeScore(b)),
    );
    return candidates.first;
  }

  int _successScore(OllamaModel model) =>
      _sessionSuccessfulModels.contains(model.name) ? 100 : 0;

  int _interactiveSizeScore(OllamaModel model) {
    final params = _parameterScore(model);
    if (params <= 0) return 50;
    // Lower parameter count is preferred for interactive vision requests.
    return params.round();
  }

  int _parameterScore(OllamaModel model) {
    final raw = model.parameterSize?.trim().toUpperCase() ?? '';
    final match = RegExp(r'(\d+(?:\.\d+)?)\s*([BKM])?').firstMatch(raw);
    if (match == null) return 0;
    final value = double.tryParse(match.group(1) ?? '') ?? 0;
    return switch (match.group(2)) {
      'K' => (value / 1000000).round(),
      'M' => (value / 1000).round(),
      _ => value.round(),
    };
  }

  int _textComparator(OllamaModel a, OllamaModel b) {
    final aScore = _interactiveSizeScore(a);
    final bScore = _interactiveSizeScore(b);
    final bySize = aScore.compareTo(bScore);
    return bySize != 0 ? bySize : a.name.compareTo(b.name);
  }
}
