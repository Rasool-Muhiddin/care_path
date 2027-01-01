import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../core/auth/auth_state.dart';
import '../../core/network/api_client.dart';
import '../../core/network/api_endpoints.dart';
import 'models/pnp_details.dart';

class PnpRepository {
  PnpRepository(this._client);
  final ApiClient _client;

  Future<List<SymptomCheckIn>> fetchCheckIns(int caseId) async {
    try {
      final items = await _client.getAllPages(ApiEndpoints.pnpCheckIns, queryParameters: {'case': caseId});
      return items.map(SymptomCheckIn.fromJson).toList();
    } on DioException catch (e) {
      throw _client.mapError(e);
    }
  }

  Future<void> saveCheckIn(int sessionId, Map<PnpSymptom, int> ratings) async {
    try {
      await _client.raw.post(
        ApiEndpoints.pnpCheckIns,
        data: {'session': sessionId, 'ratings': severitiesToJson(ratings)},
      );
    } on DioException catch (e) {
      throw _client.mapError(e);
    }
  }
}

final pnpRepositoryProvider = Provider<PnpRepository>((ref) => PnpRepository(ref.read(apiClientProvider)));

/// The symptom check-ins of one case, for the patient, doctor and engineer
final symptomCheckInsProvider = FutureProvider.autoDispose.family<List<SymptomCheckIn>, int>((ref, caseId) async {
  ref.watch(authStateProvider);
  return ref.read(pnpRepositoryProvider).fetchCheckIns(caseId);
});

/// When the running session started. Kept on the phone: the patient may close
/// the app during the session.
class SessionTimerStore {
  const SessionTimerStore();
  static const _storage = FlutterSecureStorage();
  static String _key(int caseId) => 'axon_pnp_session_started_$caseId';

  Future<DateTime?> read(int caseId) async {
    try {
      return DateTime.tryParse(await _storage.read(key: _key(caseId)) ?? '');
    } catch (_) {
      return null;
    }
  }

  /// A failure is not reported: the timer then runs as long as the app is open
  Future<void> write(int caseId, DateTime? startedAt) async {
    try {
      await _storage.write(key: _key(caseId), value: startedAt?.toUtc().toIso8601String());
    } catch (_) {}
  }
}

final sessionTimerStoreProvider = Provider<SessionTimerStore>((ref) => const SessionTimerStore());
