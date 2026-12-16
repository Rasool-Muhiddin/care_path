import 'dart:async';
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/auth/auth_state.dart';
import '../../../core/widgets/glass_container.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/time/baghdad_time.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../../core/widgets/ltr_scope.dart';
import '../doctor_providers.dart';
import '../models/case_model.dart';
import 'case_details_screen.dart';
import '../../discussion/presentation/discussion_room_button.dart';
import '../../settings/settings_screen.dart';

/// Doctor's home screen: list of their cases, prioritized (active cases
/// needing follow-up first).
///
/// Note: sorting currently relies only on `status`, because "last
/// session" data isn't available here yet. To actually show "patients
/// who haven't logged a session today", we'd need to fetch each case's
/// latest TreatmentSession (either a new aggregate endpoint, or a field
/// added to CaseSerializer).
class DoctorHomeScreen extends ConsumerStatefulWidget {
  const DoctorHomeScreen({super.key});

  @override
  ConsumerState<DoctorHomeScreen> createState() => _DoctorHomeScreenState();
}

class _DoctorHomeScreenState extends ConsumerState<DoctorHomeScreen> {
  /// Wait this long after the last keystroke before asking the server.
  static const _searchDebounce = Duration(milliseconds: 400);

  final _searchController = TextEditingController();
  Timer? _debounce;

  /// The query actually sent to the server (trimmed, after the debounce).
  /// Empty = the normal "My Cases" list.
  String _query = '';

  @override
  void dispose() {
    _debounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _onSearchChanged(String text) {
    _debounce?.cancel();
    // Rebuild now so the clear (X) button and the pending spinner follow the text
    setState(() {});
    _debounce = Timer(_searchDebounce, () {
      if (!mounted) return;
      final query = text.trim();
      if (query != _query) setState(() => _query = query);
    });
  }

  void _clearSearch() {
    _debounce?.cancel();
    _searchController.clear();
    setState(() => _query = '');
  }

  /// True while typed text hasn't been sent yet (inside the debounce window).
  bool get _searchPending => _searchController.text.trim() != _query;

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authStateProvider);
    final username = authState is AuthAuthenticated ? authState.user.username : '';
    final searching = _query.isNotEmpty;
    final casesAsync =
        searching ? ref.watch(doctorCaseSearchProvider(_query)) : ref.watch(myCasesProvider);
    final topPadding = kToolbarHeight + MediaQuery.of(context).padding.top;

    void reload() => searching
        ? ref.invalidate(doctorCaseSearchProvider(_query))
        : ref.invalidate(myCasesProvider);

    return LtrScope(
      child: Scaffold(
        extendBodyBehindAppBar: true,
        backgroundColor: AppGlassColors.baseDark,
        appBar: AppBar(
          title: _DrTitle(username: username),
          backgroundColor: Colors.transparent,
          elevation: 0,
          iconTheme: const IconThemeData(color: Colors.white),
          flexibleSpace: ClipRect(
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
              child: Container(color: Colors.white.withValues(alpha: 0.06)),
            ),
          ),
          actions: [
            // Discussion room for doctors and engineers (unread badge)
            const DiscussionRoomButton(),
            // Settings (account info, log out, delete account, ...)
            SettingsButton(strings: SettingsStrings.en),
          ],
        ),
        floatingActionButton: _GlassFab(
          onPressed: () => context.push('/doctor/new-case'),
        ),
        body: AppGradientBackground(
          child: Padding(
            padding: EdgeInsets.only(top: topPadding),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 0),
                  child: _PatientSearchBar(
                    controller: _searchController,
                    loading: _searchPending || (searching && casesAsync.isLoading),
                    onChanged: _onSearchChanged,
                    onClear: _clearSearch,
                  ),
                ),
                Expanded(
                  child: RefreshIndicator(
                    onRefresh: () async => reload(),
                    child: casesAsync.when(
                      loading: () =>
                          const Center(child: CircularProgressIndicator(color: Colors.white)),
                      error: (error, _) => ErrorView(
                        message: error.toString(),
                        onRetry: reload,
                      ),
                      data: (cases) {
                        if (cases.isEmpty) {
                          return searching
                              ? const EmptyView(
                                  icon: Icons.person_search_outlined,
                                  color: AppAccent.caseC,
                                  message: 'No patients found',
                                )
                              : const EmptyView(
                                  icon: Icons.folder_off_outlined,
                                  color: AppAccent.caseC,
                                  message: 'No cases yet — tap "New Case" to get started',
                                );
                        }
                        final sorted = _sortByPriority(cases);
                        return ListView(
                          physics: const AlwaysScrollableScrollPhysics(),
                          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                          padding: const EdgeInsets.fromLTRB(14, 12, 14, 88),
                          children: [
                            SectionHeader(
                              icon: searching ? Icons.person_search_outlined : Icons.folder_shared_outlined,
                              color: AppAccent.caseC,
                              title: searching ? 'Search Results' : 'My Cases',
                              subtitleSpans: [
                                TextSpan(
                                  text: '${sorted.length}',
                                  style: TextStyle(
                                    color: AppAccent.caseC,
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13,
                                    shadows: [
                                      Shadow(color: AppAccent.caseC.withValues(alpha: 0.55), blurRadius: 14),
                                    ],
                                  ),
                                ),
                                TextSpan(text: searching ? ' matching cases' : ' active cases'),
                              ],
                            ),
                            const SizedBox(height: 12),
                            _CasesGroup(cases: sorted),
                          ],
                        );
                      },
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

  /// Display priority: in-treatment first (needs daily follow-up), closed
  /// last (no attention needed now)
  List<CaseModel> _sortByPriority(List<CaseModel> cases) {
    int priorityOf(CaseStatus status) {
      switch (status) {
        case CaseStatus.inTreatment:
          return 0;
        case CaseStatus.closed:
          return 1;
      }
    }

    final sorted = [...cases]
      ..sort((a, b) {
        final p = priorityOf(a.status).compareTo(priorityOf(b.status));
        if (p != 0) return p;
        return b.updatedAt.compareTo(a.updatedAt);
      });
    return sorted;
  }
}

/// Glass search field for the doctor's patients: clear (X) button while
/// there is text, a small spinner while a search is pending or loading.
class _PatientSearchBar extends StatelessWidget {
  const _PatientSearchBar({
    required this.controller,
    required this.loading,
    required this.onChanged,
    required this.onClear,
  });

  final TextEditingController controller;
  final bool loading;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      borderRadius: 16,
      padding: EdgeInsets.zero,
      child: TextField(
        controller: controller,
        onChanged: onChanged,
        textInputAction: TextInputAction.search,
        style: const TextStyle(color: Colors.white),
        cursorColor: Colors.white,
        decoration: InputDecoration(
          hintText: 'Search patients',
          hintStyle: const TextStyle(color: Colors.white54),
          prefixIcon: const Icon(Icons.search, color: Colors.white70),
          border: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(vertical: 14),
          suffixIcon: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (loading)
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 6),
                  child: SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white70),
                  ),
                ),
              if (controller.text.isNotEmpty)
                IconButton(
                  tooltip: 'Clear search',
                  icon: const Icon(Icons.close, color: Colors.white70),
                  onPressed: onClear,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// AppBar title: a small glass-style "Dr" badge followed by the doctor's
/// name — replaces the plain "Dr. name" text. Long names wrap to a second
/// line instead of being cut with "...".
class _DrTitle extends StatelessWidget {
  const _DrTitle({required this.username});
  final String username;

  @override
  Widget build(BuildContext context) {
    const accent = AppAccent.doctor;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: accent.withValues(alpha: 0.18),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: accent.withValues(alpha: 0.5)),
          ),
          child: const Text(
            'Dr.',
            style: TextStyle(
              color: accent,
              fontSize: 12,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.2,
            ),
          ),
        ),
        if (username.isNotEmpty) ...[
          const SizedBox(width: 10),
          Flexible(
            child: Text(
              username,
              maxLines: 2,
              softWrap: true,
              overflow: TextOverflow.visible,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.w600,
                height: 1.15,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// A frosted, pill-shaped extended FAB matching the glass theme
/// (plain [FloatingActionButton.extended] can't blur its own
/// background, so this builds the same shape manually).
class _GlassFab extends StatelessWidget {
  const _GlassFab({required this.onPressed});
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      borderRadius: 28,
      opacity: 0.16,
      padding: EdgeInsets.zero,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(28),
          onTap: onPressed,
          child: const Padding(
            padding: EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.add, color: Colors.white),
                SizedBox(width: 8),
                Text('New Case', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// All case rows grouped inside a single glass panel, separated by
/// thin translucent dividers instead of one card per item.
class _CasesGroup extends StatelessWidget {
  const _CasesGroup({required this.cases});
  final List<CaseModel> cases;

  @override
  Widget build(BuildContext context) {
    return GlassContainer(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Column(
        children: [
          for (var i = 0; i < cases.length; i++) ...[
            _CaseTile(caseModel: cases[i]),
            if (i != cases.length - 1)
              Divider(
                height: 1,
                thickness: 1,
                indent: 14,
                endIndent: 14,
                color: Colors.white.withValues(alpha: 0.08),
              ),
          ],
        ],
      ),
    );
  }
}

class _CaseTile extends ConsumerWidget {
  const _CaseTile({required this.caseModel});
  final CaseModel caseModel;

  Color _statusColor(CaseStatus status) {
    switch (status) {
      case CaseStatus.inTreatment:
        return const Color(0xFF6EE7A0);
      case CaseStatus.closed:
        return Colors.white54;
    }
  }


  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final sessionsAsync = ref.watch(caseSessionsProvider(caseModel.id));
    final statusColor = _statusColor(caseModel.status);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: () {
          Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => CaseDetailsScreen(caseModel: caseModel)),
          );
        },
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            children: [
              IconBadge(icon: Icons.person, color: statusColor),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      caseModel.patientName.isNotEmpty
                          ? caseModel.patientName
                          : 'Patient #${caseModel.patientId}',
                      style: AppText.tileTitle,
                    ),
                    const SizedBox(height: 2),
                    // Wrap (not Row): diagnosis • sessions • Today moves to a new
                    // line on narrow phones / large fonts instead of overflowing.
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(caseModel.diagnosisType.label, style: AppText.tileSubtitle),
                        const Text(' • ', style: TextStyle(color: Colors.white38)),
                        sessionsAsync.when(
                          loading: () => const Text('...', style: AppText.tileSubtitle),
                          error: (_, __) => const Text('Sessions: —', style: AppText.tileSubtitle),
                          data: (sessions) {
                            final completedToday = sessions.any((s) => isBaghdadToday(s.sessionDate));
                            return Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text('${sessions.length} sessions', style: AppText.tileSubtitle),
                                if (completedToday) ...[
                                  const SizedBox(width: 6),
                                  const Icon(Icons.check_circle, size: 14, color: Color(0xFF6EE7A0)),
                                  const Text(' Today', style: TextStyle(color: Color(0xFF6EE7A0), fontSize: 12)),
                                ],
                              ],
                            );
                          },
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: statusColor.withValues(alpha: 0.4)),
                ),
                child: Text(
                  caseModel.status.label,
                  style: TextStyle(fontSize: 12, color: statusColor),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

