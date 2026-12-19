import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/time/baghdad_time.dart';
import '../../core/widgets/glass_container.dart';
import '../../core/widgets/ltr_scope.dart';
import 'case_visit_model.dart';
import 'visit_repository.dart';

/// Calendar for a visit day, up to today (Baghdad); null if cancelled.
Future<DateTime?> pickVisitDate(BuildContext context, DateTime? initial) async {
  final today = baghdadToday();
  // The picker works on local date-only values; visit days are UTC dates.
  DateTime local(DateTime d) => DateTime(d.year, d.month, d.day);
  final picked = await showDatePicker(
    context: context,
    locale: const Locale('en'),
    textDirection: TextDirection.ltr,
    firstDate: DateTime(2000),
    lastDate: local(today),
    initialDate: local(initial ?? today),
  );
  return picked == null ? null : DateTime.utc(picked.year, picked.month, picked.day);
}

/// Form for a new visit, or for editing [visit]. Pops the saved visit, or
/// null when the doctor leaves without saving.
class VisitFormScreen extends ConsumerStatefulWidget {
  const VisitFormScreen({super.key, required this.caseId, this.visit});
  final int caseId;
  final CaseVisitModel? visit;

  @override
  ConsumerState<VisitFormScreen> createState() => _VisitFormScreenState();
}

class _VisitFormScreenState extends ConsumerState<VisitFormScreen> {
  late DateTime _date = widget.visit?.visitDate ?? baghdadToday();
  late final _controllers = {
    for (final f in VisitField.values)
      f: TextEditingController(text: widget.visit?.texts[f] ?? '')..addListener(_onTyped),
  };
  bool _isSaving = false;
  bool _hasUnsavedChanges = false;
  String? _error;

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  // Also called when only the cursor moves, hence the comparison
  void _onTyped() {
    if (_hasUnsavedChanges) return;
    if (_controllers.entries.any((e) => e.value.text != (widget.visit?.texts[e.key] ?? ''))) {
      setState(() => _hasUnsavedChanges = true);
    }
  }

  Future<void> _pickDate() async {
    final picked = await pickVisitDate(context, _date);
    if (picked == null || !mounted || picked == _date) return;
    setState(() {
      _date = picked;
      _hasUnsavedChanges = true;
    });
  }

  Future<void> _save() async {
    final texts = {for (final MapEntry(:key, :value) in _controllers.entries) key: value.text.trim()};
    if (texts.values.every((t) => t.isEmpty)) {
      setState(() => _error = 'Fill in at least one of the four fields.');
      return;
    }
    setState(() {
      _isSaving = true;
      _error = null;
    });
    try {
      final repository = ref.read(visitRepositoryProvider);
      final payload = VisitPayload(visitDate: _date, texts: texts);
      final visit = widget.visit;
      final saved = visit == null
          ? await repository.createVisit(widget.caseId, payload)
          : await repository.updateVisit(visit.id, payload);
      if (mounted) Navigator.of(context).pop(saved);
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _isSaving = false;
        });
      }
    }
  }

  Future<void> _confirmDiscard() async {
    final discard = await showDialog<bool>(
      context: context,
      builder: (context) => LtrScope(
        child: GlassDialog(
          title: 'Discard changes?',
          content: const Text('This visit has not been saved.', style: TextStyle(color: Colors.white70)),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Keep editing', style: TextStyle(color: Colors.white)),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              child: const Text('Discard', style: AppText.error),
            ),
          ],
        ),
      ),
    );
    if (discard == true && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final visit = widget.visit;
    return PopScope<CaseVisitModel>(
      canPop: !_hasUnsavedChanges && !_isSaving,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_isSaving) _confirmDiscard();
      },
      child: LtrScope(
        child: Scaffold(
          extendBodyBehindAppBar: true,
          appBar: AppBar(
            backgroundColor: Colors.transparent,
            elevation: 0,
            foregroundColor: Colors.white,
            title: Text(
              visit == null ? 'New Visit' : 'Edit Visit #${visit.visitNumber}',
              style: const TextStyle(color: Colors.white),
            ),
          ),
          body: AppGradientBackground(
            child: SafeArea(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const _Label('Visit Date'),
                    InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: _isSaving ? null : _pickDate,
                      child: InputDecorator(
                        decoration: _decoration.copyWith(
                          suffixIcon: const Icon(Icons.calendar_month_outlined, color: Colors.white70),
                        ),
                        child: Text(formatVisitDate(_date), style: _inputStyle),
                      ),
                    ),
                    for (final MapEntry(key: field, value: controller) in _controllers.entries) ...[
                      const SizedBox(height: 20),
                      _Label(field.label),
                      TextField(
                        key: ValueKey(field),
                        controller: controller,
                        enabled: !_isSaving,
                        minLines: 3,
                        maxLines: null,
                        keyboardType: TextInputType.multiline,
                        textCapitalization: TextCapitalization.sentences,
                        style: _inputStyle,
                        cursorColor: Colors.white,
                        decoration: _decoration,
                      ),
                    ],
                    if (_error != null) ...[
                      const SizedBox(height: 12),
                      Text(_error!, style: AppText.error),
                    ],
                    const SizedBox(height: 20),
                    SizedBox(
                      height: 52,
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: Colors.white.withValues(alpha: 0.18),
                          disabledBackgroundColor: Colors.white.withValues(alpha: 0.06),
                          foregroundColor: Colors.white,
                          disabledForegroundColor: Colors.white38,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                            side: BorderSide(color: Colors.white.withValues(alpha: 0.3)),
                          ),
                        ),
                        onPressed: _isSaving || (visit != null && !_hasUnsavedChanges) ? null : _save,
                        child: _isSaving
                            ? const SizedBox(
                                height: 20,
                                width: 20,
                                child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                              )
                            : Text(
                                visit == null ? 'Save Visit' : 'Save Changes',
                                style: const TextStyle(fontWeight: FontWeight.w600),
                              ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  static const _inputStyle = TextStyle(color: Colors.white, fontSize: 14);

  /// The shared glass field without its floating label (the label is above)
  static final _decoration = InputDecoration(
    filled: true,
    fillColor: Colors.white.withValues(alpha: 0.06),
    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
    border: glassInputDecoration('').border,
    enabledBorder: glassInputDecoration('').enabledBorder,
    focusedBorder: glassInputDecoration('').focusedBorder,
  );
}

class _Label extends StatelessWidget {
  const _Label(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(text, style: AppText.tileTitle),
      );
}
