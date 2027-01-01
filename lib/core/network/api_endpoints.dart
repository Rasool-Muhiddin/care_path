/// عدّل [baseUrl]  
class ApiEndpoints {
  ApiEndpoints._();

  // يمكن تجاوزه وقت البناء: --dart-define=API_BASE_URL=https://... (بدون /api)
  // — بدونه (كما في بناء أندرويد الحالي) يُستخدم خادم الإنتاج.
  static const String baseUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'https://axon.tera-software1.com',
  );
  static const String api = '$baseUrl/api';

  // accounts
  static const String register = '$api/auth/register/';
  static const String login = '$api/auth/login/';
  static const String refresh = '$api/auth/refresh/';
  static const String logout = '$api/auth/logout/';
  static const String me = '$api/auth/me/';
  static const String deleteAccount = '$api/auth/delete-account/';
  static const String patients = '$api/patients/';
  static const String doctors = '$api/doctors/';
  static const String engineers = '$api/engineers/';

  // devices
  static const String clinics = '$api/clinics/';
  static const String deviceTypes = '$api/device-types/';
  static const String devices = '$api/devices/';

  // cases
  static const String cases = '$api/cases/';
  static const String attackEvents = '$api/attack-events/';
  static const String attackLogConfirmations = '$api/attack-log-confirmations/';
  /// Clinic visits (doctor: own cases, engineer: read-only, patient: none)
  static const String caseVisits = '$api/case-visits/';
  /// Export of one case, "xlsx" or "pdf" (doctor: own cases, engineer: all)
  static String caseExport(int caseId, String extension) => '$api/cases/$caseId/export.$extension';

  // treatments
  static const String sessions = '$api/sessions/';
  /// Patient: whether to ask about yesterday's session, and the answer "no"
  static const String yesterdaySession = '$api/sessions/yesterday/';

  /// Symptom ratings after the sessions of peripheral neuropathy cases
  static const String pnpCheckIns = '$api/pnp/check-ins/';

  // app updates
  static const String appVersionLatest = '$api/app-version/latest/';

  // notifications
  static const String fcmToken = '$api/fcm-token/';

    // chat
  static String caseMessages(int caseId) => '$api/chat/cases/$caseId/messages/';
  static String chatMessage(int id) => '$api/chat/messages/$id/';
  static const String chatUnreadCount = '$api/chat/unread-count/';
  static String caseReplyRights(int caseId) => '$api/chat/cases/$caseId/reply-rights/';
  static const String engineerInbox = '$api/chat/engineer/inbox/';
  /// Patients the engineer can start a conversation with
  static const String engineerLinkedPatients = '$api/chat/engineer/patients/';

  // Doctors & engineers discussion room
  static const String roomMessages = '$api/chat/room/messages/';
  static String roomMessage(int id) => '$api/chat/room/messages/$id/';
  static const String roomUnreadCount = '$api/chat/room/unread-count/';
}