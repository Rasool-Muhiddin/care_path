import 'dart:io';

import 'package:axon/core/settings/app_info_texts.dart';
import 'package:flutter_test/flutter_test.dart';

/// The policy exists twice: in the app and on the public page. They must say
/// the same thing in both languages.
void main() {
  test('in-app policy and public page have the same text', () {
    final page = File('accounts/templates/accounts/privacy_policy.html')
        .readAsStringSync()
        .replaceAll('&quot;', '"')
        .replaceAll('&#x27;', "'")
        .replaceAll('&amp;', '&');
    final expected = <String>[
      AppInfoTexts.privacyLastUpdatedAr,
      AppInfoTexts.privacyLastUpdatedEn,
      AppInfoTexts.privacyIntroAr,
      AppInfoTexts.privacyIntroEn,
      for (final s in [...AppInfoTexts.privacyPolicyAr, ...AppInfoTexts.privacyPolicyEn]) ...[
        '<h2>${s.title}</h2>',
        for (final line in s.body.split('\n')) line.startsWith('• ') ? '<li>${line.substring(2)}</li>' : '<p>$line</p>',
      ],
    ];
    for (final text in expected) {
      expect(page, contains(text));
    }
    expect('<h2>'.allMatches(page).length,
        AppInfoTexts.privacyPolicyAr.length + AppInfoTexts.privacyPolicyEn.length);
  });
}
