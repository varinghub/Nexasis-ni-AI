import 'package:flutter/material.dart';

import '../../config/app_config.dart';
import '../../controllers/chat_controller.dart';
import '../../models/app_models.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key, required this.controller});

  final ChatController controller;

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  late final TextEditingController _nameController;
  late final TextEditingController _addressController;
  late final TextEditingController _numPredictController;
  late final TextEditingController _customContextController;
  String? _textModel;
  String? _visionModel;
  String? _autoTextModel;
  String? _autoVisionModel;
  late double _temperature;
  late ContextMode _contextMode;
  late ModelSelectionMode _selectionMode;
  late OllamaContextWindow _ollamaContextWindow;
  bool _working = false;

  @override
  void initState() {
    super.initState();
    final settings = widget.controller.settings;
    _nameController = TextEditingController(text: settings.displayName);
    _addressController = TextEditingController(text: settings.baseUrl);
    _numPredictController = TextEditingController(
      text: '${settings.numPredict}',
    );
    _textModel = settings.selectedTextModel;
    _visionModel = settings.selectedVisionModel;
    _autoTextModel = settings.autoTextModel;
    _autoVisionModel = settings.autoVisionModel;
    _temperature = settings.temperature;
    _contextMode = settings.contextMode;
    _selectionMode = settings.modelSelectionMode;
    _ollamaContextWindow = settings.ollamaContextWindow;
    _customContextController = TextEditingController(
      text: '${settings.customContextExchanges}',
    );
  }

  @override
  void dispose() {
    _nameController.dispose();
    _addressController.dispose();
    _numPredictController.dispose();
    _customContextController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final models = widget.controller.models;
    final modelNames = models.map((model) => model.name).toSet();
    if (_textModel != null && !modelNames.contains(_textModel)) {
      _textModel = null;
    }
    if (_visionModel != null && !modelNames.contains(_visionModel)) {
      _visionModel = null;
    }
    if (_autoTextModel != null && !modelNames.contains(_autoTextModel)) {
      _autoTextModel = null;
    }
    final visionModels = models
        .where((model) => model.isVisionCapable)
        .toList();
    if (_autoVisionModel != null &&
        !visionModels.any((model) => model.name == _autoVisionModel)) {
      _autoVisionModel = null;
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Model & Connection Settings')),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text('Application', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 10),
            Card(
              child: ListTile(
                leading: const Icon(Icons.speed_rounded),
                title: const Text('Last generation'),
                subtitle: Text(
                  widget.controller.activeModel == null
                      ? 'No response generated yet'
                      : '${widget.controller.activeModel} · ${widget.controller.generationSeconds}s · ${widget.controller.generationTokens} tokens',
                ),
              ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _nameController,
              decoration: const InputDecoration(
                labelText: 'In-app display name',
                helperText: 'Default launcher name is configured in Android strings.xml.',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 22),
            Text(
              'Ollama server',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _addressController,
              keyboardType: TextInputType.url,
              autocorrect: false,
              decoration: const InputDecoration(
                labelText: 'Server address',
                hintText: 'http://192.168.137.1:11434',
                helperText: 'A full /api/chat URL is accepted and normalized.',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  onPressed: _working ? null : _test,
                  icon: const Icon(Icons.network_check_rounded),
                  label: const Text('Test Connection'),
                ),
                FilledButton.tonalIcon(
                  onPressed: _working ? null : _refresh,
                  icon: const Icon(Icons.refresh_rounded),
                  label: const Text('Load Models'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              widget.controller.connectionSummary,
              style: Theme.of(context).textTheme.bodySmall,
            ),
            if (_working) ...[
              const SizedBox(height: 8),
              const LinearProgressIndicator(),
            ],
            const SizedBox(height: 22),
            Text(
              'Model selection',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<ModelSelectionMode>(
              initialValue: _selectionMode,
              decoration: const InputDecoration(
                labelText: 'Model-selection mode',
                helperText: 'Auto is recommended. Manual never switches models without your choice.',
                border: OutlineInputBorder(),
              ),
              items: const [
                DropdownMenuItem(
                  value: ModelSelectionMode.auto,
                  child: Text('Auto · Recommended'),
                ),
                DropdownMenuItem(
                  value: ModelSelectionMode.manual,
                  child: Text('Manual'),
                ),
              ],
              onChanged: (value) {
                if (value != null) setState(() => _selectionMode = value);
              },
            ),
            const SizedBox(height: 12),
            if (_selectionMode == ModelSelectionMode.auto) ...[
              DropdownButtonFormField<String>(
                initialValue: _autoTextModel,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Preferred Auto text candidate (optional)',
                  helperText: 'Auto still avoids models known to have failed in the current chat.',
                  border: OutlineInputBorder(),
                ),
                items: models
                    .map(
                      (model) => DropdownMenuItem(
                        value: model.name,
                        child: Text(
                          '${model.name}${model.isVisionCapable ? ' · vision' : ''}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(),
                onChanged: (value) => setState(() => _autoTextModel = value),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _autoVisionModel,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Preferred Auto vision candidate (optional)',
                  helperText: 'A successful practical model such as MiniCPM can be preferred without forcing it.',
                  border: OutlineInputBorder(),
                ),
                items: visionModels
                    .map(
                      (model) => DropdownMenuItem(
                        value: model.name,
                        child: Text(
                          '${model.name}${_largeModelWarning(model) ? ' · large' : ''}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(),
                onChanged: (value) => setState(() => _autoVisionModel = value),
              ),
            ] else ...[
              DropdownButtonFormField<String>(
                initialValue: _textModel,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Manual text model',
                  border: OutlineInputBorder(),
                ),
                items: models
                    .map(
                      (model) => DropdownMenuItem(
                        value: model.name,
                        child: Text(
                          '${model.name}${model.isVisionCapable ? ' · vision' : ''}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(),
                onChanged: (value) => setState(() => _textModel = value),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: _visionModel,
                isExpanded: true,
                decoration: const InputDecoration(
                  labelText: 'Manual vision model',
                  helperText:
                      'Only confirmed vision-capable models are offered.',
                  border: OutlineInputBorder(),
                ),
                items: visionModels
                    .map(
                      (model) => DropdownMenuItem(
                        value: model.name,
                        child: Text(
                          '${model.name}${_largeModelWarning(model) ? ' · large' : ''}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(),
                onChanged: (value) => setState(() => _visionModel = value),
              ),
              if (_visionModel != null)
                _largeWarningForSelectedVision(visionModels),
            ],
            if (models.isNotEmpty && visionModels.isEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 8),
                child: Text(
                  'No installed model advertised vision capability through /api/show.',
                ),
              ),
            const SizedBox(height: 22),
            Text('Generation', style: Theme.of(context).textTheme.titleMedium),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Temperature'),
              subtitle: Slider(
                value: _temperature,
                min: 0,
                max: 1,
                divisions: 20,
                label: _temperature.toStringAsFixed(2),
                onChanged: (value) => setState(() => _temperature = value),
              ),
              trailing: Text(_temperature.toStringAsFixed(2)),
            ),
            TextField(
              controller: _numPredictController,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(
                labelText: 'Maximum generated tokens (num_predict)',
                helperText: 'Allowed range: 256–8192. Default: 2000.',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 22),
            Text(
              'Conversation context',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<ContextMode>(
              initialValue: _contextMode,
              decoration: const InputDecoration(
                labelText: 'Context mode',
                helperText: 'History remains saved; this controls how much conversation is sent.',
                border: OutlineInputBorder(),
              ),
              items: const [
                DropdownMenuItem(
                  value: ContextMode.fast,
                  child: Text('Fast · 4 exchanges'),
                ),
                DropdownMenuItem(
                  value: ContextMode.balanced,
                  child: Text('Balanced · 8 exchanges'),
                ),
                DropdownMenuItem(
                  value: ContextMode.detailed,
                  child: Text('Detailed · 12 exchanges'),
                ),
                DropdownMenuItem(
                  value: ContextMode.custom,
                  child: Text('Custom'),
                ),
              ],
              onChanged: (value) {
                if (value != null) setState(() => _contextMode = value);
              },
            ),
            if (_contextMode == ContextMode.custom) ...[
              const SizedBox(height: 12),
              TextField(
                controller: _customContextController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Context exchanges',
                  helperText: 'Allowed range: 1–30.',
                  border: OutlineInputBorder(),
                ),
              ),
            ],
            const SizedBox(height: 12),
            DropdownButtonFormField<OllamaContextWindow>(
              initialValue: _ollamaContextWindow,
              decoration: const InputDecoration(
                labelText: 'Ollama context window',
                helperText: 'Sent independently as num_ctx. Auto uses a conservative value.',
                border: OutlineInputBorder(),
              ),
              items: const [
                DropdownMenuItem(
                  value: OllamaContextWindow.auto,
                  child: Text('Auto'),
                ),
                DropdownMenuItem(
                  value: OllamaContextWindow.ctx4096,
                  child: Text('4096'),
                ),
                DropdownMenuItem(
                  value: OllamaContextWindow.ctx8192,
                  child: Text('8192'),
                ),
                DropdownMenuItem(
                  value: OllamaContextWindow.ctx16384,
                  child: Text('16384'),
                ),
              ],
              onChanged: (value) {
                if (value != null) {
                  setState(() => _ollamaContextWindow = value);
                }
              },
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: _working ? null : _save,
              icon: const Icon(Icons.save_outlined),
              label: const Text('Save Settings'),
            ),
            const SizedBox(height: 12),
            Text(
              'Nexasis-ni-AI v${AppConfig.versionName}',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }

  bool _largeModelWarning(OllamaModel model) {
    final raw = model.parameterSize?.toUpperCase() ?? '';
    final match = RegExp(r'(\d+(?:\.\d+)?)\s*B').firstMatch(raw);
    final size = double.tryParse(match?.group(1) ?? '');
    return size != null && size >= 12;
  }

  Widget _largeWarningForSelectedVision(List<OllamaModel> models) {
    final selected = models.where((m) => m.name == _visionModel);
    if (selected.isEmpty || !_largeModelWarning(selected.first)) {
      return const SizedBox.shrink();
    }
    return const Padding(
      padding: EdgeInsets.only(top: 8),
      child: Text(
        'Warning: this vision model is unusually large and may be slow for interactive use.',
      ),
    );
  }

  Future<void> _test() async {
    setState(() => _working = true);
    try {
      final message = await widget.controller.testConnection(
        _addressController.text,
      );
      _show(message);
    } catch (error) {
      _show(error.toString(), error: true);
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _refresh() async {
    setState(() => _working = true);
    try {
      await widget.controller.refreshModels(
        rawAddress: _addressController.text,
      );
      if (!mounted) return;
      final settings = widget.controller.settings;
      setState(() {
        _textModel = settings.selectedTextModel;
        _visionModel = settings.selectedVisionModel;
        _autoTextModel = settings.autoTextModel;
        _autoVisionModel = settings.autoVisionModel;
      });
      _show('Loaded ${widget.controller.models.length} installed model(s).');
    } catch (error) {
      _show(error.toString(), error: true);
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _save() async {
    final numPredict = int.tryParse(_numPredictController.text.trim());
    final customContext = int.tryParse(_customContextController.text.trim());
    if (numPredict == null || numPredict < 256 || numPredict > 8192) {
      _show('num_predict must be between 256 and 8192.', error: true);
      return;
    }
    if (customContext == null || customContext < 1 || customContext > 30) {
      _show('Custom context exchanges must be between 1 and 30.', error: true);
      return;
    }
    if (_selectionMode == ModelSelectionMode.manual &&
        (_textModel == null || _visionModel == null)) {
      _show(
        'Manual mode requires both a text model and a vision model.',
        error: true,
      );
      return;
    }
    setState(() => _working = true);
    try {
      await widget.controller.saveSettings(
        displayName: _nameController.text,
        rawAddress: _addressController.text,
        textModel: _textModel,
        visionModel: _visionModel,
        temperature: _temperature,
        numPredict: numPredict,
        contextMode: _contextMode,
        customContextExchanges: customContext,
        modelSelectionMode: _selectionMode,
        ollamaContextWindow: _ollamaContextWindow,
        autoTextModel: _autoTextModel,
        autoVisionModel: _autoVisionModel,
      );
      if (mounted) Navigator.pop(context);
    } catch (error) {
      _show(error.toString(), error: true);
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  void _show(String message, {bool error = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: error ? Theme.of(context).colorScheme.error : null,
      ),
    );
  }
}
