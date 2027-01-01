import re
from datetime import timedelta

from django.conf import settings
from django.core.exceptions import ValidationError
from django.core.validators import MaxValueValidator
from django.db import models, transaction
from django.utils import timezone

from devices.models import Device

from .attack_types import (
    COLOR_KEYS, MAX_PATIENT_DESCRIPTION, MAX_SEIZURE_TYPES, by_severity, case_type_codes,
)
from .diagnoses import diagnosis_of, registered


class DiagnosisType(models.TextChoices):
    MIGRAINE = "migraine", "Migraine"
    EPILEPSY = "epilepsy", "Epilepsy"
    PNP = "pnp", "Peripheral Neuropathy (PNP)"  # its fields and rules: the pnp app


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


class NeuropathyType(models.TextChoices):
    """The disease types of a peripheral neuropathy case."""

    DIABETIC = "diabetic", "Diabetic neuropathy"
    UREMIC = "uremic", "Uremic neuropathy (due to kidney failure)"
    CIPN = "cipn", "Chemotherapy-induced peripheral neuropathy (CIPN)"


class SeizureType(models.TextChoices):
    """Seizure types of an epilepsy case (Case.seizure_type_colors, several allowed).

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
    DiagnosisType.PNP: NeuropathyType.choices,
}


TOO_MANY_SEIZURE_TYPES = f"Select at most {MAX_SEIZURE_TYPES} seizure types (one per color)."
BLACK_REMOVED = (
    "Black is no longer available. The colors are now red, yellow, blue and green (most to least severe). "
    "Update the app, or choose another color."
)
NOT_EPILEPSY = "Seizure types can only be set for epilepsy cases."
SEIZURE_TYPE_REQUIRED = "Select at least one seizure type (required for epilepsy cases)."
DESCRIPTION_TOO_LONG = f"A description for the patient can have at most {MAX_PATIENT_DESCRIPTION} characters."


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


# Control characters (e.g. the vertical tab Word pastes as a line break) are
# not allowed in an Excel cell; tab and line breaks are.
_CONTROL_CHARACTERS = re.compile(r"[\x00-\x08\x0b\x0c\x0e-\x1f]")


def clean_free_text(text) -> str:
    """Free text as stored: trimmed, without control characters."""
    return _CONTROL_CHARACTERS.sub(" ", text or "").strip()


def clean_seizure_types(value) -> list[dict]:
    """Case.seizure_type_colors as stored: most severe first, and
    "patient_description" only where there is one."""
    cleaned = []
    for item in by_severity(value):
        # A browser form sends line breaks as two characters
        text = clean_free_text((item.get("patient_description") or "").replace("\r\n", "\n"))
        cleaned.append({
            "code": item["code"], "color": item["color"], **({"patient_description": text} if text else {}),
        })
    return cleaned


def seizure_type_colors_error(value, diagnosis_type) -> str | None:
    """What is wrong with a Case.seizure_type_colors value (API and admin)."""
    if not isinstance(value, list) or any(
        not isinstance(item, dict) or set(item) - {"patient_description"} != {"code", "color"}
        or item["code"] not in SeizureType.values or item["color"] not in COLOR_KEYS
        or not isinstance(item.get("patient_description", ""), str)
        for item in value
    ):
        return "Use a list of {code, color} with a known seizure type and color."
    if len(value) > MAX_SEIZURE_TYPES:
        return TOO_MANY_SEIZURE_TYPES
    if len({item["code"] for item in value}) != len(value):
        return "Each seizure type can be selected only once."
    if len({item["color"] for item in value}) != len(value):
        return "Each color can be used for one seizure type only."
    if value and diagnosis_type != DiagnosisType.EPILEPSY:
        return NOT_EPILEPSY
    if any(len(item.get("patient_description", "")) > MAX_PATIENT_DESCRIPTION for item in clean_seizure_types(value)):
        return DESCRIPTION_TOO_LONG
    return None


def diagnosis_change_error(before, after) -> str | None:
    """A diagnosis with fields of its own (cases/diagnoses.py) is for good: its
    record, sessions and ratings mean nothing under another one."""
    if before in (None, after) or not {before, after} & registered().keys():
        return None
    return "The diagnosis of this case cannot be changed. Close the case and create a new one."


def device_error(device, diagnosis_type) -> str | None:
    """Devices are for the diagnoses their type treats."""
    if device is None or diagnosis_type in device.treats:
        return None
    label = dict(DiagnosisType.choices).get(diagnosis_type, diagnosis_type)
    return f"Device {device.serial_number} is not for {label}. Choose a device of a type that treats it."


def removed_types_error(case_id, value) -> str | None:
    """Why the seizure types [value] cannot be saved for an epilepsy case:
    attacks with a type keep it, so the type has to stay on the case."""
    if case_id is None:
        return None
    stored = Case.objects.filter(pk=case_id).values("diagnosis_type", "seizure_type_colors").first()
    removed = {*AttackEvent.objects.filter(case_id=case_id, seizure_type__isnull=False).order_by()
               .values_list("seizure_type", flat=True)} - {item["code"] for item in value}
    if stored and stored["diagnosis_type"] == DiagnosisType.EPILEPSY:
        # A type that is already missing does not block other changes
        removed &= {item["code"] for item in stored["seizure_type_colors"] or []}
    if not removed:
        return None
    names = ", ".join(f"\"{label}\"" for code, label in SeizureType.choices if code in removed)
    return f"{names} already has recorded attacks, so it cannot be removed. Change its color instead."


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
    # Epilepsy only: [{"code": SeizureType, "color": "red",
    # "patient_description": "..."}, ...], the color the doctor gave each type
    # (cases/attack_types.py), most severe color first, and what the patient
    # reads next to that color (no key = no description). At least one for
    # epilepsy (required by clean() and the API); always [] for migraine.
    # db_default: the previous code can still insert cases after the migration.
    seizure_type_colors = models.JSONField(
        "seizure types and colors",
        default=list, db_default=models.Value([], models.JSONField()), blank=True,
        help_text="Epilepsy only. One type per color; red is the most severe, green the least severe.",
    )
    # The codes of seizure_type_colors in the same order, written by save().
    # Not read any more: kept so that the code before the colors (up to app
    # version 0.1.16) still works after a rollback.
    seizure_types = models.JSONField(default=list, blank=True, editable=False)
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
        if self.seizure_type_colors in (None, ""):
            self.seizure_type_colors = []
        types_error = seizure_type_colors_error(self.seizure_type_colors, self.diagnosis_type)
        if not types_error and self.diagnosis_type == DiagnosisType.EPILEPSY:
            types_error = (
                removed_types_error(self.pk, self.seizure_type_colors) if self.seizure_type_colors
                else SEIZURE_TYPE_REQUIRED
            )
        if types_error:
            errors["seizure_type_colors"] = types_error

        if self.disease_type and self.diagnosis_type:
            allowed = dict(DISEASE_TYPE_CHOICES_BY_DIAGNOSIS.get(self.diagnosis_type, []))
            if self.disease_type not in allowed:
                errors["disease_type"] = (
                    f"\"{self.get_disease_type_display()}\" is not a type of {self.get_diagnosis_type_display()}."
                )

        stored = Case.objects.filter(pk=self.pk).first() if self.pk else None
        change_error = diagnosis_change_error(stored and stored.diagnosis_type, self.diagnosis_type)
        if change_error:
            errors["diagnosis_type"] = change_error
        elif self.diagnosis_type:
            values = {f.name: getattr(self, f.attname) for f in self._meta.concrete_fields}
            errors.update(diagnosis_of(self.diagnosis_type).case_errors(values, stored))
        if stored is None or (stored.device_id, stored.diagnosis_type) != (self.device_id, self.diagnosis_type):
            wrong_device = self.diagnosis_type and device_error(self.device, self.diagnosis_type)
            if wrong_device:
                errors["device"] = wrong_device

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

    def save(self, *args, update_fields=None, **kwargs):
        self.seizure_type_colors = clean_seizure_types(self.seizure_type_colors)
        self.seizure_types = [item["code"] for item in self.seizure_type_colors]
        if update_fields is not None and "seizure_type_colors" in update_fields:
            update_fields = {*update_fields, "seizure_types"}
        super().save(*args, update_fields=update_fields, **kwargs)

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
NO_ATTACKS = "Attacks are not recorded for the diagnosis of this case."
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
    - seizure_type: epilepsy only, the type whose color the patient picked.
      Required when the case has types; NULL for migraine. Name, rank and
      color come from the case's current types (cases/attack_types.py).
    - is_milder, milder_note: history only. Answers given in app versions
      0.1.14 and 0.1.15; nothing writes or uses them any more.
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
    seizure_type = models.CharField(
        max_length=40, choices=SeizureType.choices, null=True, blank=True,
        help_text="Epilepsy only: the type the patient chose by its color (empty = unclassified)",
    )
    is_milder = models.BooleanField(
        "milder than usual", null=True, blank=True,
        help_text="The patient's answer: was this attack milder than the usual ones? (Unknown = not asked)",
    )
    milder_note = models.TextField(
        "milder attack note", blank=True,
        # db_default: code from before this field can still insert attacks
        # (between migrate and restart, or after a code rollback)
        default="", db_default="",
        help_text="Why the attack was milder, in the patient's words (optional)",
    )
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
        if not diagnosis_of(diagnosis).has_attacks:
            raise ValidationError({"case": NO_ATTACKS})
        if diagnosis == DiagnosisType.MIGRAINE:
            if self.severity is None or not 1 <= self.severity <= 10:
                errors["severity"] = "Severity (1–10) is required for migraine attacks."
        elif self.severity is not None:
            errors["severity"] = "Severity is recorded for migraine attacks only; leave it empty."
        max_duration = MAX_ATTACK_DURATION_SECONDS.get(diagnosis)
        if self.duration_seconds is not None and max_duration is not None:
            if not 1 <= self.duration_seconds <= max_duration:
                errors["duration_seconds"] = f"Duration must be between 1 and {max_duration} seconds."
        # A type that was chosen earlier and later removed from the case stays valid
        self.seizure_type = self.seizure_type or None
        codes = case_type_codes(self.case)
        if codes and not self.seizure_type:
            errors["seizure_type"] = "Choose the seizure type of this attack."
        if self.seizure_type and self.seizure_type not in codes:
            stored = AttackEvent.objects.filter(pk=self.pk, seizure_type=self.seizure_type)
            if self.pk is None or not stored.exists():
                errors["seizure_type"] = "Choose one of the seizure types of this case (epilepsy cases only)."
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


# ---------------------------------------------------------------------------
# Clinic visits (the doctor's update after each visit)
# ---------------------------------------------------------------------------

class CaseVisit(models.Model):
    """
    What the doctor recorded after one clinic visit of a case, so progress can
    be followed over several visits. Patients never see visits.

    - visit_number: 1, 2, 3... per case, set on the first save and never
      reused, even after a visit is deleted in the admin (CaseVisitCounter).
    - At least one of TEXT_FIELDS is filled (clean / CaseVisitSerializer).
    - "Latest" is the newest visit_date: a visit entered late for an earlier
      day does not become the latest one.
    """

    TEXT_FIELDS = ("current_medications", "new_symptoms", "medical_condition_changes", "side_effects")
    EMPTY_MESSAGE = "Fill in at least one of the four fields."
    FUTURE_MESSAGE = "The visit date cannot be in the future."

    case = models.ForeignKey(Case, on_delete=models.CASCADE, related_name="visits")
    visit_number = models.PositiveIntegerField(editable=False)
    visit_date = models.DateField(default=timezone.localdate)
    current_medications = models.TextField("Current Medications", blank=True)
    new_symptoms = models.TextField("New Symptoms", blank=True)
    medical_condition_changes = models.TextField("Changes in Medical Condition", blank=True)
    side_effects = models.TextField("Side Effects", blank=True)
    # NULL once the doctor's account is deleted; the visit stays with the case
    created_by = models.ForeignKey(
        settings.AUTH_USER_MODEL, on_delete=models.SET_NULL, null=True, blank=True,
        related_name="case_visits_created",
    )
    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    class Meta:
        ordering = ["-visit_date", "-visit_number"]
        constraints = [
            models.UniqueConstraint(fields=["case", "visit_number"], name="unique_visit_number_per_case"),
        ]

    @property
    def created_by_name(self) -> str:
        if self.created_by is None:
            return "Deleted user"
        return self.created_by.get_full_name() or self.created_by.username

    def clean(self):
        """CaseVisitSerializer's rules, for the Django admin."""
        super().clean()
        if self.visit_date and self.visit_date > timezone.localdate():
            raise ValidationError({"visit_date": self.FUTURE_MESSAGE})
        if not any((getattr(self, f) or "").strip() for f in self.TEXT_FIELDS):
            raise ValidationError(self.EMPTY_MESSAGE)

    def save(self, *args, **kwargs):
        for field in self.TEXT_FIELDS:
            setattr(self, field, clean_free_text(getattr(self, field)))
        if self.visit_number is not None:
            return super().save(*args, **kwargs)
        # One transaction: the counter row stays locked until the visit is
        # saved, so simultaneous requests get different numbers.
        with transaction.atomic():
            self.visit_number = CaseVisitCounter.next_number(self.case_id)
            return super().save(*args, **kwargs)

    def __str__(self) -> str:
        return f"Visit #{self.visit_number} of Case #{self.case_id}"


class CaseVisitCounter(models.Model):
    """The last visit_number given out per case. A separate row rather than a
    Case field: saving a Case writes all its fields and could put back an
    older number."""

    case = models.OneToOneField(Case, on_delete=models.CASCADE, related_name="visit_counter")
    last_number = models.PositiveIntegerField(default=0)

    @classmethod
    def next_number(cls, case_id) -> int:
        """Reserves the next number; call inside a transaction."""
        counter, _ = cls.objects.select_for_update().get_or_create(case_id=case_id)
        counter.last_number += 1
        counter.save(update_fields=["last_number"])
        return counter.last_number

    def __str__(self) -> str:
        return f"Case #{self.case_id}: last visit number {self.last_number}"
