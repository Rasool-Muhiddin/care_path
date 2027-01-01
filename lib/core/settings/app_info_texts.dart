import 'project_credits.dart';

/// قسم واحد من سياسة الخصوصية: عنوان ونص (الأسطر التي تبدأ بـ • نقاط).
class PolicySection {
  const PolicySection(this.title, this.body);
  final String title;
  final String body;
}

/// كل النصوص الثابتة لشاشة الإعدادات (سياسة الخصوصية، من نحن، التواصل،
/// إخلاء المسؤولية الطبية) في مكان واحد حتى يسهل استبدالها لاحقاً.
///
/// المريض يرى النص العربي وباقي الأدوار النص الإنكليزي. سياسة الخصوصية لا تذكر اسم أي جهة ناشرة أو مطوّرة
/// عمداً — نفس النص في accounts/templates/accounts/privacy_policy.html.
class AppInfoTexts {
  AppInfoTexts._();

  /// الرابط العام لسياسة الخصوصية (مطلوب في متجري Google Play وApp Store)،
  /// يقدّمه Django من accounts/templates/accounts/privacy_policy.html
  static const privacyPolicyUrl = 'https://axon.tera-software1.com/privacy/';

  /// غيّره مع أي تعديل على نص السياسة (هنا وفي صفحة الويب)
  static const privacyLastUpdatedAr = 'آخر تحديث: 1 كانون الثاني 2027';
  static const privacyLastUpdatedEn = 'Last updated: 1 January 2027';

  static const privacyIntroAr =
      'توضّح هذه السياسة ما هي البيانات التي يجمعها تطبيق Axon، ولماذا، ومن يستطيع رؤيتها، '
      'وكيف تُحمى، وكيف يمكنك حذفها. باستخدامك التطبيق فإنك توافق على ما ورد فيها.';

  static const privacyPolicyAr = [
    PolicySection('1. البيانات التي نجمعها', '''• بيانات الحساب: الاسم الكامل، اسم المستخدم، رقم الهاتف، نوع الحساب (مريض، طبيب، مهندس)، والتخصص للأطباء. كلمة المرور تُحفظ مشفّرة (hash) ولا يمكن لأحد قراءتها.
• البيانات الصحية: الحالة المرضية (مثل الصرع أو الشقيقة ونوعها)، عدد النوبات الشهري ومدتها قبل العلاج، الأعراض، الأدوية الحالية، التقييم الأولي وخطة العلاج، إعدادات الجهاز العلاجي، الجلسات العلاجية، وسجلات النوبات (الوقت، المدة، الشدة، هل أُخذ دواء، ونوع النوبة الذي تسجّله باختيار لون حدّده طبيبك) وتأكيداتك بعدم وجود نوبات غير مسجّلة أو بعدم إجراء جلسة يوم أمس.
• بيانات اعتلال الأعصاب المحيطية: في حالات اعتلال الأعصاب المحيطية يحفظ التطبيق أيضاً نوع الاعتلال، والمناطق المصابة، والأعراض ودرجات شدتها قبل العلاج وبعد كل جلسة (تقيّمها أنت ويمكنك تخطّيها)، وخطة الجلسات ومدة كل جلسة، وقيماً سريرية اختيارية قد يسجلها طبيبك: نوع السكري ومدته، السكر التراكمي (HbA1c)، الوزن والطول، أدوية الأعصاب، غسيل الكلى، والدواء الكيميائي.
• سجلات زيارات العيادة: يحفظ التطبيق سجلات الزيارات التي يكتبها الطبيب بعد كل زيارة. يراها الطبيب المعالج والفريق الهندسي، ولا تظهر للمريض.
• المحادثات: الرسائل النصية والصوتية بينك وبين طبيبك والفريق الفني. لا يُستخدم الميكروفون إلا أثناء تسجيلك رسالة صوتية بنفسك.
• بيانات الجهاز: رمز الإشعارات الخاص بجهازك ونوع المنصّة (أندرويد، iPhone، متصفح)، ورقم إصدار التطبيق لفحص التحديثات، إضافةً إلى سجلات تقنية عادية لدى الخادم (مثل عنوان IP ووقت الطلب) لأغراض الأمان وحل المشكلات.
• لا نجمع موقعك الجغرافي، ولا جهات الاتصال، ولا الصور، ولا معرّفات إعلانية، ولا نستخدم أدوات تتبّع أو تحليلات إعلانية.'''),
    PolicySection('2. لماذا نجمعها وكيف نستخدمها', '''• لمتابعة علاجك: عرض الجلسات والنوبات ومقارنتها بالوضع قبل العلاج ليتمكن طبيبك من تقييم التقدّم.
• للتواصل: إيصال الرسائل بينك وبين طبيبك والفريق الفني، وإرسال إشعار عند وصول رسالة جديدة أو للتذكير بتسجيل النوبات.
• لتشغيل الجهاز العلاجي ودعمه فنياً.
• لحماية حسابك والخدمة ومنع إساءة الاستخدام.
لا نستخدم بياناتك لأي غرض آخر.'''),
    PolicySection('3. من يستطيع رؤية بياناتك', '''• أنت (المريض): ترى بيانات حالتك وجلساتك ونوباتك ومحادثاتك.
• طبيبك المعالج المرتبط بحالتك: يرى بيانات الحالة والجلسات والنوبات ومحادثات الحالة.
• فريق الدعم الفني: يرى ما يلزم لإعداد الجهاز العلاجي ومتابعته والرد على استفساراتك، وبالقدر اللازم لذلك فقط.
• مزوّدو الخدمة التقنية: نعتمد على خدمة استضافة لتشغيل الخادم، وعلى خدمة Firebase Cloud Messaging لإيصال الإشعارات. نص الإشعار عام (مثل "لديك رسالة جديدة") ولا يحتوي على أي معلومة طبية.
• لا يرى المرضى الآخرون بياناتك إطلاقاً. وقد نكشف البيانات فقط إذا ألزمنا القانون بذلك.'''),
    PolicySection('4. الرسائل: من يستطيع قراءتها والرد عليها', '''• المحادثة الطبية (المريض والطبيب): يقرؤها ويكتب فيها المريض وطبيبه المعالج. يستطيع مدير المهندسين قراءتها دون الرد فيها، ولا يراها بقية المهندسين.
• المحادثة التقنية (المريض والفريق الهندسي): يراها جميع المهندسين ولا يراها الطبيب. لا يرد فيها إلا المهندسون المسؤولون عن عيادة المريض ومدير المهندسين. وإذا لم يكن لجهاز المريض عيادة أو لم يكن للعيادة مهندس مسؤول، يستطيع أي مهندس الرد كي لا تبقى رسالة المريض دون جواب.
• غرفة النقاش: يراها الأطباء والمهندسون فقط، ولا يستطيع المرضى الوصول إليها.
• مسؤولو النظام: يستطيعون الوصول إلى البيانات المخزّنة، ومنها الرسائل، لأغراض الصيانة التقنية وتصحيح البيانات فقط.'''),
    PolicySection('5. كيف تُخزَّن بياناتك وتُحمى', '''• تُحفظ البيانات على خادم مؤمَّن، وكل الاتصال بين التطبيق والخادم مشفّر (HTTPS).
• الوصول إلى البيانات محدود حسب نوع الحساب: كل مستخدم يرى فقط ما يخصّه.
• رموز تسجيل الدخول تُحفظ في التخزين الآمن لجهازك، وفي نسخة الويب تُحفظ في كوكي محمي لا تستطيع الصفحة قراءته.
• الرسائل الصوتية التي تُحمَّل على جهازك تُحذف منه عند تسجيل الخروج.
• تُؤخذ نسخة احتياطية يومية من قاعدة البيانات لحمايتها من الفقدان.'''),
    PolicySection('6. مدة الاحتفاظ وحذف الحساب', '''• نحتفظ ببياناتك طوال فترة وجود حسابك.
• يمكنك حذف حسابك وبياناتك في أي وقت من داخل التطبيق: الإعدادات ← حذف الحساب.
• عند حذف حساب المريض تُحذف نهائياً كل بياناته: الحساب، الحالة، الجلسات، النوبات، التأكيدات، والرسائل التي أرسلها، وتُلغى جلسات الدخول ورموز الإشعارات.
• عند حذف حساب طبيب أو مهندس يُحذف الحساب، وتبقى سجلات الحالات الطبية ورسائل المحادثة الخاصة بالمرضى (دون اسم صاحب الحساب المحذوف) لأنها جزء من ملفاتهم العلاجية.
• تبقى نسخ من البيانات المحذوفة في النسخ الاحتياطية مدة أقصاها 14 يوماً، ثم تُحذف تلقائياً.
• يمكنك أيضاً طلب حذف حسابك أو الاطلاع على بياناتك أو تصحيحها عبر صفحة "التواصل والدعم" في التطبيق أو بسؤال طبيبك المعالج.'''),
    PolicySection('7. لا بيع ولا إعلانات', '''لا نبيع بياناتك، ولا نؤجّرها، ولا نشاركها مع أي جهة لأغراض إعلانية أو تسويقية، ولا يعرض التطبيق إعلانات.'''),
    PolicySection('8. التعديلات على هذه السياسة', '''قد نحدّث هذه السياسة عند تغيّر التطبيق أو المتطلبات القانونية. يُعرض تاريخ آخر تحديث في أعلى الصفحة، وعند وجود تغيير جوهري سنُعلمك داخل التطبيق. استمرارك في استخدام التطبيق بعد التحديث يعني موافقتك على السياسة المحدَّثة.'''),
  ];

  static const privacyIntroEn =
      'This policy explains what data the Axon app collects, why, who can see it, how it is '
      'protected and how you can delete it. By using the app you agree to this policy.';

  static const privacyPolicyEn = [
    PolicySection('1. Data we collect', '''• Account data: full name, username, phone number, account type (patient, doctor, engineer) and, for doctors, specialty. Passwords are stored hashed and cannot be read by anyone.
• Health data: the medical case (e.g. epilepsy or migraine and its type), the monthly number and duration of attacks before treatment, symptoms, current medications, initial evaluation and treatment plan, treatment device settings, treatment sessions, and attack records (time, duration, severity, whether medication was taken, and the attack type, which the patient records by choosing a color set by the doctor) together with the patient's confirmations that no attacks went unlogged or that there was no session on the previous day.
• Peripheral neuropathy data: for peripheral neuropathy cases the app also stores the neuropathy type, the affected sites, the symptoms with their severity ratings before treatment and after each session (given by the patient, who can skip them), the course plan and the duration of each session, and optional clinical values the doctor may record: diabetes type and duration, HbA1c, weight and height, neuropathy medications, kidney dialysis and the chemotherapy agent.
• Clinic visit records: the app stores the visit records written by the doctor. They are visible to the treating doctor and the engineering team, not to the patient.
• Chat: text and voice messages between the patient, the doctor and the technical team. The microphone is used only while you record a voice message yourself.
• Device data: your device's notification token and platform (Android, iPhone, browser), the app version for update checks, and standard server logs (such as IP address and request time) for security and troubleshooting.
• We do not collect your location, contacts, photos or advertising identifiers, and we use no advertising trackers or analytics.'''),
    PolicySection('2. Why we collect it and how we use it', '''• To manage treatment: showing sessions and attacks and comparing them with the situation before treatment so the doctor can assess progress.
• To communicate: delivering messages between the patient, the doctor and the technical team, and sending a notification for a new message or a reminder to log attacks.
• To set up and support the treatment device.
• To protect accounts and the service and prevent misuse.
Your data is not used for any other purpose.'''),
    PolicySection('3. Who can see your data', '''• The patient sees their own case, sessions, attacks and chats.
• The treating doctor linked to the case sees the case data, sessions, attacks and case chats.
• The technical support team sees what is needed to set up and maintain the treatment device and answer questions, and only to that extent.
• Technical service providers: a hosting service runs the server, and Firebase Cloud Messaging delivers notifications. Notification text is generic (e.g. "You have a new message") and contains no medical information.
• Other patients never see your data. Data is disclosed only when required by law.'''),
    PolicySection('4. Messages: who can read them and reply', '''• Medical chat (patient and doctor): read and written by the patient and their treating doctor. The engineers' manager can read it but cannot reply. Other engineers cannot see it.
• Technical chat (patient and engineering team): visible to all engineers, but not to the doctor. Only the supervising engineers of the patient's clinic and the engineers' manager can reply. If the patient's device has no clinic, or the clinic has no supervising engineer, any engineer can reply so that the patient's message is not left unanswered.
• Discussion room: visible only to doctors and engineers. Patients have no access.
• System administrators can access stored data, including messages, for technical maintenance and data correction only.'''),
    PolicySection('5. How data is stored and protected', '''• Data is kept on a secured server, and all traffic between the app and the server is encrypted (HTTPS).
• Access is limited by account type: each user sees only what concerns them.
• Sign-in tokens are kept in the device's secure storage; in the web version they are kept in a protected cookie the page cannot read.
• Voice messages downloaded to the device are deleted from it on log out.
• The database is backed up daily to protect it from loss.'''),
    PolicySection('6. Data retention and account deletion', '''• Data is kept for as long as the account exists.
• You can delete your account at any time in the app: Settings → Delete account.
• Deleting a patient account permanently deletes all of that patient's data: the account, case, sessions, attacks, confirmations and the messages they sent, and signs out all sessions and removes notification tokens.
• Deleting a doctor or engineer account deletes the account; patients' medical case records and case chats remain (without the deleted user's name) because they are part of the patients' treatment files.
• Copies of deleted data remain in backups for at most 14 days and are then deleted automatically.
• You can also request deletion of your account, or access to or correction of your data, through "Contact & support" in the app.'''),
    PolicySection('7. No selling, no advertising', '''We do not sell or rent your data or share it with anyone for advertising or marketing, and the app shows no ads.'''),
    PolicySection('8. Changes to this policy', '''We may update this policy when the app or legal requirements change. The date of the last update is shown at the top of this page, and we will tell you in the app about any significant change. Continuing to use the app after an update means you accept the updated policy.'''),
  ];

  // ---- About us: Arabic for patients, English for everyone else
  static const aboutTitleAr = 'عن Axon';
  static const aboutAr = '''Axon تطبيق لمتابعة المرضى الذين يستخدمون أجهزة التحفيز العلاجية لحالات الصرع والشقيقة، ويتابع الآن أيضاً المرضى الذين يُعالَجون من اعتلال الأعصاب المحيطية. يربط التطبيق بين المريض والطبيب المعالج والفريق الهندسي في مكان واحد، لتسهيل تسجيل الجلسات والنوبات وشدة الأعراض، ومتابعة تطور الحالة بمرور الوقت، والتواصل بشكل مباشر وآمن.

Axon أداة للمتابعة والتواصل فقط، ولا يقدم تشخيصاً طبياً ولا يغني عن استشارة الطبيب.''';
  static const teamTitleAr = 'فريق العمل';
  static const teamAr = '''مدير المشروع: $projectManagerName
تطوير التطبيق: م. رسول محيي الدين''';

  static const aboutTitleEn = 'About Axon';
  static const aboutEn = '''Axon is a follow-up app for patients using therapeutic stimulation devices for epilepsy and migraine, and now also for patients treated for peripheral neuropathy. It brings the patient, the treating doctor and the engineering team together in one place, making it easier to log sessions, attacks and symptom severity, track progress over time, and communicate directly and securely.

Axon is a follow-up and communication tool only. It does not provide medical diagnosis and does not replace a doctor's advice.''';
  static const teamEn = '''Project Manager: Prof. Dr. Amir Farid Al-Bakri
App Developer: Eng. Rasool Muhiddin''';

  // ---- Contact & support (same language split)
  static const supportWhatsAppDisplay = '07735088603';
  static const supportWhatsAppInternational = '+9647735088603';

  /// wa.me takes the international number without "+"
  static const supportWhatsAppUrl = 'https://wa.me/9647735088603';

  static const contactAr = '''للأسئلة الطبية: راسل طبيبك المعالج من قسم المحادثة داخل التطبيق.

لمشاكل الجهاز أو الجلسات: راسل الفريق الهندسي من محادثة المهندس داخل التطبيق.

للمشاكل التقنية في التطبيق (تسجيل الدخول، التحديث، الإشعارات): واتساب''';
  static const contactHoursAr = 'الدعم متاح على مدار 24 ساعة.';
  static const contactEmergencyAr = '⚠️ التطبيق ليس مخصصاً للحالات الطارئة. في حال حدوث نوبة شديدة أو طويلة أو أي حالة طارئة، '
      'اتصل بالإسعاف أو توجّه إلى أقرب مستشفى فوراً.';
  static const whatsAppCopiedAr = 'تعذّر فتح واتساب. تم نسخ الرقم.';

  static const contactEn = '''Medical questions: patients message their doctor in the in-app chat.

Device or session issues: patients message the engineering team in the in-app engineer chat.

App problems, for you or your patients (login, updates, notifications): WhatsApp''';
  static const contactHoursEn = 'Support is available 24 hours a day.';
  static const contactEmergencyEn = '⚠️ This app is not for emergencies. If a patient has a severe or prolonged seizure or '
      'any other emergency, they should call an ambulance or go to the nearest hospital immediately.';
  static const whatsAppCopiedEn = 'Could not open WhatsApp. The number was copied.';

  static const medicalDisclaimerEn =
      'Axon is for treatment management and communication only. It is not a diagnostic tool '
      'and does not replace your doctor. Always follow your doctor\'s advice for any medical decision.';

  static const medicalDisclaimerAr =
      'تطبيق Axon مخصّص لإدارة العلاج والتواصل فقط، وليس أداة للتشخيص ولا يغني عن الطبيب. '
      'ارجع دائماً إلى طبيبك المعالج في أي قرار طبي.';
}
