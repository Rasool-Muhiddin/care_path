import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme/app_theme.dart';
import '../../core/widgets/app_widgets.dart';
import '../../core/widgets/auto_direction.dart';
import '../../core/widgets/glass_container.dart';
import '../../core/widgets/ltr_scope.dart';
import '../../core/widgets/skeleton.dart';
import '../doctor/models/case_model.dart';
import 'case_visit_model.dart';
import 'visit_form_screen.dart';
import 'visit_repository.dart';

/// The visits of one case. Shows the latest visit only; the search bar finds
/// another one by its number or date. The doctor adds visits and edits the
/// ones they created; engineers ([canCreate] false) only read.
class VisitsScreen extends ConsumerStatefulWidget {
  const VisitsScreen({super.key, required this.caseModel, required this.canCreate});

  final CaseModel caseModel;
  final bool canCreate;

  @override
  ConsumerState<VisitsScreen> createState() => _VisitsScreenState();
}

class _VisitsScreenState extends ConsumerState<VisitsScreen> {
  static const _typingPause = Duration(milliseconds: 400);

  final _searchController = TextEditingController();
  Timer? _debounce;

  /// At most one of the two is set; neither = the latest visit.
  int? _number;
  DateTime? _date;

  int get _caseId => widget.caseModel.id;
  VisitQuery get _latest => latestVisitQuery(_caseId);
  VisitQuery get _query => (caseId: _caseId, number: _number, date: _date);

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  /// Sets the search and the text shown in the bar; no argument clears it.
  void _search({int? number, DateTime? date}) {
    _debounce?.cancel();
    _searchController.text = date != null ? formatVisitDate(date) : (number?.toString() ?? '');
    setState(() {
      _number = number;
      _date = date;
    });
  }

  // Searches while typing: the iPhone number keyboard has no "search" key.
  void _onTyped(String text) {
    _debounce?.cancel();
    setState(() {}); // the clear button follows the text
    _debounce = Timer(_typingPause, () => setState(() => _number = int.tryParse(text)));
  }

  Future<void> _pickDate() async {
    final picked = await pickVisitDate(context, _date);
    if (picked != null && mounted) _search(date: picked);
  }

  Future<void> _refresh() async {
    ref.invalidate(caseVisitsProvider);
    await ref.read(caseVisitsProvider(_query).future);
  }

  Future<void> _openForm([CaseVisitModel? visit]) async {
    final saved = await Navigator.of(context).push<CaseVisitModel>(
      MaterialPageRoute(builder: (_) => VisitFormScreen(caseId: _caseId, visit: visit)),
    );
    if (saved == null || !mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Visit #${saved.visitNumber} saved')));
    ref.invalidate(caseVisitsProvider);
    // Show the saved visit: it is not the latest one when its date is earlier
    bool isLatest;
    try {
      final page = await ref.read(caseVisitsProvider(_latest).future);
      isLatest = page.visits.firstOrNull?.id == saved.id;
    } catch (_) {
      isLatest = true; // the screen shows the error with a Retry button
    }
    if (mounted) _search(number: isLatest ? null : saved.visitNumber);
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.caseModel;
    final patientName = c.patientName.isNotEmpty ? c.patientName : 'Patient #${c.patientId}';
    final visits = ref.watch(caseVisitsProvider(_query));
    final latestId = ref.watch(caseVisitsProvider(_latest)).valueOrNull?.visits.firstOrNull?.id;

    return LtrScope(
      child: Scaffold(
        extendBodyBehindAppBar: true,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          foregroundColor: Colors.white,
          title: const Text('Visits', style: TextStyle(color: Colors.white)),
        ),
        floatingActionButton: widget.canCreate
            ? FloatingActionButton.extended(
                backgroundColor: AppGlassColors.baseLight,
                foregroundColor: Colors.white,
                onPressed: _openForm,
                icon: const Icon(Icons.add),
                label: const Text('New Visit'),
              )
            : null,
        body: AppGradientBackground(
          child: SafeArea(
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        patientName,
                        textDirection: directionOf(patientName),
                        textAlign: TextAlign.left,
                        style: AppText.headline,
                      ),
                      const SizedBox(height: 12),
                      _searchBar(),
                    ],
                  ),
                ),
                Expanded(
                  child: visits.when(
                    loading: () => const SkeletonPage(
                      padding: EdgeInsets.symmetric(horizontal: 16),
                      children: [
                        SkeletonTextCard(lines: 5),
                        SizedBox(height: 12),
                        SkeletonTextCard(lines: 5),
                        SizedBox(height: 12),
                        SkeletonTextCard(lines: 5),
                      ],
                    ),
                    error: (e, _) => ErrorView(
                      message: 'Failed to load visits: $e',
                      onRetry: () => ref.invalidate(caseVisitsProvider),
                    ),
                    data: (page) => RefreshIndicator(
                      onRefresh: _refresh,
                      color: Colors.white,
                      backgroundColor: AppGlassColors.baseDark,
                      child: page.visits.isEmpty ? _empty() : _list(page.visits, latestId),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _searchBar() {
    return Row(
      children: [
        Expanded(
          child: TextField(
            controller: _searchController,
            // A picked date is shown here; tapping it opens the calendar again
            readOnly: _date != null,
            onTap: _date != null ? _pickDate : null,
            onChanged: _onTyped,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(6)],
            style: const TextStyle(color: Colors.white),
            cursorColor: Colors.white,
            decoration: glassInputDecoration(_date != null ? 'Visit date' : 'Visit number').copyWith(
              prefixIcon: const Icon(Icons.search, color: Colors.white70),
              suffixIcon: _searchController.text.isEmpty
                  ? null
                  : IconButton(
                      icon: const Icon(Icons.close, color: Colors.white70),
                      tooltip: 'Clear search',
                      onPressed: _search,
                    ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        IconButton(
          icon: const Icon(Icons.calendar_month_outlined, color: Colors.white),
          tooltip: 'Search by date',
          style: IconButton.styleFrom(
            backgroundColor: Colors.white.withValues(alpha: 0.14),
            minimumSize: const Size(48, 48),
          ),
          onPressed: _pickDate,
        ),
      ],
    );
  }

  Widget _empty() {
    if (_number != null || _date != null) {
      return const EmptyView(icon: Icons.search_off, color: AppAccent.caseC, message: 'No visit found');
    }
    return EmptyView(
      icon: Icons.medical_information_outlined,
      color: AppAccent.doctor,
      message: widget.canCreate
          ? 'No visits yet.\nTap "New Visit" after the patient\'s clinic visit.'
          : 'No visits yet.',
    );
  }

  Widget _list(List<CaseVisitModel> visits, int? latestId) {
    return ListView.separated(
      physics: const AlwaysScrollableScrollPhysics(),
      // Room for the "New Visit" button below the last card
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 96),
      itemCount: visits.length,
      separatorBuilder: (_, __) => const SizedBox(height: 12),
      itemBuilder: (_, i) => _VisitCard(
        visit: visits[i],
        isLatest: visits[i].id == latestId,
        onEdit: widget.canCreate && visits[i].canEdit ? () => _openForm(visits[i]) : null,
      ),
    );
  }
}

class _VisitCard extends StatelessWidget {
  const _VisitCard({required this.visit, required this.isLatest, this.onEdit});
  final CaseVisitModel visit;
  final bool isLatest;
  final VoidCallback? onEdit;

  static const _label = TextStyle(color: AppAccent.doctor, fontSize: 12.5, fontWeight: FontWeight.w600);
  static const _value = TextStyle(color: Colors.white, fontSize: 14, height: 1.4);

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (isLatest)
                      const Text(
                        'Latest visit',
                        style: TextStyle(color: AppAccent.patient, fontSize: 12.5, fontWeight: FontWeight.w600),
                      ),
                    Text('Visit #${visit.visitNumber}', style: AppText.headline),
                  ],
                ),
              ),
              if (onEdit != null)
                IconButton(
                  icon: const Icon(Icons.edit_outlined, color: Colors.white),
                  tooltip: 'Edit visit',
                  onPressed: onEdit,
                ),
            ],
          ),
          _field('Visit Date', formatVisitDate(visit.visitDate)),
          _field('Doctor', visit.doctorName),
          for (final MapEntry(:key, :value) in visit.texts.entries) _field(key.label, value),
        ],
      ),
    );
  }

  Widget _field(String label, String value) => Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(label, style: _label),
            const SizedBox(height: 2),
            Text(
              value.isEmpty ? '—' : value,
              textDirection: directionOf(value),
              textAlign: TextAlign.left,
              style: _value,
            ),
          ],
        ),
      );
}
