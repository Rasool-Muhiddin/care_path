import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/time/baghdad_time.dart';
import '../../../core/widgets/glass_container.dart';
import '../../diagnoses/diagnosis_module.dart';
import '../../doctor/models/case_model.dart';
import '../models/pnp_details.dart';
import 'severity_slider.dart';
import 'toggle_chip.dart';

/// The PNP fields of New Case and Edit Case: neuropathy type, sites, symptoms,
/// course plan and the optional clinical values. Its rules are those of
/// pnp/rules.py, which checks them again.
class PnpForm extends DiagnosisForm {
  PnpForm([CaseModel? stored])
      : _type = NeuropathyType.values.where((t) => t.apiValue == stored?.diseaseType).firstOrNull,
        _total = TextEditingController(text: stored?.totalSessionsPlanned?.toString() ?? '') {
    final d = stored?.pnp;
    _sites = {...?d?.affectedSites};
    _symptoms = {...?d?.symptoms};
    _startDate = d?.startDate ?? baghdadToday();
    _diabetes = d?.diabetesType;
    _medications = {...?d?.medications};
    _dialysis = d?.onDialysis;
    _sitesOther.text = d?.affectedSitesOther ?? '';
    _symptomsOther.text = d?.symptomsOther ?? '';
    _minutes.text = '${d?.sessionMinutes ?? defaultSessionMinutes}';
    _perWeek.text = d?.sessionsPerWeek.toString() ?? '';
    _years.text = d?.diabetesYears?.toString() ?? '';
    _hba1c.text = d?.hba1c == null ? '' : numberLabel(d!.hba1c!);
    _weight.text = d?.weightKg == null ? '' : numberLabel(d!.weightKg!);
    _height.text = d?.heightCm == null ? '' : numberLabel(d!.heightCm!);
    _medicationsOther.text = d?.medicationsOther ?? '';
    _agent.text = d?.chemotherapyAgent ?? '';
    for (final c in _controllers) {
      c.addListener(_textChanged);
    }
    _lastTexts = _texts;
  }

  NeuropathyType? _type;
  late Set<AffectedSite> _sites;
  late Map<PnpSymptom, int> _symptoms;
  late DateTime _startDate;
  DiabetesType? _diabetes;
  late Set<NeuropathyMedication> _medications;
  bool? _dialysis;
  bool _showErrors = false;

  final TextEditingController _total;
  final _sitesOther = TextEditingController();
  final _symptomsOther = TextEditingController();
  final _minutes = TextEditingController();
  final _perWeek = TextEditingController();
  final _years = TextEditingController();
  final _hba1c = TextEditingController();
  final _weight = TextEditingController();
  final _height = TextEditingController();
  final _medicationsOther = TextEditingController();
  final _agent = TextEditingController();

  List<TextEditingController> get _controllers => [
        _total, _sitesOther, _symptomsOther, _minutes, _perWeek, _years, _hba1c, _weight, _height, _medicationsOther, _agent,
      ];

  // A controller also notifies when only the cursor moves
  late String _lastTexts;
  String get _texts => _controllers.map((c) => c.text).join('\u0000');
  void _textChanged() {
    if (_texts == _lastTexts) return;
    _lastTexts = _texts;
    notifyListeners();
  }

  void _set(VoidCallback change) {
    change();
    notifyListeners();
  }

  @override
  void dispose() {
    for (final c in _controllers) {
      c.dispose();
    }
    super.dispose();
  }

  static int? _int(TextEditingController c) => int.tryParse(c.text.trim());
  static double? _double(TextEditingController c) => double.tryParse(c.text.trim().replaceAll(',', '.'));

  bool get _isDiabetic => _diabetes == DiabetesType.type1 || _diabetes == DiabetesType.type2;

  static String? _range(TextEditingController c, String name, (int, int) limits, {bool required = false}) {
    if (c.text.trim().isEmpty) return required ? 'Please enter $name' : null;
    final value = _double(c);
    final (low, high) = limits;
    return value == null || value < low || value > high
        ? '${name[0].toUpperCase()}${name.substring(1)} must be from $low to $high'
        : null;
  }

  /// In the order of the form
  Map<String, String> get _errors {
    String? other(bool chosen, TextEditingController c, String name) =>
        chosen && c.text.trim().isEmpty ? 'Please describe the other $name' : null;
    final errors = <String, String?>{
      'type': _type == null ? 'Please select the neuropathy type' : null,
      'sites': _sites.isEmpty ? 'Please select at least one affected site' : null,
      'sitesOther': other(_sites.contains(AffectedSite.other), _sitesOther, 'site'),
      'symptoms': _symptoms.isEmpty ? 'Please select at least one symptom' : null,
      'symptomsOther': other(_symptoms.containsKey(PnpSymptom.other), _symptomsOther, 'symptom'),
      'total': _range(_total, 'total sessions planned', (1, maxSessionsPlanned), required: true),
      'minutes': _range(_minutes, 'session duration', (1, maxSessionMinutes), required: true),
      'perWeek': _range(_perWeek, 'sessions per week', (1, maxSessionsPerWeek), required: true),
      'years': _isDiabetic ? _range(_years, 'diabetes duration', diabetesYearsLimits) : null,
      'hba1c': _range(_hba1c, 'HbA1c', hba1cLimits),
      'weight': _range(_weight, 'weight', weightKgLimits),
      'height': _range(_height, 'height', heightCmLimits),
      'medicationsOther':
          other(_medications.contains(NeuropathyMedication.other), _medicationsOther, 'medication'),
    };
    return {for (final MapEntry(:key, :value) in errors.entries) if (value != null) key: value};
  }

  @override
  String? validate() {
    final error = _errors.values.firstOrNull;
    if (error != null) _set(() => _showErrors = true);
    return error;
  }

  /// Call only after [validate]. What belongs to another neuropathy type or to
  /// an option that is no longer chosen is left out.
  @override
  Map<String, dynamic> toJson() => {
        'disease_type': _type!.apiValue,
        'total_sessions_planned': _int(_total),
        'pnp': PnpDetails(
          affectedSites: _sites,
          affectedSitesOther: _sites.contains(AffectedSite.other) ? _sitesOther.text.trim() : '',
          symptoms: _symptoms,
          symptomsOther: _symptoms.containsKey(PnpSymptom.other) ? _symptomsOther.text.trim() : '',
          sessionMinutes: _int(_minutes)!,
          sessionsPerWeek: _int(_perWeek)!,
          startDate: _startDate,
          diabetesType: _diabetes,
          diabetesYears: _isDiabetic ? _int(_years) : null,
          hba1c: _double(_hba1c),
          weightKg: _double(_weight),
          heightCm: _double(_height),
          medications: _medications,
          medicationsOther: _medications.contains(NeuropathyMedication.other) ? _medicationsOther.text.trim() : '',
          onDialysis: _type == NeuropathyType.uremic ? _dialysis : null,
          chemotherapyAgent: _type == NeuropathyType.cipn ? _agent.text.trim() : '',
        ).toJson(),
      };

  String get _expectedEndLabel {
    final total = _int(_total), perWeek = _int(_perWeek);
    final valid = total != null && perWeek != null && total >= 1 && total <= maxSessionsPlanned &&
        perWeek >= 1 && perWeek <= maxSessionsPerWeek;
    return valid ? dayLabel(expectedEnd(_startDate, total, perWeek)) : '—';
  }

  String get _bmiLabel {
    final ok = _range(_weight, 'w', weightKgLimits, required: true) == null &&
        _range(_height, 'h', heightCmLimits, required: true) == null;
    return ok ? bodyMassIndex(_double(_weight)!, _double(_height)!).toStringAsFixed(1) : '—';
  }

  @override
  Widget build(BuildContext context, {required bool enabled}) =>
      ListenableBuilder(listenable: this, builder: (context, _) => _PnpFields(this, enabled));
}

const _body = TextStyle(color: Colors.white, fontSize: 14);
const _hint = TextStyle(color: Colors.white54, fontSize: 12);

class _PnpFields extends StatelessWidget {
  const _PnpFields(this.form, this.enabled);
  final PnpForm form;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final f = form;
    final errors = f._showErrors ? f._errors : const <String, String>{};

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const _Title('Neuropathy Type', Icons.category_outlined),
        _dropdown<NeuropathyType>(
          NeuropathyType.values, f._type, (t) => t.label, 'Select the neuropathy type', (v) => f._type = v,
        ),
        _Error(errors['type']),

        const _Title('Affected Sites', Icons.accessibility_new_outlined),
        _chips(AffectedSite.values, f._sites, (s) => s.label),
        _Error(errors['sites']),
        if (f._sites.contains(AffectedSite.other)) ...[
          const SizedBox(height: 10),
          _text(f._sitesOther, hint: 'Describe the other site', error: errors['sitesOther'], maxLength: 200),
        ],

        const _Title('Symptoms before treatment', Icons.sick_outlined),
        const Text('Select the symptoms, then set the severity of each: 1 = mild, 10 = worst', style: _hint),
        const SizedBox(height: 8),
        for (final s in PnpSymptom.values) ...[
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: ToggleChip(
                label: s.label,
                selected: f._symptoms.containsKey(s),
                onTap: !enabled
                    ? null
                    : () => f._set(() => f._symptoms.containsKey(s) ? f._symptoms.remove(s) : f._symptoms[s] = 5),
              ),
            ),
          ),
          if (f._symptoms[s] case final severity?) ...[
            if (s == PnpSymptom.other)
              _text(f._symptomsOther,
                  hint: 'Describe the symptom', helper: 'The patient sees this text', error: errors['symptomsOther'], maxLength: 100),
            SeveritySlider(
              label: 'Severity: ${s.label}',
              value: severity,
              onChanged: enabled ? (v) => f._set(() => f._symptoms[s] = v) : null,
            ),
          ],
        ],
        _Error(errors['symptoms']),

        const _Title('Treatment Course', Icons.event_repeat_outlined),
        _caption('Total sessions planned'),
        _text(f._total, hint: 'e.g. 10', error: errors['total'], digits: true),
        _caption('Session duration (minutes, at most $maxSessionMinutes)'),
        _text(f._minutes, hint: 'e.g. 30', error: errors['minutes'], digits: true),
        _caption('Sessions per week'),
        _text(f._perWeek, hint: 'e.g. 3', error: errors['perWeek'], digits: true),
        _caption('Planned start date'),
        OutlinedButton.icon(
          onPressed: enabled ? () => _pickStart(context) : null,
          style: OutlinedButton.styleFrom(
            foregroundColor: Colors.white,
            alignment: AlignmentDirectional.centerStart,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
            side: BorderSide(color: Colors.white.withValues(alpha: 0.2)),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          icon: const Icon(Icons.calendar_today_outlined, size: 17, color: Colors.white70),
          label: Text(dayLabel(f._startDate)),
        ),
        const SizedBox(height: 10),
        _Computed('Expected end date', f._expectedEndLabel),

        const _Title('Clinical Values (optional)', Icons.monitor_heart_outlined),
        _caption('Diabetes type'),
        _dropdown<DiabetesType>(
            DiabetesType.values, f._diabetes, (t) => t.label, 'Not recorded', (v) => f._diabetes = v, clearable: true),
        if (f._isDiabetic) ...[
          _caption('Diabetes duration (years)'),
          _text(f._years, hint: 'e.g. 12', error: errors['years'], digits: true),
        ],
        _caption('Latest HbA1c (%)'),
        _text(f._hba1c, hint: 'e.g. 8.4', error: errors['hba1c'], decimal: true),
        _caption('Weight (kg)'),
        _text(f._weight, hint: 'e.g. 80', error: errors['weight'], decimal: true),
        _caption('Height (cm)'),
        _text(f._height, hint: 'e.g. 170', error: errors['height'], decimal: true),
        const SizedBox(height: 10),
        _Computed('BMI', f._bmiLabel),
        _caption('Current neuropathy medications'),
        _chips(NeuropathyMedication.values, f._medications, (m) => m.label),
        if (f._medications.contains(NeuropathyMedication.other)) ...[
          const SizedBox(height: 10),
          _text(f._medicationsOther,
              hint: 'Enter the other medications', error: errors['medicationsOther'], maxLength: 200),
        ],
        if (f._type == NeuropathyType.uremic) ...[
          _caption('Kidney dialysis'),
          _dropdown<bool>(
              const [true, false], f._dialysis, (v) => v ? 'Yes' : 'No', 'Not recorded', (v) => f._dialysis = v,
              clearable: true),
        ],
        if (f._type == NeuropathyType.cipn) ...[
          _caption('Chemotherapy agent'),
          _text(f._agent, hint: 'e.g. Paclitaxel', maxLength: 200),
        ],
      ],
    );
  }

  Future<void> _pickStart(BuildContext context) async {
    final f = form;
    final picked = await showDatePicker(
      context: context,
      initialDate: f._startDate,
      firstDate: DateTime.utc(f._startDate.year - 1),
      lastDate: DateTime.utc(f._startDate.year + 2),
    );
    if (picked != null) f._set(() => f._startDate = DateTime.utc(picked.year, picked.month, picked.day));
  }

  Widget _caption(String text) =>
      Padding(padding: const EdgeInsets.only(top: 12, bottom: 6), child: Text(text, style: _body));

  Widget _chips<T>(List<T> all, Set<T> chosen, String Function(T) label) => Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final v in all)
            ToggleChip(
              label: label(v),
              selected: chosen.contains(v),
              onTap: enabled ? () => form._set(() => chosen.contains(v) ? chosen.remove(v) : chosen.add(v)) : null,
            ),
        ],
      );

  /// [clearable]: a first item without a value, to take a choice back
  Widget _dropdown<T>(List<T> all, T? value, String Function(T) label, String hint, ValueChanged<T?> choose,
          {bool clearable = false}) =>
      DropdownButtonFormField<T?>(
        isExpanded: true,
        // null: one line per item, or as many as its text needs
        itemHeight: null,
        isDense: false,
        initialValue: value,
        decoration: glassInputDecoration('').copyWith(
          // Without it the (empty) label hides the hint
          floatingLabelBehavior: FloatingLabelBehavior.always,
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        ),
        dropdownColor: AppGlassColors.baseDark,
        style: _body,
        iconEnabledColor: Colors.white70,
        hint: Text(hint, style: _hint),
        items: [
          if (clearable) DropdownMenuItem<T?>(value: null, child: Text(hint, style: _hint)),
          for (final v in all) DropdownMenuItem<T?>(value: v, child: Text(label(v))),
        ],
        onChanged: enabled ? (v) => form._set(() => choose(v)) : null,
      );

  Widget _text(
    TextEditingController controller, {
    required String hint,
    String? error,
    String? helper,
    bool digits = false,
    bool decimal = false,
    int? maxLength,
  }) =>
      TextField(
        controller: controller,
        enabled: enabled,
        keyboardType: digits
            ? TextInputType.number
            : decimal
                ? const TextInputType.numberWithOptions(decimal: true)
                : TextInputType.text,
        inputFormatters: [
          if (digits) FilteringTextInputFormatter.digitsOnly,
          if (decimal) FilteringTextInputFormatter.allow(RegExp(r'^\d{0,3}([.,]\d?)?')),
          LengthLimitingTextInputFormatter(digits ? 3 : maxLength),
        ],
        style: _body,
        cursorColor: Colors.white,
        decoration: glassInputDecoration('').copyWith(
          // Without it the (empty) label hides the hint
          floatingLabelBehavior: FloatingLabelBehavior.always,
          hintText: hint,
          hintStyle: _hint,
          helperText: helper,
          errorText: error,
          errorMaxLines: 3,
          errorStyle: AppText.error,
        ),
      );
}

class _Title extends StatelessWidget {
  const _Title(this.text, this.icon);
  final String text;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 20, bottom: 8),
        child: Row(
          children: [
            Icon(icon, size: 14, color: AppAccent.caseC),
            const SizedBox(width: 6),
            Flexible(
              child: Text(text, style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w600)),
            ),
          ],
        ),
      );
}

class _Error extends StatelessWidget {
  const _Error(this.message);
  final String? message;

  @override
  Widget build(BuildContext context) => message == null
      ? const SizedBox.shrink()
      : Padding(padding: const EdgeInsets.only(top: 6), child: Text(message!, style: AppText.error));
}

/// A value the app calculates from the fields above it
class _Computed extends StatelessWidget {
  const _Computed(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Row(
        children: [
          Flexible(child: Text('$label: ', style: const TextStyle(color: Colors.white70, fontSize: 13))),
          Text(value, style: const TextStyle(color: AppAccent.patient, fontSize: 15, fontWeight: FontWeight.w700)),
        ],
      );
}
