import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth/auth_state.dart';
import 'case_export_repository.dart';
import 'file_saver.dart' as saver;

typedef SaveExportedFile = Future<void> Function(Uint8List bytes, String filename, String mimeType, {Rect? origin});

/// Repository used by [ExportExcelButton]; overridden in tests.
final caseExportRepositoryProvider = Provider<CaseExportRepository>(
  (ref) => caseExportRepositoryFor(ref.read(apiClientProvider)),
);

/// Saves the file (share sheet / browser download); overridden in tests.
final saveExportedFileProvider = Provider<SaveExportedFile>((ref) => saver.saveExportedFile);

enum _Range { all, custom }

/// "Export to Excel" in the AppBar of the doctor's and engineer's case
/// screens (patients never see it; the server enforces it too). Menu: whole
/// history, or a date range. Shows a spinner while the workbook downloads
/// and a clear message when it fails.
class ExportExcelButton extends ConsumerStatefulWidget {
  const ExportExcelButton({super.key, required this.caseId, this.caseCreatedAt});

  final int caseId;

  /// First day offered in the date range picker
  final DateTime? caseCreatedAt;

  @override
  ConsumerState<ExportExcelButton> createState() => _ExportExcelButtonState();
}

class _ExportExcelButtonState extends ConsumerState<ExportExcelButton> {
  bool _busy = false;

  Future<void> _export(_Range range) async {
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
      final file = await ref.read(caseExportRepositoryProvider).download(widget.caseId, from: from, to: to);
      await ref.read(saveExportedFileProvider)(
        file.bytes,
        file.filename,
        CaseExportRepository.xlsxMimeType,
        origin: origin,
      );
      if (kIsWeb) {
        messenger.showSnackBar(SnackBar(content: Text('Downloading ${file.filename}')));
      }
    } on ExportException catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message), backgroundColor: Colors.red.shade700));
    } catch (_) {
      messenger.showSnackBar(SnackBar(
        content: const Text('Could not save the Excel file. Please try again.'),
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
    return PopupMenuButton<_Range>(
      tooltip: 'Export to Excel',
      icon: const Icon(Icons.file_download_outlined, color: Colors.white),
      onSelected: _export,
      itemBuilder: (_) => const [
        PopupMenuItem(
          value: _Range.all,
          child: ListTile(
            leading: Icon(Icons.table_view_outlined),
            title: Text('Export to Excel (all time)'),
            contentPadding: EdgeInsets.zero,
          ),
        ),
        PopupMenuItem(
          value: _Range.custom,
          child: ListTile(
            leading: Icon(Icons.date_range_outlined),
            title: Text('Export a date range…'),
            contentPadding: EdgeInsets.zero,
          ),
        ),
      ],
    );
  }
}
