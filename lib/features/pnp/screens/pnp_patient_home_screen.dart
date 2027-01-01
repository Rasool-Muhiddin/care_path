import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../core/auth/auth_state.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/time/baghdad_time.dart';
import '../../../core/widgets/app_widgets.dart';
import '../../../core/widgets/glass_container.dart';
import '../../../core/widgets/session_calendar.dart';
import '../../../core/widgets/skeleton.dart';
import '../../chat/logic/chat_notifier.dart';
import '../../doctor/models/case_model.dart';
import '../../patient/models/session_model.dart';
import '../../patient/patient_providers.dart';
import '../../settings/settings_screen.dart';
import '../models/pnp_details.dart';
import '../pnp_repository.dart';
import '../widgets/course_progress.dart';
import 'session_dialogs.dart';

/// Shorter than this: the patient is asked whether the session really ended
const _shortSessionMinutes = 5;

/// The home screen of a PNP patient (Arabic): the course, the session timer,
/// the symptom check-in, "my progress" and the calendar. Sessions are not
/// daily, so nothing here asks for one.
class PnpPatientHomeScreen extends ConsumerStatefulWidget {
  const PnpPatientHomeScreen({super.key});

  @override
  ConsumerState<PnpPatientHomeScreen> createState() => _PnpPatientHomeScreenState();
}

class _PnpPatientHomeScreenState extends ConsumerState<PnpPatientHomeScreen> {
  late final AppLifecycleListener _lifecycle;
  DateTime _day = baghdadToday();

  @override
  void initState() {
    super.initState();
    // The app can stay in memory for days
    _lifecycle = AppLifecycleListener(onResume: () {
      if (_day == baghdadToday()) return;
      setState(() => _day = baghdadToday());
      _refresh();
    });
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    super.dispose();
  }

  void _refresh() {
    ref.invalidate(myCaseProvider);
    ref.invalidate(mySessionsProvider);
    ref.invalidate(symptomCheckInsProvider);
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authStateProvider);
    final caseAsync = ref.watch(myCaseProvider);
    final c = caseAsync.valueOrNull;
    final details = c?.pnp;
    final sessionsAsync = ref.watch(mySessionsProvider);
    final checkInsAsync = c == null ? null : ref.watch(symptomCheckInsProvider(c.id));
    final sessions = [...?sessionsAsync.valueOrNull?.where((s) => s.caseId == c?.id)];
    final error = caseAsync.error ?? sessionsAsync.error ?? checkInsAsync?.error;
    final ready = details != null && sessionsAsync.hasValue && (checkInsAsync?.hasValue ?? false);
    final unread = c == null ? 0 : ref.watch(unreadByCaseProvider).value?[c.id] ?? 0;

    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        foregroundColor: Colors.white,
        actions: [
          if (c != null)
            IconButton(
              icon: Badge(
                isLabelVisible: unread > 0,
                label: Text('$unread'),
                child: const Icon(Icons.chat_bubble_outline, color: Colors.white),
              ),
              tooltip: 'المحادثة مع الطبيب',
              onPressed: () => context.push('/patient/chat/${c.id}', extra: c.status),
            ),
          SettingsButton(strings: SettingsStrings.ar),
        ],
      ),
      body: AppGradientBackground(
        child: SafeArea(
          child: RefreshIndicator(
            color: AppGlassColors.baseDark,
            backgroundColor: Colors.white,
            onRefresh: () async => _refresh(),
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
              children: [
                Text('مرحباً ${auth is AuthAuthenticated ? auth.user.username : ''}', style: AppText.headline),
                const SizedBox(height: 12),
                if (ready)
                  ..._content(c!, details, sessions, SymptomHistory(details, sessions, checkInsAsync!.value!))
                else if (error != null)
                  _LoadError(message: '$error', onRetry: _refresh)
                else ...[
                  const SkeletonTextCard(),
                  const SizedBox(height: 16),
                  const SkeletonCalendar(),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  List<Widget> _content(CaseModel c, PnpDetails d, List<SessionModel> sessions, SymptomHistory history) {
    final planned = c.totalSessionsPlanned ?? 0;
    final done = sessions.length;
    final doneToday = sessions.any((s) => isBaghdadToday(s.sessionDate));
    final completed = done >= planned;
    return [
      GlassContainer(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CourseProgress(
              title: 'الجلسة ${doneToday || completed ? done : done + 1} من $planned',
              completed: done,
              planned: planned,
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                _Counter('الجلسات المكتملة', '$done', AppAccent.patient),
                const SizedBox(width: 10),
                _Counter('المتبقية', '${(planned - done).clamp(0, planned)}', AppAccent.caseC),
              ],
            ),
            const SizedBox(height: 12),
            Text('تاريخ الانتهاء المتوقع: ${dayLabel(d.expectedEndDate)}',
                style: const TextStyle(color: Colors.white, fontSize: 14)),
          ],
        ),
      ),
      const SizedBox(height: 16),
      _SessionCard(key: ValueKey(c.id), caseModel: c, details: d, sessions: sessions, history: history),
      if (c.treatmentPlan.isNotEmpty || c.deviceTypeName != null) ...[
        const SizedBox(height: 16),
        GlassContainer(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (c.deviceTypeName != null) Text('الجهاز: ${c.deviceTypeName}', style: AppText.tileTitle),
              if (c.treatmentPlan.isNotEmpty) ...[
                if (c.deviceTypeName != null) const SizedBox(height: 12),
                const Text('خطة العلاج', style: AppText.tileTitle),
                const SizedBox(height: 6),
                Text(c.treatmentPlan, style: const TextStyle(color: Colors.white)),
              ],
            ],
          ),
        ),
      ],
      const SizedBox(height: 24),
      const SectionHeader(
        icon: Icons.insights,
        color: AppAccent.caseC,
        title: 'تقدّمي',
        subtitleText: 'شدة كل عرض قبل العلاج وآخر تقييم لك (من 1 إلى 10)',
      ),
      const SizedBox(height: 10),
      _MyProgress(history),
      const SizedBox(height: 24),
      SectionHeader(
        icon: Icons.event_note_outlined,
        color: AppAccent.patient,
        title: 'جلساتي',
        subtitleText: '$done جلسة مسجّلة',
      ),
      const SizedBox(height: 10),
      SessionCalendar(sessions: sessions, strings: SessionCalendarStrings.ar, hasCurrent: false),
    ];
  }
}

/// Start, end or cancel the session of today, and what follows from it: the
/// check-in and yesterday's forgotten session.
class _SessionCard extends ConsumerStatefulWidget {
  const _SessionCard({
    super.key,
    required this.caseModel,
    required this.details,
    required this.sessions,
    required this.history,
  });
  final CaseModel caseModel;
  final PnpDetails details;
  final List<SessionModel> sessions;
  final SymptomHistory history;

  @override
  ConsumerState<_SessionCard> createState() => _SessionCardState();
}

class _SessionCardState extends ConsumerState<_SessionCard> {
  DateTime? _startedAt;

  /// Fixed when the patient ends the session, so that trying again after a
  /// network error saves the same duration
  int? _endedMinutes;
  bool _loaded = false;
  bool _busy = false;
  Timer? _ticker;

  int get _caseId => widget.caseModel.id;

  bool _hasSessionOn(DateTime day) => widget.sessions.any((s) => baghdadDayOf(s.sessionDate) == day);

  @override
  void initState() {
    super.initState();
    _restore();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    super.dispose();
  }

  /// A timer still running from before the app was closed. One from yesterday is
  /// saved as yesterday's session; an older one cannot be saved any more.
  Future<void> _restore() async {
    final startedAt = await ref.read(sessionTimerStoreProvider).read(_caseId);
    if (!mounted) return;
    final yesterday = baghdadToday().subtract(const Duration(days: 1));
    if (startedAt != null && baghdadDayOf(startedAt).isBefore(yesterday)) {
      await ref.read(sessionTimerStoreProvider).write(_caseId, null);
      if (!mounted) return;
      _say('لم تُحفظ جلسة ${dayLabel(baghdadDayOf(startedAt))} لأنه لم يتم إنهاؤها. يمكن تسجيل جلسة اليوم أو أمس فقط.');
      setState(() => _loaded = true);
      return;
    }
    setState(() => _loaded = true);
    if (startedAt != null) _run(startedAt);
  }

  void _run(DateTime startedAt) {
    _ticker?.cancel();
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
    setState(() => _startedAt = startedAt);
  }

  Duration get _elapsed {
    final elapsed = DateTime.now().difference(_startedAt!);
    const most = Duration(minutes: maxSessionMinutes);
    return elapsed.isNegative ? Duration.zero : (elapsed > most ? most : elapsed);
  }

  void _say(String text) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _start() async {
    final now = DateTime.now();
    _run(now);
    await ref.read(sessionTimerStoreProvider).write(_caseId, now);
  }

  Future<void> _stop() async {
    _ticker?.cancel();
    setState(() {
      _startedAt = null;
      _endedMinutes = null;
    });
    await ref.read(sessionTimerStoreProvider).write(_caseId, null);
  }

  Future<void> _cancel() async {
    final ok = await askPatient(
      context,
      title: 'إلغاء الجلسة',
      text: 'لن تُحفظ هذه الجلسة. هل تريد إلغاءها؟',
      yes: 'نعم، إلغاء الجلسة',
      no: 'لا، متابعة',
    );
    if (ok == true && mounted) await _stop();
  }

  Future<void> _end() async {
    if (_endedMinutes == null) {
      if (_elapsed.inMinutes < _shortSessionMinutes) {
        final ok = await askPatient(
          context,
          title: 'الجلسة قصيرة',
          text: 'مرّت أقل من $_shortSessionMinutes دقائق على بدء الجلسة. هل انتهت فعلاً؟',
          yes: 'نعم، إنهاء الجلسة',
          no: 'لا، متابعة',
        );
        if (ok != true || !mounted) return;
      }
      _endedMinutes = (_elapsed.inSeconds / 60).round().clamp(1, maxSessionMinutes);
      _ticker?.cancel();
    }
    final startDay = baghdadDayOf(_startedAt!);
    final saved = await _save(_endedMinutes!, startDay == baghdadToday() ? null : startDay);
    if (saved != null) {
      await _stop();
      if (mounted) await _afterSaving(saved);
    }
  }

  Future<void> _logYesterday() async {
    final day = baghdadToday().subtract(const Duration(days: 1));
    final minutes = await askYesterdayMinutes(context, widget.details.sessionMinutes);
    if (minutes == null || !mounted) return;
    final saved = await _save(minutes, day);
    if (saved != null && mounted) await _afterSaving(saved);
  }

  Future<SessionModel?> _save(int minutes, DateTime? day) async {
    setState(() => _busy = true);
    try {
      final saved = await ref.read(patientRepositoryProvider).createSession(
            NewSessionPayload(caseId: _caseId, durationMinutes: minutes, forDate: day == null ? null : apiDay(day)),
          );
      if (mounted) _say('تم حفظ الجلسة. المدة: $minutes دقيقة');
      return saved;
    } catch (e) {
      if (mounted) _say('$e');
      return null;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// The check-in first: the new data redraws the screen behind it
  Future<void> _afterSaving(SessionModel session) async {
    await _checkIn(session);
    if (!mounted) return;
    ref.invalidate(mySessionsProvider);
    ref.invalidate(myCaseProvider);
  }

  Future<void> _checkIn(SessionModel session) async {
    final saved = await showSymptomCheckIn(context, history: widget.history, sessionId: session.id);
    if (saved != true || !mounted) return;
    ref.invalidate(symptomCheckInsProvider(_caseId));
    _say('شكراً، تم حفظ تقييم أعراضك');
  }

  @override
  Widget build(BuildContext context) {
    if (!_loaded) return const Skeleton(child: Bone(height: 52, radius: 14));
    return GlassContainer(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: _startedAt != null ? _running() : _idle(),
      ),
    );
  }

  List<Widget> _running() {
    final elapsed = _endedMinutes == null ? _elapsed : Duration(minutes: _endedMinutes!);
    String two(int n) => n.toString().padLeft(2, '0');
    final atMost = elapsed.inMinutes >= maxSessionMinutes;
    return [
      const Text('الجلسة جارية', textAlign: TextAlign.center, style: AppText.sectionTitle),
      const SizedBox(height: 6),
      Text(
        '${two(elapsed.inMinutes)}:${two(elapsed.inSeconds % 60)}',
        textAlign: TextAlign.center,
        textDirection: TextDirection.ltr,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 44,
          fontWeight: FontWeight.w700,
          fontFeatures: [FontFeature.tabularFigures()],
        ),
      ),
      Text(
        atMost
            ? 'وصلت الجلسة إلى الحد الأقصى ($maxSessionMinutes دقيقة). اضغط "إنهاء الجلسة".'
            : 'المدة المقررة: ${widget.details.sessionMinutes} دقيقة',
        textAlign: TextAlign.center,
        style: const TextStyle(color: Colors.white70, fontSize: 13),
      ),
      const SizedBox(height: 14),
      _BigButton(
        label: _endedMinutes == null ? 'إنهاء الجلسة' : 'إعادة محاولة الحفظ',
        icon: Icons.stop_circle_outlined,
        busy: _busy,
        onPressed: _end,
      ),
      const SizedBox(height: 6),
      TextButton(
        onPressed: _busy ? null : _cancel,
        style: TextButton.styleFrom(foregroundColor: Colors.white70),
        child: const Text('إلغاء الجلسة'),
      ),
    ];
  }

  List<Widget> _idle() {
    final c = widget.caseModel;
    final today = baghdadToday();
    final yesterday = today.subtract(const Duration(days: 1));
    final awaiting = widget.history.awaitingCheckIn;
    final closed = c.status == CaseStatus.closed;
    final completed = widget.sessions.length >= (c.totalSessionsPlanned ?? 0);
    final doneToday = _hasSessionOn(today);
    final canLogYesterday =
        !closed && !completed && !_hasSessionOn(yesterday) && !baghdadDayOf(c.createdAt).isAfter(yesterday);

    Widget message(IconData icon, String text) => Row(
          children: [
            Icon(icon, color: AppAccent.patient),
            const SizedBox(width: 10),
            Expanded(child: Text(text, style: const TextStyle(color: Colors.white, fontSize: 15))),
          ],
        );

    return [
      if (closed)
        message(Icons.task_alt, 'تم إغلاق حالتك من قبل الطبيب. لا يمكن تسجيل جلسات جديدة.')
      else if (completed)
        message(Icons.check_circle, 'أكملت كل الجلسات المقررة. سيخبرك طبيبك بالخطوة التالية.')
      else if (doneToday)
        message(Icons.check_circle, 'تم تسجيل جلسة اليوم')
      else
        _BigButton(label: 'بدء الجلسة', icon: Icons.play_circle_outline, busy: _busy, onPressed: _start),
      if (awaiting != null && !closed) ...[
        const SizedBox(height: 10),
        _BigButton(
          label: 'تقييم الأعراض بعد الجلسة',
          icon: Icons.tune,
          busy: _busy,
          onPressed: () => _checkIn(awaiting),
        ),
      ],
      if (canLogYesterday) ...[
        const SizedBox(height: 6),
        TextButton(
          onPressed: _busy ? null : _logYesterday,
          style: TextButton.styleFrom(foregroundColor: Colors.white70),
          child: const Text('تسجيل جلسة أجريتها يوم أمس', textAlign: TextAlign.center),
        ),
      ],
    ];
  }
}

class _BigButton extends StatelessWidget {
  const _BigButton({required this.label, required this.icon, required this.busy, required this.onPressed});
  final String label;
  final IconData icon;
  final bool busy;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) => FilledButton.icon(
        onPressed: busy ? null : onPressed,
        style: FilledButton.styleFrom(
          backgroundColor: AppAccent.patient,
          foregroundColor: AppGlassColors.baseDark,
          disabledBackgroundColor: Colors.white24,
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        ),
        icon: busy
            ? const SizedBox(
                width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
            : Icon(icon),
        label: Text(label,
            textAlign: TextAlign.center, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
      );
}

class _Counter extends StatelessWidget {
  const _Counter(this.label, this.value, this.color);
  final String label;
  final String value;
  final Color color;

  @override
  Widget build(BuildContext context) => Expanded(
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.07),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Column(
            children: [
              Text(value, style: TextStyle(color: color, fontSize: 22, fontWeight: FontWeight.bold)),
              const SizedBox(height: 2),
              Text(label, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white70, fontSize: 12)),
            ],
          ),
        ),
      );
}

/// Each symptom before treatment and now
class _MyProgress extends StatelessWidget {
  const _MyProgress(this.history);
  final SymptomHistory history;

  @override
  Widget build(BuildContext context) {
    Widget number(String caption, int? value) => Column(
          children: [
            Text('${value ?? '—'}',
                style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w700)),
            Text(caption, style: const TextStyle(color: Colors.white60, fontSize: 11.5)),
          ],
        );
    final symptoms = history.symptoms;

    return GlassContainer(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final (i, s) in symptoms.indexed) ...[
            if (i > 0) const Divider(height: 1, color: Colors.white12),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(history.details.symptomLabel(s, arabic: true), style: AppText.tileTitle),
                        _change(history.change(s)),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  number('قبل العلاج', history.before(s)),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 8),
                    // Points the way the text runs (mirrored in RTL)
                    child: Icon(Icons.arrow_forward, size: 18, color: Colors.white54),
                  ),
                  number('آخر تقييم', history.latest(s)),
                ],
              ),
            ),
          ],
          if (!history.hasRatings)
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: Text('يظهر تقدّمك هنا بعد تقييم أعراضك في نهاية أول جلسة.',
                  style: TextStyle(color: Colors.white70, fontSize: 13)),
            ),
        ],
      ),
    );
  }

  Widget _change(int? change) {
    if (change == null) return const SizedBox.shrink();
    final (text, color) = switch (change) {
      < 0 => ('تحسّن بمقدار ${-change}', AppAccent.patient),
      > 0 => ('ازداد بمقدار $change', AppAccent.unlinked),
      _ => ('بدون تغيير', Colors.white60),
    };
    return Text(text, style: TextStyle(color: color, fontSize: 12.5));
  }
}

class _LoadError extends StatelessWidget {
  const _LoadError({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => GlassContainer(
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            Text(message, textAlign: TextAlign.center, style: AppText.error),
            const SizedBox(height: 14),
            OutlinedButton.icon(
              onPressed: onRetry,
              style: OutlinedButton.styleFrom(foregroundColor: Colors.white),
              icon: const Icon(Icons.refresh, size: 18),
              label: const Text('إعادة المحاولة'),
            ),
          ],
        ),
      );
}
