import 'dart:convert';
import 'dart:typed_data';

import 'package:axon/core/export/case_export_repository.dart';
import 'package:axon/core/export/case_export_button.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// Answers every request with [status] and [body]; records the requests.
class _FakeServer implements HttpClientAdapter {
  _FakeServer(this.status, this.body, {this.headers = const {}});
  final int status;
  final List<int> body;
  final Map<String, List<String>> headers;
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    requests.add(options);
    return ResponseBody.fromBytes(body, status, headers: headers);
  }

  @override
  void close({bool force = false}) {}
}

final _xlsx = [0x50, 0x4B, 0x03, 0x04, 1, 2, 3];
final _disposition = {
  'content-disposition': ['attachment; filename="axon_patient_1_2026-12-17.xlsx"'],
  'content-type': [ExportFormat.excel.mimeType],
};

final _pdf = utf8.encode('%PDF-1.4 test');
const _pdfDisposition = {
  'content-disposition': ['attachment; filename="axon_patient_1_2026-12-22.pdf"'],
};

CaseExportRepository _repo(_FakeServer server) => CaseExportRepository(Dio()..httpClientAdapter = server);

List<int> _json(Object o) => utf8.encode(jsonEncode(o));

void main() {
  group('CaseExportRepository', () {
    test('downloads the workbook with the server file name and date range', () async {
      final server = _FakeServer(200, _xlsx, headers: _disposition);
      final file = await _repo(server).download(7, ExportFormat.excel, from: DateTime(2026, 11, 1), to: DateTime(2026, 11, 30));
      expect(file.filename, 'axon_patient_1_2026-12-17.xlsx');
      expect(file.bytes, _xlsx);
      final uri = server.requests.single.uri;
      expect(uri.path, '/api/cases/7/export.xlsx');
      expect(uri.queryParameters, {'from': '2026-11-01', 'to': '2026-11-30'});
    });

    test('all time sends no dates; unsafe header names fall back', () async {
      final server = _FakeServer(200, _xlsx, headers: {
        'content-disposition': ['attachment; filename="../../evil.sh"'],
      });
      final file = await _repo(server).download(7, ExportFormat.excel);
      expect(server.requests.single.uri.queryParameters, isEmpty);
      expect(file.filename, startsWith('axon_case7_'));
      expect(file.filename, endsWith('.xlsx'));
    });

    test('a non-xlsx body is an error', () async {
      final server = _FakeServer(200, utf8.encode('<html>proxy error</html>'));
      expect(() => _repo(server).download(7, ExportFormat.excel), throwsA(isA<ExportException>()));
    });

    test('PDF: its own endpoint and file name; an Excel body is refused', () async {
      final server = _FakeServer(200, _pdf, headers: _pdfDisposition);
      final file = await _repo(server).download(7, ExportFormat.pdf, from: DateTime(2026, 11, 1));
      expect(file.filename, 'axon_patient_1_2026-12-22.pdf');
      expect(server.requests.single.uri.path, '/api/cases/7/export.pdf');
      expect(server.requests.single.uri.queryParameters, {'from': '2026-11-01'});
      expect(() => _repo(_FakeServer(200, _xlsx)).download(7, ExportFormat.pdf), throwsA(isA<ExportException>()));
    });

    test('clear messages for 400 / 403 / 404 / 500', () async {
      Future<String> messageFor(int status, [List<int>? body]) async {
        try {
          await _repo(_FakeServer(status, body ?? _json({'detail': 'x'}))).download(1, ExportFormat.excel);
        } on ExportException catch (e) {
          return e.message;
        }
        return 'no error';
      }

      expect(await messageFor(400, _json({'detail': 'Invalid date. Use YYYY-MM-DD.'})), 'Invalid date. Use YYYY-MM-DD.');
      expect(await messageFor(403), 'You do not have permission to export this case.');
      expect(await messageFor(404), contains('not found'));
      expect(await messageFor(500), 'Export failed (error 500). Please try again.');
    });
  });

  group('CaseExportButton', () {
    Future<void> pump(WidgetTester tester, CaseExportRepository repo, List<String> saved) async {
      await tester.pumpWidget(ProviderScope(
        overrides: [
          caseExportRepositoryProvider.overrideWithValue(repo),
          saveExportedFileProvider.overrideWithValue(
            (Uint8List bytes, String filename, String mimeType, {Rect? origin}) async => saved.add(filename),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(appBar: AppBar(actions: const [CaseExportButton(caseId: 3)])),
        ),
      ));
    }

    testWidgets('exports all time and saves the file', (tester) async {
      final saved = <String>[];
      await pump(tester, _repo(_FakeServer(200, _xlsx, headers: _disposition)), saved);
      await tester.tap(find.byTooltip('Export (Excel, PDF)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Export to Excel (all time)'));
      await tester.pumpAndSettle();
      expect(saved, ['axon_patient_1_2026-12-17.xlsx']);
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });

    testWidgets('exports the PDF next to Excel', (tester) async {
      final saved = <String>[];
      await pump(tester, _repo(_FakeServer(200, _pdf, headers: _pdfDisposition)), saved);
      await tester.tap(find.byTooltip('Export (Excel, PDF)'));
      await tester.pumpAndSettle();
      expect(find.text('Export PDF (date range…)'), findsOneWidget);
      await tester.tap(find.text('Export PDF (all time)'));
      await tester.pumpAndSettle();
      expect(saved, ['axon_patient_1_2026-12-22.pdf']);
    });

    testWidgets('shows the error message on failure', (tester) async {
      final saved = <String>[];
      await pump(tester, _repo(_FakeServer(403, _json({'detail': 'no'}))), saved);
      await tester.tap(find.byTooltip('Export (Excel, PDF)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Export to Excel (all time)'));
      await tester.pumpAndSettle();
      expect(saved, isEmpty);
      expect(find.text('You do not have permission to export this case.'), findsOneWidget);
    });
  });
}
