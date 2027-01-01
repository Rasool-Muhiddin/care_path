import 'package:flutter/material.dart';

import '../attacks/fir.dart';

/// Below the calendar of the doctor and the engineer: the Frequency
/// Improvement Rate of the month shown. A tap opens what it comes from.
class FirPanel extends StatefulWidget {
  const FirPanel(this.fir, {super.key});

  /// Null: the case does not cover this month
  final MonthFir? fir;

  /// Of a negative rate (more attacks than before treatment)
  static const Color warningColor = Color(0xFFFF9F5A);
  static const String notSet = 'Before-treatment attack count not set';

  @override
  State<FirPanel> createState() => _FirPanelState();
}

class _FirPanelState extends State<FirPanel> {
  bool _open = false;

  static String _number(double v) => v == v.roundToDouble() ? '${v.round()}' : v.toStringAsFixed(1);

  @override
  Widget build(BuildContext context) {
    const small = TextStyle(color: Colors.white60, fontSize: 12, height: 1.35);
    const detail = TextStyle(color: Colors.white, fontSize: 12.5, height: 1.45);
    final fir = widget.fir;
    final value = fir?.value;
    final note = fir == null
        ? 'This month is outside the treatment period'
        : value == null
            ? (fir.tooEarly
                ? 'Not enough data yet (shown from ${MonthFir.minDays} days of the month)'
                : FirPanel.notSet)
            : '(before − this month) ÷ before. Tap for details';

    return Material(
      color: Colors.white.withValues(alpha: 0.06),
      borderRadius: BorderRadius.circular(10),
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: value == null ? null : () => setState(() => _open = !_open),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      'Frequency Improvement Rate (FIR)',
                      style: TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w600),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        fir?.percent ?? '—',
                        style: TextStyle(
                          color: (value ?? 0) < 0 ? FirPanel.warningColor : Colors.white,
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      if (value != null && fir!.partial) Text(fir.soFar ? 'so far' : 'partial month', style: small),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Text(note, style: small),
              if (_open && value != null) ...[
                const SizedBox(height: 6),
                Text('Before treatment: ${fir!.before} attacks / month', style: detail),
                Text(
                  fir.partial
                      ? 'This month${fir.soFar ? ' so far' : ''}: ${fir.attacks} in ${fir.days} '
                          '${fir.days == 1 ? 'day' : 'days'} = ${_number(fir.after)} per 30 days'
                      : 'This month: ${fir.attacks}',
                  style: detail,
                ),
                const Text('FIR = (before − this month) ÷ before × 100', style: detail),
                Text(
                  '(${fir.before} − ${_number(fir.after)}) ÷ ${fir.before} × 100 = ${fir.percent}',
                  style: detail,
                ),
                if (value < 0)
                  Text('Negative: more attacks than before treatment', style: detail.copyWith(color: FirPanel.warningColor)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
