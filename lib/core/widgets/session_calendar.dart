import 'package:flutter/material.dart';

import '../../features/patient/models/session_model.dart';
import '../attacks/attack_models.dart';
import '../attacks/attack_stats.dart';
import '../attacks/attack_type.dart';
import '../theme/app_theme.dart';
import '../time/baghdad_time.dart';
import 'attack_type_badge.dart';
import 'glass_container.dart';

// Session days are grouped by Baghdad day (core/time/baghdad_time.dart),
// not the device timezone, so the calendar agrees with the backend's
// "one session per Baghdad calendar day" rule.

/// Integer key (yyyymmdd) for a Baghdad wall-clock [DateTime].
int _dayKey(DateTime baghdad) => baghdad.year * 10000 + baghdad.month * 100 + baghdad.day;

String _two(int n) => n.toString().padLeft(2, '0');

/// UI strings for [SessionCalendar]. Weekday names start on Saturday
/// (the local week start in Iraq).
class SessionCalendarStrings {
  const SessionCalendarStrings({
    required this.monthNames,
    required this.weekdayNames,
    required this.legendSession,
    required this.legendNoSession,
    required this.sessionsInMonth,
    required this.durationLabel,
    required this.timeLabel,
    required this.currentLabel,
    required this.legendCurrent,
    required this.loggedLate,
    required this.attacksOnDay,
    required this.attackDuration,
    required this.noSessionOnDay,
    required this.today,
  });

  final List<String> monthNames;
  final List<String> weekdayNames;
  final String legendSession;
  final String legendNoSession;
  final String Function(int count) sessionsInMonth;
  final String Function(int minutes) durationLabel;
  final String timeLabel;

  /// Stimulation current of the session ("—" when not recorded)
  final String currentLabel;

  /// Legend line explaining the bottom number in the staff cells (no room for units there)
  final String legendCurrent;

  /// Instead of the time, for yesterday's session recorded on [recordedAt]
  final String Function(String recordedAt) loggedLate;

  /// Day details: attack count, one attack's duration, and a day with attacks only
  final String Function(int count) attacksOnDay;
  final String Function(int seconds) attackDuration;
  final String noSessionOnDay;
  final String today;

  static final en = SessionCalendarStrings(
    monthNames: const [
      'January', 'February', 'March', 'April', 'May', 'June',
      'July', 'August', 'September', 'October', 'November', 'December',
    ],
    weekdayNames: const ['Sat', 'Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri'],
    legendSession: 'Session day',
    legendNoSession: 'No session',
    sessionsInMonth: (n) => '$n ${n == 1 ? 'session' : 'sessions'} this month',
    durationLabel: (m) => 'Duration: $m min',
    timeLabel: 'Time',
    currentLabel: 'Stimulation current',
    legendCurrent: 'Small bottom number: stimulation current (µA)',
    loggedLate: (at) => 'Logged late, on $at',
    attacksOnDay: (n) => 'Attacks: $n',
    attackDuration: formatAttackDuration,
    noSessionOnDay: 'No session on this day',
    today: 'Today',
  );

  static final ar = SessionCalendarStrings(
    monthNames: const [
      'كانون الثاني', 'شباط', 'آذار', 'نيسان', 'أيار', 'حزيران',
      'تموز', 'آب', 'أيلول', 'تشرين الأول', 'تشرين الثاني', 'كانون الأول',
    ],
    weekdayNames: const ['سبت', 'أحد', 'إثنين', 'ثلاثاء', 'أربعاء', 'خميس', 'جمعة'],
    legendSession: 'يوم جلسة',
    legendNoSession: 'بدون جلسة',
    sessionsInMonth: (n) => 'عدد الجلسات هذا الشهر: $n',
    durationLabel: (m) => 'المدة: $m دقيقة',
    timeLabel: 'الوقت',
    currentLabel: 'تيار التحفيز',
    legendCurrent: 'الرقم السفلي الصغير: تيار التحفيز (µA)',
    loggedLate: (at) => 'سُجّلت لاحقاً: $at',
    attacksOnDay: (n) => 'عدد النوبات: $n',
    attackDuration: (s) => formatAttackDuration(s, arabic: true),
    noSessionOnDay: 'لا توجد جلسة في هذا اليوم',
    today: 'اليوم',
  );
}

/// Monthly calendar of a case's treatment sessions, shared by the doctor's
/// case details screen (English, LTR) and the patient's home screen
/// (Arabic, RTL). Layout direction follows the ambient [Directionality].
///
/// Session days are highlighted; tapping one shows that day's session(s)
/// (and, for staff, its attacks) below the grid. Tapping the month title opens a month/year picker.
class SessionCalendar extends StatefulWidget {
  const SessionCalendar({
    super.key,
    required this.sessions,
    required this.strings,
    this.showCurrent = false,
    this.hasCurrent = true,
    this.attacks,
    this.types,
    this.monthInfo,
  }) : assert(!showCurrent || types != null);

  final List<SessionModel> sessions;
  final SessionCalendarStrings strings;

  /// Doctor and engineer: taller day cells with the day's attacks above the
  /// day number (one count per seizure type, in its color, only for types
  /// that occurred) and its stimulation current, smaller, below it ("—" for a
  /// session without one). The patient's calendar keeps the compact cells.
  final bool showCurrent;

  /// False for treatments without a stimulation current: not even "—" in the
  /// details of a day
  final bool hasCurrent;

  /// Counted on the Baghdad day they happened (not the day they were logged)
  /// and shown only with [showCurrent]. Null = unknown (not loaded).
  final List<AttackEventModel>? attacks;

  /// The case's seizure types and colors; required with [showCurrent]
  final AttackTypes? types;

  /// Shown below the legend for the displayed month (its first day)
  final Widget Function(DateTime month)? monthInfo;

  @override
  State<SessionCalendar> createState() => _SessionCalendarState();
}

class _SessionCalendarState extends State<SessionCalendar> {
  late int _year;
  late int _month;
  int? _selectedKey;
  bool _picking = false;
  late int _pickerYear;
  late Map<int, List<SessionModel>> _byDay;
  late Map<int, List<AttackEventModel>> _attacksByDay;

  @override
  void initState() {
    super.initState();
    final today = toBaghdad(DateTime.now());
    _year = today.year;
    _month = today.month;
    _pickerYear = _year;
    _byDay = _group(widget.sessions);
    _attacksByDay = _groupAttacks();
  }

  @override
  void didUpdateWidget(SessionCalendar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.sessions, widget.sessions)) _byDay = _group(widget.sessions);
    if (!identical(oldWidget.attacks, widget.attacks) || oldWidget.showCurrent != widget.showCurrent) {
      _attacksByDay = _groupAttacks();
    }
    if (!_byDay.containsKey(_selectedKey) && !_attacksByDay.containsKey(_selectedKey)) _selectedKey = null;
  }

  Map<int, List<AttackEventModel>> _groupAttacks() {
    final map = <int, List<AttackEventModel>>{};
    if (!widget.showCurrent) return map;
    for (final a in widget.attacks ?? const <AttackEventModel>[]) {
      (map[_dayKey(toBaghdad(a.occurredAt))] ??= []).add(a);
    }
    for (final list in map.values) {
      list.sort((a, b) => a.occurredAt.compareTo(b.occurredAt));
    }
    return map;
  }

  static Map<int, List<SessionModel>> _group(List<SessionModel> sessions) {
    final map = <int, List<SessionModel>>{};
    for (final s in sessions) {
      (map[_dayKey(toBaghdad(s.sessionDate))] ??= []).add(s);
    }
    for (final list in map.values) {
      list.sort((a, b) => a.sessionDate.compareTo(b.sessionDate));
    }
    return map;
  }

  void _shiftMonth(int delta) {
    setState(() {
      final m = DateTime.utc(_year, _month + delta);
      _year = m.year;
      _month = m.month;
      _selectedKey = null;
    });
  }

  void _goTo(int year, int month) {
    setState(() {
      _year = year;
      _month = month;
      _selectedKey = null;
      _picking = false;
    });
  }

  int get _sessionsInVisibleMonth {
    final from = _year * 10000 + _month * 100;
    var count = 0;
    _byDay.forEach((key, list) {
      if (key > from && key < from + 100) count += list.length;
    });
    return count;
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.strings;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GlassContainer(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _header(),
              const SizedBox(height: 6),
              if (_picking) _monthYearPicker() else _grid(),
              const SizedBox(height: 10),
              _legend(),
              if (widget.monthInfo != null && !_picking) ...[
                const SizedBox(height: 10),
                widget.monthInfo!(DateTime.utc(_year, _month)),
              ],
            ],
          ),
        ),
        if (_selectedKey != null) ...[
          const SizedBox(height: 10),
          _DayDetails(
            dayKey: _selectedKey!,
            sessions: _byDay[_selectedKey] ?? const [],
            attacks: widget.showCurrent && widget.attacks != null ? _attacksByDay[_selectedKey] ?? const [] : null,
            types: widget.types,
            hasCurrent: widget.hasCurrent,
            strings: s,
          ),
        ],
      ],
    );
  }

  Widget _header() {
    final s = widget.strings;
    // chevron_left/right mirror automatically under RTL, so "previous"
    // always points toward the start edge.
    return Row(
      children: [
        IconButton(
          icon: const Icon(Icons.chevron_left, color: Colors.white),
          onPressed: _picking ? () => setState(() => _pickerYear--) : () => _shiftMonth(-1),
        ),
        Expanded(
          child: InkWell(
            borderRadius: BorderRadius.circular(10),
            onTap: () => setState(() {
              _picking = !_picking;
              _pickerYear = _year;
            }),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(
                    child: Text(
                      _picking ? '$_pickerYear' : '${s.monthNames[_month - 1]} $_year',
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(_picking ? Icons.arrow_drop_up : Icons.arrow_drop_down, color: Colors.white70),
                ],
              ),
            ),
          ),
        ),
        IconButton(
          icon: const Icon(Icons.chevron_right, color: Colors.white),
          onPressed: _picking ? () => setState(() => _pickerYear++) : () => _shiftMonth(1),
        ),
      ],
    );
  }

  Widget _monthYearPicker() {
    final s = widget.strings;
    final today = toBaghdad(DateTime.now());
    return Column(
      children: [
        GridView.count(
          crossAxisCount: 3,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          childAspectRatio: 2.4,
          mainAxisSpacing: 6,
          crossAxisSpacing: 6,
          children: [
            for (var m = 1; m <= 12; m++)
              _PickerCell(
                label: s.monthNames[m - 1],
                isCurrent: _pickerYear == _year && m == _month,
                hasSessions: _byDay.keys.any((k) => k ~/ 100 == _pickerYear * 100 + m),
                onTap: () => _goTo(_pickerYear, m),
              ),
          ],
        ),
        const SizedBox(height: 6),
        TextButton.icon(
          onPressed: () => _goTo(today.year, today.month),
          icon: const Icon(Icons.today_outlined, size: 18),
          label: Text(s.today),
          style: TextButton.styleFrom(foregroundColor: Colors.white70),
        ),
      ],
    );
  }

  Widget _grid() {
    final s = widget.strings;
    final today = toBaghdad(DateTime.now());
    final todayKey = _dayKey(today);
    final daysInMonth = DateTime.utc(_year, _month + 1, 0).day;
    // DateTime.weekday: Mon=1..Sun=7. Columns start on Saturday.
    final leading = (DateTime.utc(_year, _month, 1).weekday + 1) % 7;
    final cellCount = ((leading + daysInMonth + 6) ~/ 7) * 7;

    final rows = <Widget>[
      Row(
        children: [
          for (final name in s.weekdayNames)
            Expanded(
              child: Center(
                child: Text(
                  name,
                  maxLines: 1,
                  overflow: TextOverflow.clip,
                  style: const TextStyle(color: Colors.white54, fontSize: 11, fontWeight: FontWeight.w600),
                ),
              ),
            ),
        ],
      ),
      const SizedBox(height: 6),
    ];

    for (var start = 0; start < cellCount; start += 7) {
      rows.add(Row(
        children: [
          for (var i = start; i < start + 7; i++)
            Expanded(child: _cell(i - leading + 1, daysInMonth, todayKey)),
        ],
      ));
    }
    return Column(children: rows);
  }

  static const int _countsPerRow = 3;

  /// A day of the visible month has more types than fit in one row; all its
  /// cells are then taller, so that the day numbers still line up.
  bool get _hasTwoCountRows => _attacksByDay.entries.any((e) =>
      e.key ~/ 100 == _year * 100 + _month && widget.types!.dayCounts(e.value).length > _countsPerRow);

  Widget _cell(int day, int daysInMonth, int todayKey) {
    final cellHeight = !widget.showCurrent ? 36.0 : (_hasTwoCountRows ? 88.0 : 68.0);
    if (day < 1 || day > daysInMonth) return SizedBox(height: cellHeight + 4);
    final key = _year * 10000 + _month * 100 + day;
    final daySessions = _byDay[key];
    final count = daySessions?.length ?? 0;
    final hasSession = count > 0;
    final dayAttacks = _attacksByDay[key] ?? const <AttackEventModel>[];
    final isSelected = key == _selectedKey;
    final isToday = key == todayKey;
    // The outline has to show on the pale session fill as well
    final ink = hasSession ? onSessionColor : Colors.white;
    final dayText = Text(
      '$day',
      style: TextStyle(
        color: hasSession ? onSessionColor : Colors.white70,
        fontWeight: hasSession || isToday ? FontWeight.w700 : FontWeight.normal,
        fontSize: 13,
      ),
    );

    return Padding(
      padding: const EdgeInsets.all(2),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: hasSession || dayAttacks.isNotEmpty
            ? () => setState(() => _selectedKey = isSelected ? null : key)
            : null,
        child: Container(
          height: cellHeight,
          decoration: BoxDecoration(
            color: hasSession ? sessionColor : null,
            borderRadius: BorderRadius.circular(10),
            border: isSelected
                ? Border.all(color: ink, width: 2)
                : isToday
                    ? Border.all(color: ink.withValues(alpha: 0.54))
                    : null,
          ),
          child: Stack(
            alignment: Alignment.center,
            children: [
              if (widget.showCurrent)
                _staffCellContent(
                  dayText,
                  attacks: dayAttacks,
                  // Latest session of the day
                  current: hasSession ? daySessions!.last.stimulationCurrentLabel : null,
                )
              else
                dayText,
              // Backend allows one session per day; if older data has more,
              // flag the count instead of hiding it.
              if (count > 1)
                PositionedDirectional(
                  // Staff cells: beside the day number, clear of the attack count
                  top: !widget.showCurrent ? 1 : (_hasTwoCountRows ? 47 : 27),
                  end: 3,
                  child: Text('$count', style: const TextStyle(color: onSessionColor, fontSize: 9, fontWeight: FontWeight.w700)),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// Three fixed lines, so day numbers line up across a row: attack counts
  /// per type (blank when there are none), day number, current ([current]
  /// null = no session), smaller than the attack counts.
  /// Each line shrinks to fit the ~40 px cell of a narrow phone.
  Widget _staffCellContent(
    Widget dayText, {
    required List<AttackEventModel> attacks,
    required String? current,
  }) {
    const currentStyle = TextStyle(color: onSessionColor, fontSize: 10, fontWeight: FontWeight.w600, height: 1.2);
    final counts = widget.types!.dayCounts(attacks);
    Widget line(Widget? child, {int flex = 1}) => Expanded(
          flex: flex,
          child: Center(
            child: child == null ? null : FittedBox(fit: BoxFit.scaleDown, child: child),
          ),
        );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 1, vertical: 3),
      child: Column(
        children: [
          line(
            counts.isEmpty
                ? null
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Three to a row: more in one row would be too small to read
                      for (var r = 0; r < counts.length; r += _countsPerRow)
                        Padding(
                          padding: EdgeInsets.only(top: r > 0 ? 1.5 : 0),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              for (final (i, (type, count)) in counts.skip(r).take(_countsPerRow).indexed) ...[
                                if (i > 0) const SizedBox(width: 1.5),
                                AttackTypeBadge(type, '$count', compact: counts.length > 1, onLight: current != null),
                              ],
                            ],
                          ),
                        ),
                    ],
                  ),
            flex: _hasTwoCountRows ? 2 : 1,
          ),
          line(dayText),
          line(current == null
              ? null
              : Text(current, maxLines: 1, textDirection: TextDirection.ltr, style: currentStyle)),
        ],
      ),
    );
  }

  Widget _legend() {
    final s = widget.strings;
    Widget swatch(Color? fill, {bool outlined = false}) => Container(
          width: 14,
          height: 14,
          decoration: BoxDecoration(
            color: fill,
            borderRadius: BorderRadius.circular(4),
            border: outlined ? Border.all(color: Colors.white38) : null,
          ),
        );
    const legendText = TextStyle(color: Colors.white70, fontSize: 12);

    return Wrap(
      spacing: 14,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Row(mainAxisSize: MainAxisSize.min, children: [
          swatch(sessionColor),
          const SizedBox(width: 6),
          Text(s.legendSession, style: legendText),
        ]),
        Row(mainAxisSize: MainAxisSize.min, children: [
          swatch(null, outlined: true),
          const SizedBox(width: 6),
          Text(s.legendNoSession, style: legendText),
        ]),
        if (widget.showCurrent)
          for (final t in widget.types!.legendFor(widget.attacks ?? const []))
            Row(mainAxisSize: MainAxisSize.min, children: [
              SizedBox(width: 16, child: AttackTypeBadge(t, '')),
              const SizedBox(width: 6),
              Flexible(child: Text(t.label, style: legendText)),
            ]),
        if (widget.showCurrent)
          Row(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.electric_bolt_outlined, size: 14, color: Colors.white70),
            const SizedBox(width: 6),
            // Flexible: wraps on narrow phones / large fonts instead of overflowing
            Flexible(child: Text(s.legendCurrent, style: legendText)),
          ]),
        if (!_picking)
          Text(
            s.sessionsInMonth(_sessionsInVisibleMonth),
            style: const TextStyle(color: sessionColor, fontSize: 12, fontWeight: FontWeight.w700),
          ),
      ],
    );
  }
}

class _PickerCell extends StatelessWidget {
  const _PickerCell({
    required this.label,
    required this.isCurrent,
    required this.hasSessions,
    required this.onTap,
  });

  final String label;
  final bool isCurrent;
  final bool hasSessions;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Container(
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: isCurrent ? Colors.white.withValues(alpha: 0.18) : Colors.white.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: hasSessions ? sessionColor.withValues(alpha: 0.7) : Colors.white12),
        ),
        child: Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: Colors.white,
            fontSize: 12.5,
            fontWeight: isCurrent ? FontWeight.w700 : FontWeight.normal,
          ),
        ),
      ),
    );
  }
}

/// Details for the session(s) on the selected day: date, time, stimulation
/// current ("—" for old sessions) and duration (only when recorded). For
/// staff also the day's attacks: count, then type, time and duration of each.
class _DayDetails extends StatelessWidget {
  const _DayDetails({
    required this.dayKey,
    required this.sessions,
    required this.attacks,
    required this.types,
    required this.hasCurrent,
    required this.strings,
  });

  final int dayKey;
  final List<SessionModel> sessions;

  /// Null = not shown (patient calendar, or attacks not loaded)
  final List<AttackEventModel>? attacks;
  final AttackTypes? types;
  final bool hasCurrent;
  final SessionCalendarStrings strings;

  static String _dateTime(DateTime d) {
    final t = toBaghdad(d);
    return '${t.year}/${_two(t.month)}/${_two(t.day)} ${_two(t.hour)}:${_two(t.minute)}';
  }

  /// "~08:30 · 2 h 20 min" ("~" = the patient marked the time as approximate)
  String _attackLine(AttackEventModel a) {
    final t = toBaghdad(a.occurredAt);
    return '${a.timeIsApproximate ? '~' : ''}${_two(t.hour)}:${_two(t.minute)}'
        ' · ${strings.attackDuration(a.durationSeconds)}';
  }

  Widget _attack(AttackEventModel a, TextStyle style) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: types!.hasTypes
            ? AttackTypeRow(
                types!.of(a),
                style: style.copyWith(color: Colors.white),
                subtitle: Text(_attackLine(a), style: style),
              )
            : Text(_attackLine(a), style: style),
      );

  @override
  Widget build(BuildContext context) {
    final dateLabel = '${dayKey ~/ 10000}/${_two(dayKey ~/ 100 % 100)}/${_two(dayKey % 100)}';
    const hint = TextStyle(color: Colors.white60, fontSize: 12.5);

    return GlassContainer(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                sessions.isEmpty ? Icons.event_busy : Icons.event_available,
                color: sessions.isEmpty ? Colors.white60 : sessionColor,
                size: 18,
              ),
              const SizedBox(width: 8),
              Text(dateLabel, style: AppText.tileTitle),
            ],
          ),
          if (sessions.isEmpty) ...[
            const SizedBox(height: 8),
            Text(strings.noSessionOnDay, style: hint),
          ],
          for (final session in sessions) ...[
            const SizedBox(height: 8),
            Builder(builder: (_) {
              final t = toBaghdad(session.sessionDate);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Yesterday's session recorded today has no known time of day
                  if (session.loggedLate)
                    Text(strings.loggedLate(_dateTime(session.createdAt)), style: hint.copyWith(color: AppAccent.caseC))
                  else
                    Text('${strings.timeLabel}: ${_two(t.hour)}:${_two(t.minute)}', style: hint),
                  if (hasCurrent)
                    Text(
                      '${strings.currentLabel}: ${session.stimulationCurrentWithUnit}',
                      style: hint,
                    ),
                  if (session.durationMinutes != null)
                    Text(strings.durationLabel(session.durationMinutes!), style: hint),
                ],
              );
            }),
          ],
          if (attacks != null) ...[
            const SizedBox(height: 8),
            Text(
              strings.attacksOnDay(attacks!.length),
              style: attacks!.isEmpty
                  ? hint
                  : hint.copyWith(color: Colors.white, fontWeight: FontWeight.w700),
            ),
            for (final attack in attacks!) _attack(attack, hint),
          ],
        ],
      ),
    );
  }
}
