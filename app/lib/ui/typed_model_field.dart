import 'package:flutter/material.dart';

import '../providers/openrouter/openrouter_models.dart';

/// Where the user types the id of an OpenRouter model that is not on the app's list.
class TypedModelField extends StatefulWidget {
  const TypedModelField({super.key, required this.part, required this.choice, required this.onChosen});

  final OpenRouterPart part;
  final String choice;
  final ValueChanged<String> onChosen;

  @override
  State<TypedModelField> createState() => _TypedModelFieldState();
}

class _TypedModelFieldState extends State<TypedModelField> {
  late final _text = TextEditingController(text: OpenRouterTextModels.typedText(widget.choice));
  String? _problem;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  void _use() {
    final choice = OpenRouterTextModels.typed(widget.part, _text.text);
    setState(() => _problem = choice != null ? null : OpenRouterTextModels.isLive(_text.text.trim())
        ? 'The app cannot use this live model here.' : 'Type it as on openrouter.ai: vendor/model');
    if (choice != null) widget.onChosen(choice);
  }

  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.only(top: 8), child: TextField(
    controller: _text, autocorrect: false, enableSuggestions: false, onSubmitted: (_) => _use(),
    decoration: InputDecoration(labelText: 'Model id from openrouter.ai', errorText: _problem, errorMaxLines: 3,
        helperMaxLines: 3, helperText: widget.part == OpenRouterPart.speak
            ? 'Then a space and the names of its English and Mandarin voice.' : null,
        suffixIcon: IconButton(tooltip: 'Use this model', icon: const Icon(Icons.check), onPressed: _use)),
  ));
}
