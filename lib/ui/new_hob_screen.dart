import 'dart:math';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../api/models.dart';
import '../l10n/strings.dart';
import '../state/app_state.dart';
import 'flow_layout.dart';
import 'hob_avatar.dart';
import 'sheets.dart';

/// Edits a custom Hob and keeps its draft while the catalog is open.
class NewHobForm extends StatefulWidget {
  const NewHobForm({
    super.key,
    required this.guardDismissal,
    required this.onCreated,
    required this.onCreatingChanged,
  });

  final bool guardDismissal;
  final ValueChanged<Hob> onCreated;
  final ValueChanged<bool> onCreatingChanged;

  @override
  State<NewHobForm> createState() => _NewHobFormState();
}

class _NewHobFormState extends State<NewHobForm> {
  final _name = TextEditingController();
  final _handle = TextEditingController();
  final _description = TextEditingController();
  final _handleFocus = FocusNode();

  /// The handle is made from the name, made unique, and stays out of sight
  /// until the user asks to edit it. From then on it is theirs.
  bool _customHandle = false;

  /// Null until "Another face" is tapped: then the face no longer follows
  /// the handle.
  String? _seed;

  bool _creating = false;
  bool _confirmingDiscard = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _handle.dispose();
    _description.dispose();
    _handleFocus.dispose();
    super.dispose();
  }

  /// The handle the Hob will get.
  String _slugFor(AppState app) =>
      _customHandle ? _handle.text.trim() : app.freeHobNameFor(_name.text);

  String get _shape => HobAvatar.blobShape(_seed ?? '', null);

  /// Anything typed or picked that leaving the page would throw away.
  bool get _dirty =>
      _name.text.trim().isNotEmpty ||
      (_customHandle && _handle.text.trim().isNotEmpty) ||
      _description.text.trim().isNotEmpty ||
      _seed != null;

  /// Why the handle cannot be used, or null when it can. A made-up handle
  /// is always free; only one the user typed can clash.
  String? _handleProblem(AppState app, Strings s, String slug) {
    if (!_customHandle || slug.isEmpty) return null;
    if (!AppState.hobNamePattern.hasMatch(slug)) return s.hobHandleInvalid;
    if (app.hobNameTaken(slug)) return s.hobHandleTaken;
    return null;
  }

  void _nameChanged(String text) => setState(() => _error = null);

  void _editHandle(String current) {
    setState(() {
      _handle.text = current;
      _customHandle = true;
    });
    // The name field still has focus: hand it over once the field exists.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _handleFocus.requestFocus();
    });
  }

  void _randomizeFace() {
    final r = Random();
    const chars = 'abcdefghijklmnopqrstuvwxyz0123456789';
    setState(
      () => _seed = [for (var i = 0; i < 8; i++) chars[r.nextInt(36)]].join(),
    );
  }

  Future<void> _create(AppState app, String slug) async {
    setState(() {
      _creating = true;
      _error = null;
    });
    widget.onCreatingChanged(true);
    try {
      final hob = await app.createHob(
        name: slug,
        title: _name.text,
        description: _description.text,
        shape: _shape,
      );
      if (mounted) widget.onCreated(hob);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _creating = false;
        _error = Strings.of(context).hobCreateFailed(AppState.describeError(e));
      });
      widget.onCreatingChanged(false);
    }
  }

  Future<void> _askDiscard() async {
    if (_confirmingDiscard) return;
    _confirmingDiscard = true;
    final s = Strings.of(context);
    final navigator = Navigator.of(context);
    final discard = await showConfirmSheet(
      context,
      title: s.discardChangesTitle,
      confirmLabel: s.discardChanges,
      cancelLabel: s.keepEditing,
      destructive: true,
    );
    _confirmingDiscard = false;
    if (discard && mounted) navigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final s = Strings.of(context);
    final theme = flowTheme(context);
    final cs = theme.colorScheme;
    final slug = _slugFor(app);
    final problem = _handleProblem(app, s, slug);
    final title = _name.text.trim();
    final canCreate =
        !_creating && title.isNotEmpty && slug.isNotEmpty && problem == null;
    final preview = Hob(
      name: slug,
      displayName: title.isEmpty ? slug : title,
      shape: _shape,
    );
    return PopScope(
      canPop: !widget.guardDismissal || (!_dirty && !_creating),
      onPopInvokedWithResult: (didPop, _) {
        if (widget.guardDismissal && !didPop && _dirty && !_creating) {
          _askDiscard();
        }
      },
      child: Theme(
        data: theme,
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 620),
            child: Column(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    primary: false,
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        FlowCard(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            children: [
                              Center(
                                child: HobAvatar(
                                  hob: preview,
                                  size: 77,
                                  face: HobAvatar.resolve(
                                    name: slug.isEmpty ? 'hob' : slug,
                                    shape: _shape,
                                  ),
                                ),
                              ),
                              // Name and handle grow in under the face as the name is
                              // typed, instead of leaving an empty gap before.
                              AnimatedSize(
                                duration:
                                    MediaQuery.disableAnimationsOf(context)
                                    ? Duration.zero
                                    : const Duration(milliseconds: 200),
                                curve: Curves.easeOutCubic,
                                alignment: Alignment.topCenter,
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    if (title.isNotEmpty) ...[
                                      const SizedBox(height: 12),
                                      Text(
                                        title,
                                        textAlign: TextAlign.center,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: flowHeadingStyle(theme),
                                      ),
                                    ],
                                    if (slug.isNotEmpty)
                                      Center(
                                        child: _customHandle
                                            ? Padding(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      vertical: 10,
                                                    ),
                                                child: Text(
                                                  '@$slug',
                                                  style: theme
                                                      .textTheme
                                                      .bodyMedium
                                                      ?.copyWith(
                                                        color:
                                                            cs.onSurfaceVariant,
                                                      ),
                                                ),
                                              )
                                            // The made-up handle is shown where the Hob's
                                            // identity is; tapping it opens the field.
                                            : Tooltip(
                                                message: s.editHobHandle,
                                                child: TextButton.icon(
                                                  onPressed: _creating
                                                      ? null
                                                      : () => _editHandle(slug),
                                                  style: TextButton.styleFrom(
                                                    foregroundColor:
                                                        cs.onSurfaceVariant,
                                                    textStyle: theme
                                                        .textTheme
                                                        .bodyMedium,
                                                    visualDensity:
                                                        VisualDensity.compact,
                                                  ),
                                                  iconAlignment:
                                                      IconAlignment.end,
                                                  icon: const Icon(
                                                    Icons.edit_outlined,
                                                    size: 16,
                                                  ),
                                                  label: Text('@$slug'),
                                                ),
                                              ),
                                      ),
                                  ],
                                ),
                              ),
                              Center(
                                child: TextButton.icon(
                                  onPressed: _creating ? null : _randomizeFace,
                                  icon: const Icon(Icons.refresh, size: 18),
                                  label: Text(s.randomizeFace),
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                        FlowCard(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              TextField(
                                controller: _name,
                                enabled: !_creating,
                                maxLength: 80,
                                textCapitalization:
                                    TextCapitalization.sentences,
                                textInputAction: TextInputAction.next,
                                onChanged: _nameChanged,
                                decoration: InputDecoration(
                                  labelText: s.newHobNameLabel,
                                  hintText: s.newHobNameHint,
                                  floatingLabelBehavior:
                                      FloatingLabelBehavior.always,
                                  counterText: '',
                                ),
                              ),
                              if (_customHandle) ...[
                                const SizedBox(height: 16),
                                TextField(
                                  controller: _handle,
                                  focusNode: _handleFocus,
                                  enabled: !_creating,
                                  maxLength: 64,
                                  autocorrect: false,
                                  enableSuggestions: false,
                                  textInputAction: TextInputAction.next,
                                  onChanged: (_) =>
                                      setState(() => _error = null),
                                  decoration: InputDecoration(
                                    labelText: s.hobHandleLabel,
                                    counterText: '',
                                    prefixText: '@',
                                    helperText: s.hobHandleHelp,
                                    helperMaxLines: 3,
                                    errorText: problem,
                                    errorMaxLines: 3,
                                  ),
                                ),
                              ],
                              const SizedBox(height: 16),
                              TextField(
                                controller: _description,
                                enabled: !_creating,
                                minLines: 3,
                                maxLines: 8,
                                textCapitalization:
                                    TextCapitalization.sentences,
                                onChanged: (_) => setState(() {}),
                                decoration: InputDecoration(
                                  labelText: s.hobDescriptionLabel,
                                  hintText: s.hobDescriptionHint,
                                  floatingLabelBehavior:
                                      FloatingLabelBehavior.always,
                                  alignLabelWithHint: true,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                FlowFooter(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_error != null) ...[
                        Semantics(
                          liveRegion: true,
                          child: Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: cs.errorContainer,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Text(
                              _error!,
                              style: TextStyle(color: cs.onErrorContainer),
                            ),
                          ),
                        ),
                      ],
                      FilledButton(
                        style: FilledButton.styleFrom(
                          minimumSize: const Size.fromHeight(48),
                        ),
                        onPressed: canCreate ? () => _create(app, slug) : null,
                        child: _creating
                            ? const SizedBox.square(
                                dimension: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : Text(s.createCustomHob),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
