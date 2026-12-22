import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../network/api_client.dart';
import '../network/api_endpoints.dart';

/// The files a case can be exported as.
enum ExportFormat {
  /// An .xlsx is a zip: "PK"
  excel('xlsx', 'Excel', 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet', [0x50, 0x4B]),

  /// "%PDF"
  pdf('pdf', 'PDF', 'application/pdf', [0x25, 0x50, 0x44, 0x46]);

  const ExportFormat(this.extension, this.label, this.mimeType, this._signature);
  final String extension;
  final String label;
  final String mimeType;
  final List<int> _signature;

  /// False for anything else, e.g. an HTML error page from a proxy.
  bool matches(List<int> bytes) {
    if (bytes.length <= _signature.length) return false;
    for (var i = 0; i < _signature.length; i++) {
      if (bytes[i] != _signature[i]) return false;
    }
    return true;
  }
}

/// The downloaded file and the name to save it under.
class ExportedFile {
  const ExportedFile(this.bytes, this.filename);
  final Uint8List bytes;
  final String filename;
}

/// Downloads a case's Excel workbook or PDF report (GET
/// /api/cases/<id>/export.xlsx | export.pdf, cases/export.py and
/// cases/pdf_export.py on the server). The server decides who may export:
/// doctor for own cases, engineer for every case; patients get 403.
class CaseExportRepository {
  CaseExportRepository(this._dio);

  final Dio _dio;

  /// Building a long history can take a few seconds on the server.
  static const timeout = Duration(seconds: 90);

  /// [from] / [to]: inclusive calendar days; both null = all time.
  Future<ExportedFile> download(int caseId, ExportFormat format, {DateTime? from, DateTime? to}) async {
    try {
      final response = await _dio.get<List<int>>(
        ApiEndpoints.caseExport(caseId, format.extension),
        queryParameters: {
          if (from != null) 'from': isoDay(from),
          if (to != null) 'to': isoDay(to),
        },
        options: Options(
          responseType: ResponseType.bytes,
          receiveTimeout: timeout,
          headers: {'Accept': '${format.mimeType}, application/json'},
        ),
      );
      final bytes = Uint8List.fromList(response.data ?? const []);
      if (!format.matches(bytes)) {
        throw ExportException('The server did not return a valid ${format.label} file. Please try again.');
      }
      final name =
          filenameFrom(response.headers.value('content-disposition'), format) ?? fallbackName(caseId, format);
      return ExportedFile(bytes, name);
    } on DioException catch (e) {
      throw ExportException(messageFor(e));
    }
  }

  static String isoDay(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  static String fallbackName(int caseId, ExportFormat format) =>
      'axon_case${caseId}_${isoDay(DateTime.now())}.${format.extension}';

  /// filename="axon_x_2026-12-17.xlsx" from Content-Disposition; ASCII
  /// letters, digits, ".", "_" and "-" only (it becomes a file path).
  static String? filenameFrom(String? header, ExportFormat format) {
    if (header == null) return null;
    final match = RegExp(r'filename="?([^";]+)"?').firstMatch(header);
    final name = match?.group(1)?.trim();
    if (name == null || !RegExp(r'^[A-Za-z0-9._-]+$').hasMatch(name) || !name.endsWith('.${format.extension}')) return null;
    return name;
  }

  /// A clear English message (the export screens are English) for a failed
  /// download. The error body arrives as bytes because of [ResponseType.bytes].
  static String messageFor(DioException e) {
    switch (e.type) {
      case DioExceptionType.connectionTimeout:
      case DioExceptionType.receiveTimeout:
      case DioExceptionType.sendTimeout:
        return 'The export took too long. Check your connection and try again.';
      case DioExceptionType.connectionError:
        return 'Could not reach the server. Check your internet connection.';
      default:
        break;
    }
    final status = e.response?.statusCode;
    String? detail;
    final data = e.response?.data;
    if (data is List<int> && data.isNotEmpty) {
      try {
        final json = jsonDecode(utf8.decode(data));
        if (json is Map && json['detail'] != null) detail = '${json['detail']}';
      } catch (_) {}
    }
    return switch (status) {
      400 => detail ?? 'Invalid export request.',
      401 => 'Your session has expired. Please sign in again.',
      403 => 'You do not have permission to export this case.',
      404 => 'This case was not found or is not one of your cases.',
      _ => 'Export failed${status != null ? ' (error $status)' : ''}. Please try again.',
    };
  }
}

class ExportException implements Exception {
  ExportException(this.message);
  final String message;
  @override
  String toString() => message;
}

/// Uses the app's authenticated Dio (token + refresh interceptor).
CaseExportRepository caseExportRepositoryFor(ApiClient api) => CaseExportRepository(api.raw);
