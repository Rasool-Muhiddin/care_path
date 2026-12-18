from datetime import timedelta

from django.conf import settings
from django.core.exceptions import ValidationError
from django.core.validators import MaxValueValidator
from django.db import models
from django.utils import timezone

from devices.models import Device


class DiagnosisType(models.TextChoices):
    MIGRAINE = "migraine", "Migraine"
    EPILEPSY = "epilepsy", "Epilepsy"


class EpilepsyType(models.TextChoices):
    """أنواع الصرع الفرعية — تظهر فقط عند اختيار تشخيص الصرع."""

    FOCAL = "focal", "Focal Epilepsy"
    GENERALIZED = "generalized", "Generalized Epilepsy"
    COMBINED = "combined", "Combined Generalized and Focal Epilepsy"
    UNKNOWN = "unknown", "Unknown Epilepsy"


class MigraineType(models.TextChoices):
    """أنواع الشقيقة الفرعية — تظهر فقط عند اختيار تشخيص الشقيقة."""

    WITHOUT_AURA = "without_aura", "Migraine without Aura"
    WITH_AURA = "with_aura", "Migraine with Aura"
    CHRONIC = "chronic", "Chronic Migraine"
    MENSTRUAL = "menstrual", "Menstrual Migraine"
    VESTIBULAR = "vestibular", "Vestibular Migraine"


class SeizureType(models.TextChoices):
    """Seizure types of an epilepsy case (Case.seizure_types, several allowed).

    The single place where codes and display labels are defined. Codes are
    stored, so never rename one; add new ones at the end of their group. The
    Flutter app mirrors this list in lib/features/doctor/models/seizure_type.dart
    (same order and wording; cases.tests.SeizureTypeTests checks it).

    Different level from disease_type (EpilepsyType: the epilepsy *type*,
    one value): this is the list of seizure types the patient has.
    """

    FOCAL_PRESERVED = "focal_preserved", "Focal with preserved consciousness"
    FOCAL_IMPAIRED = "focal_impaired", "Focal with impaired consciousness"
    FOCAL_TO_BILATERAL_TC = "focal_to_bilateral_tc", "Focal with bilateral tonic clonic seizure"
    GENERALIZED_TC = "generalized_tc", "Generalized tonic clonic seizure"
    MYOCLONIC_TC = "myoclonic_tc", "Myoclonic tonic-clonic seizure"
    ABSENCE_TO_TC = "absence_to_tc", "Absence to tonic-clonic seizure"
    TYPICAL_ABSENCE = "typical_absence", "Typical absence seizure"
    ATYPICAL_ABSENCE = "atypical_absence", "Atypical absence seizure"
    MYOCLONIC_ABSENCE = "myoclonic_absence", "Myoclonic absence seizure"
    EYELID_MYOCLONIA = "eyelid_myoclonia", "Eyelid myoclonia with/without absence seizure"
    GENERALIZED_MYOCLONIC = "generalized_myoclonic", "Generalized myoclonic seizure"
    GENERALIZED_CLONIC = "generalized_clonic", "Generalized clonic seizure"
    GENERALIZED_NEGATIVE_MYOCLONIC = "generalized_negative_myoclonic", "Generalized negative myoclonic seizure"
    GENERALIZED_EPILEPTIC_SPASM = "generalized_epileptic_spasm", "Generalized epileptic spasm"
    GENERALIZED_TONIC = "generalized_tonic", "Generalized tonic seizure"
    GENERALIZED_ATONIC = "generalized_atonic", "Generalized atonic seizure"
    GENERALIZED_MYOCLONIC_ATONIC = "generalized_myoclonic_atonic", "Generalized myoclonic atonic seizure"
    UNKNOWN_PRESERVED = "unknown_preserved", "Unknown whether focal or generalized-preserved consciousness"
    UNKNOWN_IMPAIRED = "unknown_impaired", "Unknown whether focal or generalized-impaired consciousness"
    UNKNOWN_BILATERAL_TC = "unknown_bilateral_tc", "Unknown whether focal or generalized-bilateral tonic clonic seizure"
    UNCLASSIFIED = "unclassified", "Unclassified"


# خريطة: كل تشخيص رئيسي له مجموعة "أنواعه الفرعية" الخاصة به فقط —
# تُستخدم بالـ Serializer (validate) للتأكد أن disease_type المُرسَل
# ينتمي فعلاً لتشخيص الحالة (Case.diagnosis_type)، حتى لا يُحفظ نوع
# فرعي يخص الصرع مع حالة تشخيصها شقيقة أو العكس.
DISEASE_TYPE_CHOICES_BY_DIAGNOSIS = {
    DiagnosisType.EPILEPSY: EpilepsyType.choices,
    DiagnosisType.MIGRAINE: MigraineType.choices,
}


def _all_disease_type_choices():
    """
    اتحاد كل الأنواع الفرعية عبر كل التشخيصات — تُستخدم فقط كـ choices
    لحقل disease_type على مستوى الموديل/الأدمن (قبول أي قيمة من أي
    تشخيص)، بينما التحقق الفعلي المرتبط بتشخيص الحالة بالذات يتم
    بالـ Serializer عبر DISEASE_TYPE_CHOICES_BY_DIAGNOSIS أعلاه.
    """
    merged = {}
    for choices in DISEASE_TYPE_CHOICES_BY_DIAGNOSIS.values():
        merged.update(dict(choices))
    return list(merged.items())


class Gender(models.TextChoices):
    MALE = "male", "Male"
    FEMALE = "female", "Female"


# Case.age is 0..MAX_PATIENT_AGE (the app mirrors it: age_gender_fields.dart)
MAX_PATIENT_AGE = 120


class CaseStatus(models.TextChoices):
    # العلاج يبدأ لحظة إنشاء الحالة؛ لا توجد مرحلة قبله.
    IN_TREATMENT = "in_treatment", "In Treatment"
    CLOSED = "closed", "Closed"


class Case(models.Model):
    """
    الحالة المرضية التي تربط المريض بالطبيب (وبجهاز عند بدء العلاج).
    هذا هو الكيان المركزي الذي تدور حوله جلسات العلاج والـ Feedback.
    """

    patient = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.CASCADE,
        related_name="cases_as_patient",
        limit_choices_to={"role": "patient"},
    )
    doctor = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.SET_NULL,
        null=True,
        related_name="cases_as_doctor",
        limit_choices_to={"role": "doctor"},
    )
    device = models.ForeignKey(
        Device,
        on_delete=models.SET_NULL,
        null=True,
        blank=True,
        related_name="cases",
        help_text="الجهاز المخصص لعلاج هذه الحالة (قد يكون فارغاً قبل بدء العلاج)",
    )

    # القيم الفعلية لإعدادات الجهاز الخاصة بهذه الحالة، يحددها الطبيب عند
    # إنشاء/تعديل الحالة بناءً على device.device_type.setup_schema.
    # يبقى {} إلى أن تُحدَّد حقول setup_schema لكل نوع جهاز لاحقًا.
    device_setup_parameters = models.JSONField(
        default=dict,
        blank=True,
        help_text="إعدادات الجهاز الخاصة بهذه الحالة (حسب نوع الجهاز المختار)",
    )

    # The patient's age (years) and gender when the case was registered.
    # Required by the app's New Case screen but not here: cases created before
    # these fields, and by app versions up to 0.1.9, don't have them (NULL).
    age = models.PositiveSmallIntegerField(
        null=True, blank=True, validators=[MaxValueValidator(MAX_PATIENT_AGE)],
        help_text="Age in years at registration (0–120)",
    )
    gender = models.CharField(max_length=10, choices=Gender.choices, null=True, blank=True)

    diagnosis_type = models.CharField(max_length=20, choices=DiagnosisType.choices)
    disease_type = models.CharField(
        max_length=20, choices=_all_disease_type_choices(), blank=True,
        help_text="نوع/تصنيف فرعي للمرض — يعتمد على diagnosis_type (انظر DISEASE_TYPE_CHOICES_BY_DIAGNOSIS)",
    )
    # Epilepsy only: list of SeizureType codes, in the order of SeizureType.
    # Optional (the doctor may not know yet); always [] for migraine.
    seizure_types = models.JSONField(
        default=list, blank=True,
        help_text="Epilepsy only: list of SeizureType codes (cases.models.SeizureType)",
    )
    status = models.CharField(
        max_length=25, choices=CaseStatus.choices, default=CaseStatus.IN_TREATMENT
    )

    # تفاصيل التشخيص السريري — تُستخدم مع الصرع والشقيقة (التشخيصان
    # الوحيدان المتاحان حالياً، لذا تنطبق عملياً على كل حالة)
    monthly_episode_count = models.PositiveIntegerField(
        null=True, blank=True, help_text="عدد النوبات في الشهر"
    )
    episode_duration_minutes = models.PositiveIntegerField(
        null=True, blank=True, help_text="متوسط مدة النوبة بالدقائق (يُخزَّن دائماً بالدقائق حتى لو أدخله الطبيب بالساعات)"
    )
    symptoms = models.TextField(
        blank=True, help_text="الأعراض التي يعاني منها المريض (نص حر)"
    )
    current_medications = models.TextField(
        blank=True, help_text="الأدوية المستخدمة حالياً (نص حر)"
    )

    # العدد الإجمالي المخطط لجلسات العلاج لهذه الحالة — يحدده الطبيب.
    # يُترك فارغاً (None) إلى أن يُحدَّد؛ عندها تُحسب "الجلسات المتبقية"
    # للمريض كـ (total_sessions_planned - عدد الجلسات المسجَّلة فعلياً).
    total_sessions_planned = models.PositiveIntegerField(
        null=True, blank=True, help_text="العدد الإجمالي المخطط لجلسات العلاج"
    )

    initial_evaluation = models.TextField(
        blank=True, help_text="ملاحظات التقييم الأولي من الطبيب"
    )
    treatment_plan = models.TextField(blank=True)

    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        ordering = ["-created_at", "-id"]
        # قواعد العمل على مستوى قاعدة البيانات (خط الدفاع الأخير ضد
        # الطلبات المتزامنة التي تتجاوز فحص الـ serializer):
        # - حالة واحدة غير مغلقة لكل مريض.
        # - الجهاز مرتبط بحالة واحدة غير مغلقة على الأكثر. عند إرجاع الجهاز
        #   تُغلق الحالة فيصبح الجهاز متاحاً لأي مريض آخر، وتبقى الحالة
        #   المغلقة (بجلساتها وتقييماتها وتقاريرها) مرتبطة به كسجل تاريخي.
        constraints = [
            models.UniqueConstraint(
                fields=["patient"],
                condition=~models.Q(status="closed"),
                name="one_active_case_per_patient",
            ),
            models.UniqueConstraint(
                fields=["device"],
                condition=models.Q(device__isnull=False) & ~models.Q(status="closed"),
                name="one_case_per_device",
            ),
        ]
        indexes = [
            # فحص "حالة نشطة واحدة" وقائمة حالات المريض
            models.Index(fields=["patient", "status"], name="case_patient_status_idx"),
        ]

    def clean(self):
        """The CaseSerializer business rules, for the Django admin (ModelForms
        call this; the API does not): one active case per patient, one active
        case per device, disease type / seizure types matching the diagnosis.
        Errors are per field, so the admin shows them on the form instead of
        failing on the database constraints."""
        super().clean()
        errors = {}
        types = self.seizure_types
        if types in (None, ""):
            self.seizure_types = types = []
        if not isinstance(types, list) or any(t not in SeizureType.values for t in types):
            errors["seizure_types"] = "Use a list of SeizureType codes."
        elif len(set(types)) != len(types):
            errors["seizure_types"] = "Each seizure type can be selected only once."
        elif types and self.diagnosis_type != DiagnosisType.EPILEPSY:
            errors["seizure_types"] = "Seizure types can only be set for epilepsy cases."

        if self.disease_type and self.diagnosis_type:
            allowed = dict(DISEASE_TYPE_CHOICES_BY_DIAGNOSIS.get(self.diagnosis_type, []))
            if self.disease_type not in allowed:
                errors["disease_type"] = (
                    f"\"{self.get_disease_type_display()}\" is not a type of {self.get_diagnosis_type_display()}."
                )

        if self.status != CaseStatus.CLOSED:
            active = Case.objects.exclude(status=CaseStatus.CLOSED)
            if self.pk:
                active = active.exclude(pk=self.pk)
            if self.patient_id:
                other = active.filter(patient_id=self.patient_id).first()
                if other:
                    errors["patient"] = (
                        f"This patient already has an active case (#{other.pk}). "
                        "Close that case first (one active case per patient)."
                    )
            if self.device_id:
                other = active.filter(device_id=self.device_id).select_related("patient").first()
                if other:
                    errors["device"] = (
                        f"This device is linked to active case #{other.pk} ({other.patient.username}). "
                        "Close that case or choose another device (one device per active case)."
                    )
        if errors:
            raise ValidationError(errors)

    def __str__(self) -> str:
        return f"Case #{self.pk} - {self.patient} ({self.get_diagnosis_type_display()})"


# ---------------------------------------------------------------------------
# تسجيل النوبات عند حدوثها (بديل التقرير الأسبوعي الإلزامي)
# ---------------------------------------------------------------------------

# حدود المدة لكل تشخيص (بالثواني): الشقيقة بالساعات (فوق 72 ساعة حالة
# سريرية مختلفة)، والصرع بالثواني/الدقائق.
MAX_ATTACK_DURATION_SECONDS = {
    DiagnosisType.MIGRAINE: 72 * 3600,
    DiagnosisType.EPILEPSY: 60 * 60,
}
# أقدم يوم يُقبل تسجيل نوبة فيه: اليوم ناقص 7 أيام (بأيام بغداد الكاملة)
ATTACK_MAX_DAYS_BACK = 7
# سماحية فرق الساعة بين جهاز المريض والسيرفر
ATTACK_FUTURE_TOLERANCE = timedelta(minutes=5)
# المريض يقدر يحذف نوبة سجّلها بالخطأ خلال هذه المدة من التسجيل
ATTACK_DELETE_WINDOW = timedelta(hours=24)
# طلب مطابق تماماً لنوبة حُفظت قبل أقل من هذه المدة = ضغطة مكررة
ATTACK_DUPLICATE_WINDOW = timedelta(seconds=60)


class AttackEvent(models.Model):
    """
    نوبة واحدة يسجّلها المريض بنفسه (زر "تسجيل نوبة"). عدد النوبات لأي
    فترة = عدد السجلات فيها.

    - occurred_at: وقت بداية النوبة. إن اختار المريض جزءاً تقريبياً من
      اليوم (صباحاً/ظهراً/...) يُخزَّن وقت ممثِّل لذلك الجزء مع
      time_is_approximate=True.
    - severity: 1–10 للشقيقة فقط (إلزامي)، وفارغ دائماً للصرع.
    - التسجيل المتأخر يُحسب من الفرق بين created_at و occurred_at.
    """

    case = models.ForeignKey(Case, on_delete=models.CASCADE, related_name="attack_events")
    occurred_at = models.DateTimeField(help_text="وقت بداية النوبة")
    time_is_approximate = models.BooleanField(
        default=False, help_text="الوقت تقريبي (جزء من اليوم) وليس دقيقاً"
    )
    duration_seconds = models.PositiveIntegerField(help_text="مدة النوبة بالثواني")
    severity = models.PositiveSmallIntegerField(
        null=True, blank=True, help_text="شدة النوبة 1–10 (الشقيقة فقط)"
    )
    took_medication = models.BooleanField(help_text="هل أخذ المريض دواءً للنوبة")
    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ["-occurred_at", "-id"]
        indexes = [
            models.Index(fields=["case", "occurred_at"], name="attack_case_occurred_idx"),
        ]

    def clean(self):
        """AttackEventSerializer's severity and duration rules, for the Django
        admin (correcting data keeps the same limits)."""
        super().clean()
        if self.case_id is None:
            return
        errors = {}
        diagnosis = self.case.diagnosis_type
        if diagnosis == DiagnosisType.MIGRAINE:
            if self.severity is None or not 1 <= self.severity <= 10:
                errors["severity"] = "Severity (1–10) is required for migraine attacks."
        elif self.severity is not None:
            errors["severity"] = "Severity is recorded for migraine attacks only; leave it empty."
        max_duration = MAX_ATTACK_DURATION_SECONDS.get(diagnosis)
        if self.duration_seconds is not None and max_duration is not None:
            if not 1 <= self.duration_seconds <= max_duration:
                errors["duration_seconds"] = f"Duration must be between 1 and {max_duration} seconds."
        if errors:
            raise ValidationError(errors)

    def __str__(self) -> str:
        if self.occurred_at is None:
            return f"Attack on Case #{self.case_id}"
        return f"Attack on Case #{self.case_id} @ {self.occurred_at:%Y-%m-%d %H:%M}"


class AttackLogConfirmation(models.Model):
    """
    تأكيد أسبوعي خفيف (غير إلزامي) من المريض: "هل كانت لديك نوبات لم
    تسجّلها؟". التأكيد يغطي الأيام السبعة الكاملة التي تسبق يوم التأكيد
    (بتوقيت بغداد) — وهي بالضبط الأيام التي ما زال يُسمح بتسجيل نوبات
    فيها. had_unlogged=False: أكد عدم وجود نوبات غير مسجّلة.
    had_unlogged=True: أجاب "نعم" وسجّلها ثم أنهى.

    بهذا تستطيع شاشة الإحصائيات التفريق بين أسبوع بلا نوبات مؤكَّد
    وأسبوع بلا نوبات غير مؤكَّد.
    """

    case = models.ForeignKey(
        Case, on_delete=models.CASCADE, related_name="attack_log_confirmations"
    )
    had_unlogged = models.BooleanField()
    confirmed_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ["-confirmed_at", "-id"]

    def __str__(self) -> str:
        return f"Attack-log confirmation for Case #{self.case_id} @ {self.confirmed_at:%Y-%m-%d}"
