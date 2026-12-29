import 'package:axon/core/attacks/attack_repository.dart';
import 'package:axon/core/auth/auth_state.dart';
import 'package:axon/core/auth/user_model.dart';
import 'package:axon/core/network/api_client.dart';
import 'package:axon/core/permissions/user_role.dart';
import 'package:axon/features/chat/data/chat_message_model.dart';
import 'package:axon/features/chat/data/chat_repository.dart';
import 'package:axon/features/chat/data/engineer_conversation_model.dart';
import 'package:axon/features/chat/logic/chat_notifier.dart';
import 'package:axon/features/chat/presentation/chat_screen.dart';
import 'package:axon/features/doctor/models/case_model.dart';
import 'package:axon/features/engineer/engineer_providers.dart';
import 'package:axon/features/engineer/screens/engineer_patient_details_screen.dart';
import 'package:axon/features/engineer/screens/messages_tab.dart';
import 'package:axon/features/visits/visit_repository.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

class _FakeAuth extends AuthNotifier {
  @override
  AuthStatus build() => const AuthAuthenticated(
        UserModel(id: 1, username: 'eng', email: '', role: UserRole.engineer),
      );
}

/// The inbox lists case 7 once a message was sent to it, like the server.
class _FakeChat extends ChatRepository {
  _FakeChat({this.canReply = true}) : super(ApiClient(onSessionExpired: () {}));
  final bool canReply;
  final sent = <(int, InquiryType, String)>[];

  @override
  Future<List<LinkedPatientModel>> getLinkedPatients() async => const [
        LinkedPatientModel(caseId: 7, patientName: 'Sara Ali', clinicName: 'Baghdad Clinic', deviceSerial: 'SN-42'),
        LinkedPatientModel(caseId: 8, patientName: 'علي حسن', clinicName: 'Basra Clinic', deviceSerial: 'SN-77'),
      ];

  @override
  Future<InboxPage> getEngineerInbox({required int page, required bool mine}) async => InboxPage([
        for (final (caseId, _, text) in sent)
          EngineerConversationModel(
            caseId: caseId,
            patientName: 'Sara Ali',
            caseStatus: CaseStatus.inTreatment,
            lastMessageText: text,
            unreadCount: 0,
            canReply: true,
          ),
      ], false);

  @override
  Future<ReplyRights> getReplyRights(int caseId) async => ReplyRights(canReply: canReply);

  @override
  Future<ChatPage> getMessages(int caseId, InquiryType inquiryType, {int? afterId, int? beforeId, String? editedSince}) async =>
      const ChatPage([], CaseStatus.inTreatment);

  @override
  Future<ChatMessageModel> sendMessage(int caseId, InquiryType inquiryType, String text) async {
    sent.add((caseId, inquiryType, text));
    return ChatMessageModel.fromJson({
      'id': sent.length,
      'case': caseId,
      'sender': 1,
      'sender_name': 'eng',
      'inquiry_type': inquiryType.apiValue,
      'kind': 'text',
      'text': text,
      'created_at': '2026-12-19T10:00:00Z',
      'is_read': false,
      'is_mine': true,
    });
  }
}

CaseModel _case({String status = 'in_treatment'}) => CaseModel.fromJson({
      'id': 7,
      'patient': 1,
      'patient_name': 'Sara Ali',
      'diagnosis_type': 'migraine',
      'status': status,
      'created_at': '2026-01-01T10:00:00Z',
      'updated_at': '2026-01-01T10:00:00Z',
    });

Future<void> _pump(WidgetTester tester, Widget home, _FakeChat chat) async {
  tester.view.physicalSize = const Size(800, 1600);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final router = GoRouter(initialLocation: '/engineer', routes: [
    GoRoute(path: '/engineer', builder: (_, __) => home, routes: [
      GoRoute(
        path: 'chat/:caseId',
        builder: (_, state) => ChatScreen(caseId: int.parse(state.pathParameters['caseId']!)),
      ),
    ]),
  ]);
  addTearDown(router.dispose);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      authStateProvider.overrideWith(_FakeAuth.new),
      chatRepositoryProvider.overrideWithValue(chat),
      unreadByCaseProvider.overrideWith((ref) => Stream.value({})),
      engineerCaseSessionsProvider.overrideWith((ref, id) async => []),
      caseAttacksProvider.overrideWith((ref, id) async => []),
      caseVisitsProvider.overrideWith((ref, query) async => const VisitPage(0, [])),
    ],
    child: MaterialApp.router(routerConfig: router),
  ));
  await tester.pumpAndSettle();
}

Future<void> _sendHello(WidgetTester tester) async {
  expect(find.byType(ChatScreen), findsOneWidget);
  await tester.enterText(find.byType(TextField), 'Hello');
  await tester.pump();
  await tester.tap(find.byIcon(Icons.send));
  await tester.pumpAndSettle();
}

void main() {
  test('linked patient search: name, clinic and device, any word order', () {
    const p = LinkedPatientModel(caseId: 1, patientName: 'Sara Ali', clinicName: 'Baghdad', deviceSerial: 'SN-42');
    for (final query in ['', 'sara', 'ALI sara', 'baghdad', 'sn-42 ali']) {
      expect(p.matches(query), isTrue, reason: query);
    }
    expect(p.matches('sara basra'), isFalse);
  });

  testWidgets('New message: search, choose, write; the conversation is then in the inbox', (tester) async {
    final chat = _FakeChat();
    await _pump(tester, const MessagesTab(), chat);
    await tester.tap(find.text('New message'));
    await tester.pumpAndSettle();
    expect(find.text('Sara Ali'), findsOneWidget);
    expect(find.textContaining('Baghdad Clinic\nSN-42'), findsOneWidget);
    expect(find.text('علي حسن'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'nobody');
    await tester.pumpAndSettle();
    expect(find.text('No patient found'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'sn-42');
    await tester.pumpAndSettle();
    expect(find.text('علي حسن'), findsNothing);

    await tester.tap(find.text('Sara Ali'));
    await tester.pumpAndSettle();
    await _sendHello(tester);
    expect(chat.sent, [(7, InquiryType.technical, 'Hello')]);

    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(find.byType(ChatScreen), findsNothing);
    expect(find.text('Sara Ali'), findsOneWidget);
    expect(find.text('Hello'), findsOneWidget);
  });

  testWidgets('patient details: Message patient opens the technical chat', (tester) async {
    final chat = _FakeChat();
    await _pump(tester, EngineerPatientDetailsScreen(caseModel: _case()), chat);
    await tester.tap(find.byTooltip('Message patient'));
    await tester.pumpAndSettle();
    await _sendHello(tester);
    expect(chat.sent, [(7, InquiryType.technical, 'Hello')]);
    await tester.pumpWidget(const SizedBox()); // stops the chat polling
  });

  testWidgets('patient details: no Message patient without the right to write, or on a closed case', (tester) async {
    await _pump(tester, EngineerPatientDetailsScreen(caseModel: _case()), _FakeChat(canReply: false));
    expect(find.byTooltip('Message patient'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await _pump(tester, EngineerPatientDetailsScreen(caseModel: _case(status: 'closed')), _FakeChat());
    expect(find.byTooltip('Message patient'), findsNothing);
  });
}
