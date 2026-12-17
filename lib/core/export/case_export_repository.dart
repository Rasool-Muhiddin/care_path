import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';

import '../network/api_client.dart';
import '../network/api_endpoints.dart';

/// The downloaded workbook and the name to save it under.
class ExportedFile {
  const ExportedFile(this.bytes, this.filename);
  final Uint8List bytes;
  final String filename;
}

/// Downloads a case's Excel workbook (GET /api/cases/<id>/export.xlsx,
/// cases/export.py on the server). The server decides who may export:
/// doctor for own cases, engineer for every case; patients get 403.
class CaseExportRepository {
  CaseExportRepository(this._dio);

  final Dio _dio;

  /// Building a long history can take a few seconds on the server.
  static const timeout = Duration(seconds: 90);

  static const xlsxMimeType = 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';

  /// [from] / [to]: inclusive calendar days; both null = all time.
  Future<ExportedFile> download(int caseId, {DateTime? from, DateTime? to}) async {
    try {
      final response = await _dio.get<List<int>>(
        ApiEndpoints.caseExport(caseId),
        queryParameters: {
          if (from != null) 'from': isoDay(from),
          if (to != null) 'to': isoDay(to),
        },
        options: Options(
          responseType: ResponseType.bytes,
          receiveTimeout: timeout,
          headers: {'Accept': '$xlsxMimeType, application/json'},
        ),
      );
      final bytes = Uint8List.fromList(response.data ?? const []);
      // An .xlsx is a zip: "PK". Anything else (an HTML error page from a
      // proxy, for example) is not a workbook.
      if (bytes.length < 4 || bytes[0] != 0x50 || bytes[1] != 0x4B) {
        throw ExportException('The server did not return an Excel file. Please try again.');
      }
      final name = filenameFrom(response.headers.value('content-disposition')) ?? fallbackName(caseId);
      return ExportedFile(bytes, name);
    } on DioException catch (e) {
      throw ExportException(messageFor(e));
    }
  }

  static String isoDay(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  static String fallbackName(int caseId) => 'axon_case${caseId}_${isoDay(DateTime.now())}.xlsx';

  /// filename="axon_x_2026-12-17.xlsx" from Content-Disposition; ASCII
  /// letters, digits, ".", "_" and "-" only (it becomes a file path).
  static String? filenameFrom(String? header) {
    if (header == null) return null;
    final match = RegExp(r'filename="?([^";]+)"?').firstMatch(header);
    final name = match?.group(1)?.trim();
    if (name == null || !RegExp(r'^[A-Za-z0-9._-]+\.xlsx$').hasMatch(name)) return null;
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
