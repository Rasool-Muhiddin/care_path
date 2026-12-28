import 'dart:async';

import 'package:axon/core/widgets/skeleton.dart';
import 'package:axon/features/chat/data/engineer_conversation_model.dart';
import 'package:axon/features/chat/logic/engineer_inbox_notifier.dart';
import 'package:axon/features/engineer/engineer_providers.dart';
import 'package:axon/features/engineer/models/clinic_model.dart';
import 'package:axon/features/engineer/screens/new_message_screen.dart';
import 'package:axon/features/engineer/screens/overview_tab.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

const _all = <Widget>[
  SkeletonLines(3), SkeletonRows(), SkeletonRows(separate: true), SkeletonTextCard(), SkeletonStats(count: 3), //
  SkeletonCalendar(), SkeletonCalendar(staff: true), SkeletonChart(), SkeletonField(),
];

Widget _host(Widget child, {TextDirection dir = TextDirection.ltr, bool still = false}) => MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(size: const Size(360, 740), disableAnimations: still),
        child: Directionality(textDirection: dir, child: Scaffold(body: child)),
      ),
    );

void _phone(WidgetTester tester) {
  tester.view.physicalSize = const Size(360, 740);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

void main() {
  testWidgets('every shape fits a 360 px phone', (tester) async {
    _phone(tester);
    for (final w in [..._all, const SkeletonPage.list(), const SkeletonChat()]) {
      final page = w is SkeletonPage || w is SkeletonChat;
      await tester.pumpWidget(_host(page ? w : ListView(padding: const EdgeInsets.all(16), children: [w])));
      expect(tester.takeException(), isNull, reason: '$w');
      expect(find.byType(Bone), findsWidgets, reason: '$w');
    }
  });

  testWidgets('chat bubbles are on both sides', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_host(const SkeletonChat()));
    final rects = [for (final e in find.byType(Bone).evaluate()) tester.getRect(find.byWidget(e.widget))];
    expect(rects.where((r) => r.left == 12), hasLength(4));
    expect(rects.where((r) => r.right == 348), hasLength(4));
  });

  testWidgets('one shimmer for nested skeletons, and none left behind', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_host(const SkeletonPage(children: [SkeletonStats(), SkeletonRows(count: 2)])));
    expect(tester.binding.transientCallbackCount, 1);
    await tester.pumpWidget(_host(const SizedBox()));
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('a frame of the shimmer only repaints: no build, no layout', (tester) async {
    _phone(tester);
    var layouts = 0;
    await tester.pumpWidget(_host(Skeleton(
      child: Column(children: [
        LayoutBuilder(builder: (_, __) {
          layouts++;
          return const Bone();
        }),
      ]),
    )));
    final bone = tester.renderObject(find.byType(Bone));
    layouts = 0;
    await tester.pump(const Duration(milliseconds: 100));
    expect(layouts, 0);
    expect(tester.binding.hasScheduledFrame, isTrue);
    expect(tester.renderObject(find.byType(Bone)), same(bone));
  });

  testWidgets('still when the system turns animations off', (tester) async {
    _phone(tester);
    await tester.pumpWidget(_host(const SkeletonCalendar(), still: true));
    await tester.pumpAndSettle(); // would time out with a running animation
    expect(find.byType(Bone), findsWidgets);
  });

  testWidgets('screen readers hear "Loading", in Arabic for patients', (tester) async {
    _phone(tester);
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(_host(const SkeletonRows()));
    expect(find.bySemanticsLabel('Loading'), findsOneWidget);
    await tester.pumpWidget(_host(const SkeletonRows(), dir: TextDirection.rtl));
    expect(find.bySemanticsLabel('جارٍ التحميل'), findsOneWidget);
    handle.dispose();
  });

  testWidgets('loading screens show skeletons, not a spinner', (tester) async {
    _phone(tester);
    final screens = <Widget>[const NewMessageScreen(), const Scaffold(body: OverviewTab())];
    for (final screen in screens) {
      await tester.pumpWidget(ProviderScope(
        key: UniqueKey(),
        overrides: [
          linkedPatientsProvider.overrideWith((ref) => Completer<List<LinkedPatientModel>>().future),
          clinicsListProvider.overrideWith((ref) => Completer<List<ClinicModel>>().future),
          doctorsListProvider.overrideWith((ref) async => []),
          allPatientsProvider.overrideWith((ref) async => []),
          allCasesProvider.overrideWith((ref) async => []),
          devicesListProvider.overrideWith((ref) async => []),
        ],
        child: MaterialApp(home: screen),
      ));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(find.byType(Skeleton), findsWidgets, reason: '$screen');
      expect(find.byType(CircularProgressIndicator), findsNothing, reason: '$screen');
    }
  });
}
