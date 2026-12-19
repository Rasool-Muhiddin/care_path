import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/auth/auth_state.dart';
import '../../core/network/api_client.dart';
import '../../core/network/api_endpoints.dart';
import 'case_visit_model.dart';

/// Which visits of a case to load: the latest one (no filter), or those with
/// a number or on a date.
typedef VisitQuery = ({int caseId, int? number, DateTime? date});

VisitQuery latestVisitQuery(int caseId) => (caseId: caseId, number: null, date: null);

/// [visits] (newest first) and how many match the query in total. For the
/// latest visit: that visit only, and the number of visits of the case.
class VisitPage {
  const VisitPage(this.total, this.visits);
  final int total;
  final List<CaseVisitModel> visits;
}

/// Clinic visits: one endpoint for doctor and engineer (the server limits
/// what each role sees and may change; patients have no access).
class VisitRepository {
  VisitRepository(this._client);
  final ApiClient _client;

  Future<VisitPage> fetchVisits(VisitQuery query) async {
    final latestOnly = query.number == null && query.date == null;
    try {
      final response = await _client.raw.get(ApiEndpoints.caseVisits, queryParameters: {
        'case': query.caseId,
        if (query.number != null) 'visit_number': query.number,
        if (query.date != null) 'date': visitDateToApi(query.date!),
        // A number or a day matches a few visits at most: one page is enough
        'page_size': latestOnly ? 1 : ApiClient.maxPageSize,
      });
      final data = response.data as Map<String, dynamic>;
      return VisitPage(
        data['count'] as int,
        (data['results'] as List).cast<Map<String, dynamic>>().map(CaseVisitModel.fromJson).toList(),
      );
    } on DioException catch (e) {
      throw _client.mapError(e);
    }
  }

  Future<CaseVisitModel> createVisit(int caseId, VisitPayload payload) => _save(
        () => _client.raw.post(ApiEndpoints.caseVisits, data: {'case': caseId, ...payload.toJson()}),
      );

  Future<CaseVisitModel> updateVisit(int visitId, VisitPayload payload) => _save(
        () => _client.raw.patch('${ApiEndpoints.caseVisits}$visitId/', data: payload.toJson()),
      );

  Future<CaseVisitModel> _save(Future<Response<dynamic>> Function() request) async {
    try {
      return CaseVisitModel.fromJson((await request()).data as Map<String, dynamic>);
    } on DioException catch (e) {
      throw _client.mapError(e);
    }
  }
}

final visitRepositoryProvider = Provider<VisitRepository>((ref) {
  return VisitRepository(ref.read(apiClientProvider));
});

final caseVisitsProvider = FutureProvider.autoDispose.family<VisitPage, VisitQuery>((ref, query) async {
  return ref.read(visitRepositoryProvider).fetchVisits(query);
});
