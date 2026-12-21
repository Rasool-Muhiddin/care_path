import 'package:axon/features/settings/info_pages.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Future<void> pump(WidgetTester tester, Widget page) => tester.pumpWidget(MaterialApp(home: page));

  testWidgets('About us: Arabic for patients, English for the others, no placeholders', (tester) async {
    await pump(tester, const AboutUsScreen(title: 'من نحن', direction: TextDirection.rtl));
    expect(find.text('عن Axon'), findsOneWidget);
    expect(find.textContaining('مدير المشروع: أ.د. امير فريد البكري'), findsOneWidget);
    expect(find.textContaining('تطوير التطبيق: م. رسول محيي الدين'), findsOneWidget);
    expect(find.textContaining('PLACEHOLDER'), findsNothing);

    await pump(tester, const AboutUsScreen(title: 'About us', direction: TextDirection.ltr));
    expect(find.text('About Axon'), findsOneWidget);
    expect(find.textContaining('Project Manager: Prof. Dr. Amir Farid Al-Bakri'), findsOneWidget);
    expect(find.textContaining('App Developer: Eng. Rasool Muhiddin'), findsOneWidget);
    expect(find.textContaining('عن'), findsNothing);
  });

  testWidgets('Contact: number opens the WhatsApp chat', (tester) async {
    final opened = <Uri>[];
    await pump(
      tester,
      ContactScreen(
        title: 'التواصل والدعم',
        direction: TextDirection.rtl,
        launch: (uri) async {
          opened.add(uri);
          return true;
        },
      ),
    );
    expect(find.textContaining('ليس مخصصاً للحالات الطارئة'), findsOneWidget);
    await tester.tap(find.text('07735088603'));
    await tester.pump();
    expect(opened.single.toString(), 'https://wa.me/9647735088603');
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('Contact: number is copied when WhatsApp cannot open', (tester) async {
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copied = (call.arguments as Map)['text'] as String;
      return null;
    });
    addTearDown(() =>
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(SystemChannels.platform, null));
    for (final launch in <Future<bool> Function(Uri)>[(_) async => false, (_) async => throw Exception('no app')]) {
      copied = null;
      await pump(
        tester,
        ContactScreen(key: UniqueKey(), title: 'Contact & support', direction: TextDirection.ltr, launch: launch),
      );
      await tester.tap(find.text('07735088603'));
      await tester.pump();
      expect(copied, '+9647735088603');
      expect(find.text('Could not open WhatsApp. The number was copied.'), findsOneWidget);
    }
  });
}
