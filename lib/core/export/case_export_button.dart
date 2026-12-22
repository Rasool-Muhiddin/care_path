import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth/auth_state.dart';
import 'case_export_repository.dart';
import 'file_saver.dart' as saver;

typedef SaveExportedFile = Future<void> Function(Uint8List bytes, String filename, String mimeType, {Rect? origin});

/// Repository used by [CaseExportButton]; overridden in tests.
final caseExportRepositoryProvider = Provider<CaseExportRepository>(
  (ref) => caseExportRepositoryFor(ref.read(apiClientProvider)),
);

/// Saves the file (share sheet / browser download); overridden in tests.
final saveExportedFileProvider = Provider<SaveExportedFile>((ref) => saver.saveExportedFile);

enum _Range { all, custom }

/// The export menu ("Export to Excel" / "Export PDF") in the AppBar of the
/// doctor's and engineer's case screens (patients never see it; the server
/// enforces it too). For each format: whole history, or a date range. One
/// icon for both: a second one would cut off the screen title on a 360 px
/// phone. Shows a spinner while the file downloads and a clear message when
/// it fails.
class CaseExportButton extends ConsumerStatefulWidget {
  const CaseExportButton({super.key, required this.caseId, this.caseCreatedAt});

  final int caseId;

  /// First day offered in the date range picker
  final DateTime? caseCreatedAt;

  @override
  ConsumerState<CaseExportButton> createState() => _CaseExportButtonState();
}

class _CaseExportButtonState extends ConsumerState<CaseExportButton> {
  bool _busy = false;

  Future<void> _export(ExportFormat format, _Range range) async {
    DateTime? from;
    DateTime? to;
    if (range == _Range.custom) {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final created = widget.caseCreatedAt?.toLocal();
      var first = created != null ? DateTime(created.year, created.month, created.day) : DateTime(2020);
      if (first.isAfter(today)) first = today;
      final picked = await showDateRangePicker(
        context: context,
        firstDate: first,
        lastDate: today,
        initialDateRange: DateTimeRange(
          start: today.subtract(const Duration(days: 29)).isBefore(first)
              ? first
              : today.subtract(const Duration(days: 29)),
          end: today,
        ),
        helpText: 'Export period',
        saveText: 'Export',
      );
      if (picked == null || !mounted) return;
      from = picked.start;
      to = picked.end;
    }

    final box = context.findRenderObject() as RenderBox?;
    final origin = box != null && box.hasSize ? box.localToGlobal(Offset.zero) & box.size : null;
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      final file = await ref
          .read(caseExportRepositoryProvider)
          .download(widget.caseId, format, from: from, to: to);
      await ref.read(saveExportedFileProvider)(
        file.bytes,
        file.filename,
        format.mimeType,
        origin: origin,
      );
      if (kIsWeb) {
        messenger.showSnackBar(SnackBar(content: Text('Downloading ${file.filename}')));
      }
    } on ExportException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message), backgroundColor: Colors.red.shade700));
    } catch (_) {
      messenger.showSnackBar(SnackBar(
        content: Text('Could not save the ${format.label} file. Please try again.'),
        backgroundColor: Colors.red.shade700,
      ));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_busy) {
      return const Padding(
        padding: EdgeInsets.symmetric(horizontal: 14),
        child: Center(
          child: SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white),
          ),
        ),
      );
    }
    return PopupMenuButton<(ExportFormat, _Range)>(
      tooltip: 'Export (Excel, PDF)',
      icon: const Icon(Icons.file_download_outlined, color: Colors.white),
      onSelected: (choice) => _export(choice.$1, choice.$2),
      itemBuilder: (_) => [
        for (final (format, title, icon) in const [
          (ExportFormat.excel, 'Export to Excel', Icons.table_view_outlined),
          (ExportFormat.pdf, 'Export PDF', Icons.picture_as_pdf_outlined),
        ]) ...[
          if (format != ExportFormat.excel) const PopupMenuDivider(),
          for (final (range, label) in const [(_Range.all, 'all time'), (_Range.custom, 'date range…')])
            PopupMenuItem(
              value: (format, range),
              child: ListTile(
                leading: Icon(icon),
                title: Text('$title ($label)'),
                contentPadding: EdgeInsets.zero,
              ),
            ),
        ],
      ],
    );
  }
}
