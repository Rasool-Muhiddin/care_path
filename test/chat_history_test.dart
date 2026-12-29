import 'dart:convert';
import 'dart:typed_data';

import 'package:axon/core/auth/auth_state.dart';
import 'package:axon/core/auth/user_model.dart';
import 'package:axon/core/network/api_client.dart';
import 'package:axon/core/permissions/user_role.dart';
import 'package:axon/features/chat/data/chat_message_model.dart';
import 'package:axon/features/chat/data/chat_repository.dart';
import 'package:axon/features/chat/data/engineer_conversation_model.dart';
import 'package:axon/features/chat/presentation/chat_message_list.dart';
import 'package:axon/features/chat/presentation/chat_screen.dart';
import 'package:axon/features/discussion/data/discussion_message_model.dart';
import 'package:axon/features/discussion/data/discussion_repository.dart';
import 'package:axon/features/discussion/presentation/discussion_room_screen.dart';
import 'package:axon/features/doctor/models/case_model.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeAuth extends AuthNotifier {
  _FakeAuth(this.role);
  final UserRole role;
  @override
  AuthStatus build() => AuthAuthenticated(UserModel(id: 1, username: 'me', email: '', role: role));
}

/// The rows the server would return for these parameters.
List<int> _page(List<int> ids, int? afterId, int? beforeId) {
  if (afterId != null) return ids.where((id) => id > afterId).toList();
  final older = ids.where((id) => beforeId == null || id < beforeId).toList();
  final size = beforeId == null ? ChatRepository.firstPageSize : ChatRepository.olderPageSize;
  return older.length > size ? older.sublist(older.length - size) : older;
}

Map<String, dynamic> _json(int id, {bool mine = false, _Server? server}) => {
      'id': id,
      'case': 5,
      'sender': mine ? 1 : 9,
      'sender_name': 'Other',
      'sender_role': 'doctor',
      'inquiry_type': 'medical',
      'kind': server?.voice.contains(id) ?? false ? 'voice' : 'text',
      'text': server?.edits[id]?.$1 ?? 'm$id',
      'audio_url': '/audio/$id',
      'duration_seconds': 3,
      'edited_at': server?.edits[id]?.$2,
      'created_at': '2026-10-17T10:00:00Z',
      'is_read': true,
      'is_mine': mine,
      'can_delete': true,
    };

/// One conversation behind both repositories.
class _Server {
  _Server(int count) : ids = [for (var i = 1; i <= count; i++) i];
  final List<int> ids;
  final olderRequests = <int>[];
  final mine = <int>{};
  List<int> deleted = [];

  /// Edited messages: the new text and when
  final edits = <int, (String, String)>{};
  final voice = <int>{};
  final since = <String?>[];
  bool failEdit = false;
  CaseStatus status = CaseStatus.inTreatment;

  (List<int>, bool) get(int? afterId, int? beforeId, String? editedSince) {
    if (beforeId != null) olderRequests.add(beforeId);
    if (afterId != null) since.add(editedSince);
    final page = [
      if (afterId != null && editedSince != null) ...edits.keys.where((id) => id <= afterId),
      ..._page(ids, afterId, beforeId),
    ];
    return (page, afterId == null && page.isNotEmpty && ids.first < page.first);
  }

  Map<String, dynamic> edit(int id, String text) {
    if (failEdit) throw ApiException('refused', statusCode: 403);
    edits[id] = (text, '2026-10-17T12:00:0${edits.length}Z');
    return json(id);
  }

  Map<String, dynamic> json(int id) => _json(id, mine: mine.contains(id), server: this);

  int send() {
    ids.add(ids.last + 1);
    mine.add(ids.last);
    return ids.last;
  }
}

class _ChatRepo extends ChatRepository {
  _ChatRepo(this.server) : super(ApiClient(onSessionExpired: () {}));
  final _Server server;

  @override
  Future<ChatPage> getMessages(int caseId, InquiryType inquiryType, {int? afterId, int? beforeId, String? editedSince}) async {
    final (ids, hasOlder) = server.get(afterId, beforeId, editedSince);
    return ChatPage(
      [for (final id in ids) ChatMessageModel.fromJson(server.json(id))],
      server.status,
      hasOlder: hasOlder,
      serverTime: 't',
    );
  }

  @override
  Future<ChatMessageModel> sendMessage(int caseId, InquiryType inquiryType, String text) async =>
      ChatMessageModel.fromJson(_json(server.send(), mine: true));

  @override
  Future<ChatMessageModel> editMessage(int messageId, String text) async =>
      ChatMessageModel.fromJson(server.edit(messageId, text));

  @override
  Future<ReplyRights> getReplyRights(int caseId) async => const ReplyRights(canReply: true);
}

class _RoomRepo extends DiscussionRepository {
  _RoomRepo(this.server) : super(ApiClient(onSessionExpired: () {}));
  final _Server server;

  @override
  Future<RoomPage> getMessages({int? afterId, int? beforeId, String? since}) async {
    final (ids, hasOlder) = server.get(afterId, beforeId, since);
    return RoomPage(
      [for (final id in ids) DiscussionMessageModel.fromJson(server.json(id))],
      server.deleted,
      't',
      hasOlder: hasOlder,
    );
  }

  @override
  Future<DiscussionMessageModel> edit(int messageId, String text) async =>
      DiscussionMessageModel.fromJson(server.edit(messageId, text));

  @override
  Future<DiscussionMessageModel> sendText(String text) async =>
      DiscussionMessageModel.fromJson(_json(server.send(), mine: true));
}

/// Answers every request with [body] and keeps the query parameters.
class _Adapter implements HttpClientAdapter {
  _Adapter(this.body, [this.headers = const {}]);
  final Object body;
  final Map<String, List<String>> headers;
  final queries = <Map<String, dynamic>>[];

  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    queries.add(options.queryParameters);
    return ResponseBody.fromString(jsonEncode(body), 200, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
      ...headers,
    });
  }

  @override
  void close({bool force = false}) {}
}

enum _Chat {
  patient(UserRole.patient, 'تحميل الرسائل السابقة'),
  doctor(UserRole.doctor, 'Load earlier messages'),
  engineer(UserRole.engineer, 'Load earlier messages'),
  room(UserRole.doctor, 'Load earlier messages');

  String get editLabel => this == patient ? 'تعديل' : 'Edit';
  String get editedLabel => this == patient ? 'معدّلة' : 'edited';

  const _Chat(this.role, this.button);
  final UserRole role;
  final String button;
}

Future<void> _open(WidgetTester tester, _Chat chat, _Server server) async {
  tester.view.physicalSize = const Size(360, 740);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      authStateProvider.overrideWith(() => _FakeAuth(chat.role)),
      chatRepositoryProvider.overrideWithValue(_ChatRepo(server)),
      discussionRepositoryProvider.overrideWithValue(_RoomRepo(server)),
    ],
    child: MaterialApp(home: chat == _Chat.room ? const DiscussionRoomScreen() : const ChatScreen(caseId: 5)),
  ));
  await tester.pump();
  if (chat == _Chat.patient) await tester.tap(find.text(InquiryType.medical.arabicLabel));
  await tester.pumpAndSettle();
}

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump();
}

/// The messages in the tree (built ones only), top to bottom.
List<int> _built(WidgetTester tester) {
  final found = <(double, int)>[];
  for (final e in find.byType(ChatBubble).evaluate()) {
    final key = (e.findAncestorWidgetOfExactType<KeyedSubtree>()!.key! as ValueKey<int>).value;
    found.add((tester.getTopLeft(find.byWidget(e.widget)).dy, key));
  }
  found.sort((a, b) => a.$1.compareTo(b.$1));
  return [for (final (_, id) in found) id];
}

Future<void> _scrollToTop(WidgetTester tester) async {
  for (var i = 0; i < 40; i++) {
    final position = tester.state<ScrollableState>(find.descendant(
      of: find.byType(CustomScrollView),
      matching: find.byType(Scrollable),
    ).first).position;
    if (position.pixels >= position.maxScrollExtent) return;
    await tester.drag(find.byType(CustomScrollView), const Offset(0, 400));
    await tester.pumpAndSettle();
  }
  fail('never reached the top');
}

double _x(WidgetTester tester, int id) =>
    tester.getTopLeft(find.descendant(of: find.byKey(ValueKey(id)), matching: find.byType(ChatBubble))).dx;

double _y(WidgetTester tester, int id) => tester.getTopLeft(find.byKey(ValueKey(id))).dy;

void main() {
  for (final chat in _Chat.values) {
    group(chat.name, () {
      testWidgets('opens at the newest 10; the button loads 20 more, without a jump, until none are left',
          (tester) async {
        final server = _Server(45);
        await _open(tester, chat, server);
        expect(_built(tester).last, 45);
        expect(tester.getBottomLeft(find.byKey(const ValueKey(45))).dy, lessThan(740));

        await _scrollToTop(tester);
        expect(_built(tester).first, 36);
        expect(server.olderRequests, isEmpty, reason: 'scrolling alone loads nothing');

        final before = _y(tester, 36);
        await tester.tap(find.text(chat.button));
        await tester.pumpAndSettle();
        expect(server.olderRequests, [36]);
        expect(_y(tester, 36), before);

        await _scrollToTop(tester);
        expect(_built(tester).first, 16);
        await tester.tap(find.text(chat.button));
        await tester.pumpAndSettle();
        await _scrollToTop(tester);
        expect(_built(tester).first, 1);
        expect(server.olderRequests, [36, 16]);
        expect(find.text(chat.button), findsNothing);
        await _close(tester);
      });

      testWidgets('exactly one page: no button', (tester) async {
        await _open(tester, chat, _Server(10));
        await _scrollToTop(tester);
        expect(_built(tester).first, 1);
        expect(find.text(chat.button), findsNothing);
        await _close(tester);
      });

      testWidgets('a new message shows at the bottom, but does not move someone reading history', (tester) async {
        final server = _Server(45);
        await _open(tester, chat, server);
        server.ids.add(46);
        await tester.pump(const Duration(seconds: 9));
        await tester.pumpAndSettle();
        expect(_built(tester).last, 46);
        expect(tester.getBottomLeft(find.byKey(const ValueKey(46))).dy, lessThan(740));

        await _scrollToTop(tester);
        final before = _y(tester, 37);
        server.ids.addAll([47, 48]);
        await tester.pump(const Duration(seconds: 9));
        await tester.pumpAndSettle();
        expect(_y(tester, 37), before);

        // Sending goes to the bottom
        await tester.enterText(find.byType(TextField), 'hi');
        await tester.pump();
        await tester.tap(find.byIcon(Icons.send));
        await tester.pumpAndSettle();
        expect(_built(tester).last, 49);
        expect(tester.getBottomLeft(find.byKey(const ValueKey(49))).dy, lessThan(740));
        await _close(tester);
      });

      testWidgets('an edit on another device replaces the bubble in its place', (tester) async {
        final server = _Server(45);
        await _open(tester, chat, server);
        final before = _built(tester);
        final y = _y(tester, 44);
        server.edits.addAll({
          44: ('corrected', '2026-10-17T12:00:00Z'),
          3: ('not loaded here', '2026-10-17T12:00:00Z'),
        });
        await tester.pump(const Duration(seconds: 9));
        await tester.pumpAndSettle();
        expect(server.since.last, 't');
        Finder inBubble(int id, String text) =>
            find.descendant(of: find.byKey(ValueKey(id)), matching: find.text(text));
        expect(inBubble(44, 'corrected'), findsOneWidget);
        expect(inBubble(44, chat.editedLabel), findsOneWidget);
        expect(find.text(chat.editedLabel), findsOneWidget);
        expect(find.text('m44'), findsNothing);
        expect(_built(tester).reversed.take(5), before.reversed.take(5));
        expect(_y(tester, 44), closeTo(y, 20)); // only taller by the label

        // Edited again; the poll that repeats the same edit changes nothing
        server.edits[44] = ('corrected twice', '2026-10-17T12:05:00Z');
        await tester.pump(const Duration(seconds: 9));
        await tester.pumpAndSettle();
        expect(inBubble(44, 'corrected twice'), findsOneWidget);
        final bubbles = tester.widgetList(find.byType(ChatBubble)).toList();
        await tester.pump(const Duration(seconds: 9));
        await tester.pump();
        expect(tester.widgetList(find.byType(ChatBubble)).toList(), bubbles);

        // The edit of a message that was not loaded left no gap
        await _scrollToTop(tester);
        expect(_built(tester).first, 36);
        await tester.tap(find.text(chat.button));
        await tester.pumpAndSettle();
        expect(server.olderRequests, [36]);
        await _close(tester);
      });

      testWidgets('long press on an own text: edit it, also after an error', (tester) async {
        final server = _Server(12)..mine.add(12);
        await _open(tester, chat, server);
        await tester.longPress(find.text('m12'));
        await tester.pumpAndSettle();
        await tester.tap(find.text(chat.editLabel));
        await tester.pumpAndSettle();
        final dialog = find.byType(AlertDialog);
        final input = find.descendant(of: dialog, matching: find.byType(TextField));
        final save = find.descendant(of: dialog, matching: find.byType(FilledButton));
        expect(tester.widget<TextField>(input).controller!.text, 'm12');
        expect(tester.widget<FilledButton>(save).onPressed, isNull, reason: 'nothing changed yet');
        await tester.enterText(input, '   ');
        await tester.pump();
        expect(tester.widget<FilledButton>(save).onPressed, isNull, reason: 'blank');

        server.failEdit = true;
        await tester.enterText(input, 'نص جديد');
        await tester.pump();
        expect(tester.widget<TextField>(input).textDirection, TextDirection.rtl);
        await tester.tap(save);
        await tester.pumpAndSettle();
        expect(find.textContaining('refused'), findsOneWidget);
        expect(tester.widget<TextField>(input).controller!.text, 'نص جديد');

        server.failEdit = false;
        await tester.tap(save);
        await tester.pumpAndSettle();
        expect(dialog, findsNothing);
        expect(find.text('نص جديد'), findsOneWidget);
        expect(find.text(chat.editedLabel), findsOneWidget);
        expect(find.text('m12'), findsNothing);
        expect(server.edits.keys, [12]);
        expect(tester.takeException(), isNull);
        await _close(tester);
      });

      testWidgets('no "Edit" for the messages of others and for voice messages', (tester) async {
        final server = _Server(12)
          ..mine.add(12)
          ..voice.add(12);
        await _open(tester, chat, server);
        for (final id in [11, 12]) {
          // The edge of the bubble, clear of its text and play button
          await tester.longPressAt(
            tester.getTopLeft(find.descendant(of: find.byKey(ValueKey(id)), matching: find.byType(ChatBubble))) +
                (id == 11 ? const Offset(6, 10) : Offset(345 - _x(tester, id), 10)),
          );
          await tester.pumpAndSettle();
          expect(find.text(chat.editLabel), findsNothing);
          expect(find.text('Delete'), chat == _Chat.room ? findsOneWidget : findsNothing);
          await tester.tapAt(const Offset(180, 5));
          await tester.pumpAndSettle();
        }
        await _close(tester);
      });

      testWidgets('polls without news and typing leave the bubbles alone; only visible ones are built',
          (tester) async {
        final server = _Server(400);
        await _open(tester, chat, server);
        List<Widget> bubbles() => tester.widgetList(find.byType(ChatBubble)).toList();
        final before = bubbles();
        await tester.pump(const Duration(seconds: 9));
        await tester.pump();
        await tester.enterText(find.byType(TextField), 'typing');
        await tester.pump();
        expect(find.byIcon(Icons.send), findsOneWidget);
        final after = bubbles();
        expect(after.length, before.length);
        for (final (i, b) in after.indexed) {
          expect(identical(b, before[i]), isTrue, reason: 'bubble $i was rebuilt');
        }

        for (var i = 0; i < 5; i++) {
          await _scrollToTop(tester);
          await tester.tap(find.text(chat.button));
          await tester.pumpAndSettle();
        }
        expect(bubbles().length, lessThan(40)); // of 110 loaded
        expect(find.descendant(of: find.byType(ChatBubble), matching: find.byType(BackdropFilter)), findsNothing);
        await _close(tester);
      });
    });
  }

  testWidgets('closed case: own messages cannot be edited', (tester) async {
    final server = _Server(3)
      ..mine.add(3)
      ..status = CaseStatus.closed;
    await _open(tester, _Chat.patient, server);
    await tester.longPress(find.text('m3'));
    await tester.pumpAndSettle();
    expect(find.text(_Chat.patient.editLabel), findsNothing);
    await _close(tester);
  });

  testWidgets('room: earlier messages stay reachable when all loaded ones were deleted', (tester) async {
    final server = _Server(15);
    await _open(tester, _Chat.room, server);
    server.deleted = [for (var i = 6; i <= 15; i++) i];
    server.ids.removeWhere((id) => id > 5);
    await tester.pump(const Duration(seconds: 9));
    await tester.pumpAndSettle();
    expect(_built(tester), isEmpty);
    await tester.tap(find.text('Load earlier messages'));
    await tester.pumpAndSettle();
    expect(server.olderRequests, [6]);
    expect(_built(tester), [1, 2, 3, 4, 5]);
    await _close(tester);
  });

  group('requests', () {
    test('case chat: page_size for pages, none for polls; X-Has-Older', () async {
      final client = ApiClient(onSessionExpired: () {});
      final repo = ChatRepository(client);
      var adapter = _Adapter([_json(1)], {'x-has-older': ['true'], 'x-server-time': ['now']});
      client.raw.httpClientAdapter = adapter;
      final first = await repo.getMessages(5, InquiryType.medical);
      expect((first.hasOlder, first.serverTime), (true, 'now'));
      await repo.getMessages(5, InquiryType.medical, beforeId: 9);
      await repo.getMessages(5, InquiryType.medical, afterId: 9, editedSince: 'now');
      expect(adapter.queries.last['edited_since'], 'now');
      expect([for (final q in adapter.queries) q['page_size']], [10, 20, null]);

      // A full page, and the server says that was all
      adapter = _Adapter([for (var i = 1; i <= 10; i++) _json(i)], {'x-has-older': ['false']});
      client.raw.httpClientAdapter = adapter;
      expect((await repo.getMessages(5, InquiryType.medical)).hasOlder, isFalse);
    });

    test('room: page_size for pages, none for polls; has_older', () async {
      final client = ApiClient(onSessionExpired: () {});
      final adapter = _Adapter({'messages': [_json(1)], 'has_older': true, 'deleted_ids': [], 'server_time': 't'});
      client.raw.httpClientAdapter = adapter;
      final repo = DiscussionRepository(client);
      expect((await repo.getMessages()).hasOlder, isTrue);
      await repo.getMessages(beforeId: 9);
      await repo.getMessages(afterId: 9, since: 't');
      expect((adapter.queries.last['edited_since'], adapter.queries.last['deleted_since']), ('t', 't'));
      expect([for (final q in adapter.queries) q['page_size']], [10, 20, null]);
    });
  });
}
