import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/settings/app_info_texts.dart';
import '../../core/theme/app_theme.dart';
import '../../core/widgets/glass_container.dart';

/// In-app privacy policy from [AppInfoTexts] — Arabic (RTL) for the
/// patient, English (LTR) for doctor/engineer, following [direction].
class PrivacyPolicyScreen extends StatelessWidget {
  const PrivacyPolicyScreen({super.key, required this.title, required this.direction});
  final String title;
  final TextDirection direction;

  @override
  Widget build(BuildContext context) {
    final arabic = direction == TextDirection.rtl;
    final sections = arabic ? AppInfoTexts.privacyPolicyAr : AppInfoTexts.privacyPolicyEn;
    return _InfoPage(
      title: title,
      direction: direction,
      children: [
        Text(
          arabic ? AppInfoTexts.privacyLastUpdatedAr : AppInfoTexts.privacyLastUpdatedEn,
          style: const TextStyle(color: Colors.white60, fontSize: 12.5),
        ),
        const SizedBox(height: 10),
        Text(arabic ? AppInfoTexts.privacyIntroAr : AppInfoTexts.privacyIntroEn, style: _bodyStyle),
        for (final section in sections) ...[
          const SizedBox(height: 18),
          Text(section.title, style: AppText.tileTitle.copyWith(fontSize: 15, fontWeight: FontWeight.bold)),
          const SizedBox(height: 6),
          Text(section.body, style: _bodyStyle),
        ],
      ],
    );
  }
}

const _bodyStyle = TextStyle(color: Colors.white, fontSize: 14, height: 1.7);

/// What Axon is and who made it. The app version is on the settings screen.
class AboutUsScreen extends StatelessWidget {
  const AboutUsScreen({super.key, required this.title, required this.direction});
  final String title;
  final TextDirection direction;

  @override
  Widget build(BuildContext context) {
    final arabic = direction == TextDirection.rtl;
    return _InfoPage(
      title: title,
      direction: direction,
      children: [
        Text(arabic ? AppInfoTexts.aboutTitleAr : AppInfoTexts.aboutTitleEn, style: AppText.headline),
        const SizedBox(height: 8),
        Text(arabic ? AppInfoTexts.aboutAr : AppInfoTexts.aboutEn, style: _bodyStyle),
        const SizedBox(height: 18),
        if (arabic) ...[
          Text(
            AppInfoTexts.teamTitleAr,
            style: AppText.tileTitle.copyWith(fontSize: 15, fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
        ],
        Text(arabic ? AppInfoTexts.teamAr : AppInfoTexts.teamEn, style: _bodyStyle),
      ],
    );
  }
}

Future<bool> _launchExternal(Uri uri) => launchUrl(uri, mode: LaunchMode.externalApplication);

/// Who to contact for what, a tappable WhatsApp support number and the
/// "not for emergencies" warning.
class ContactScreen extends StatelessWidget {
  const ContactScreen({super.key, required this.title, required this.direction, this.launch = _launchExternal});
  final String title;
  final TextDirection direction;

  /// Opens the WhatsApp link; replaced in tests.
  final Future<bool> Function(Uri uri) launch;

  Future<void> _openWhatsApp(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    var opened = false;
    try {
      opened = await launch(Uri.parse(AppInfoTexts.supportWhatsAppUrl));
    } catch (_) {
      // No app can open the link: copy the number instead
    }
    if (opened) return;
    await Clipboard.setData(const ClipboardData(text: AppInfoTexts.supportWhatsAppInternational));
    messenger.showSnackBar(SnackBar(
      content: Text(
        direction == TextDirection.rtl ? AppInfoTexts.whatsAppCopiedAr : AppInfoTexts.whatsAppCopiedEn,
        textDirection: direction,
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final arabic = direction == TextDirection.rtl;
    return _InfoPage(
      title: title,
      direction: direction,
      children: [
        Text(arabic ? AppInfoTexts.contactAr : AppInfoTexts.contactEn, style: _bodyStyle),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: TextButton.icon(
            onPressed: () => _openWhatsApp(context),
            style: TextButton.styleFrom(foregroundColor: Colors.white, padding: EdgeInsets.zero),
            icon: const Icon(Icons.chat_outlined, size: 20),
            label: const Text(
              AppInfoTexts.supportWhatsAppDisplay,
              textDirection: TextDirection.ltr,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                decoration: TextDecoration.underline,
                decorationColor: Colors.white,
              ),
            ),
          ),
        ),
        Text(arabic ? AppInfoTexts.contactHoursAr : AppInfoTexts.contactHoursEn, style: _bodyStyle),
        const SizedBox(height: 16),
        Text(
          arabic ? AppInfoTexts.contactEmergencyAr : AppInfoTexts.contactEmergencyEn,
          style: _bodyStyle.copyWith(fontWeight: FontWeight.w700),
        ),
      ],
    );
  }
}

class _InfoPage extends StatelessWidget {
  const _InfoPage({required this.title, required this.direction, required this.children});
  final String title;
  final TextDirection direction;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: direction,
      child: Scaffold(
        extendBodyBehindAppBar: true,
        appBar: AppBar(
          backgroundColor: Colors.transparent,
          elevation: 0,
          foregroundColor: Colors.white,
          title: Text(title, style: const TextStyle(color: Colors.white)),
        ),
        body: AppGradientBackground(
          child: SafeArea(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
              children: [
                GlassContainer(
                  padding: const EdgeInsets.all(16),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
