from datetime import timedelta

from django.db import transaction
from django.utils import timezone
from rest_framework import serializers

from accounts.models import UserRole
from devices.models import engineers_of_device
from devices.serializers import engineer_fields

from .attack_types import (
    COLOR_KEYS, MAX_PATIENT_DESCRIPTION, MAX_SEIZURE_TYPES, REMOVED_COLOR, assign_colors, by_severity, case_type_codes,
    keep_descriptions, without_black,
)
from .app_support import for_old_app, is_supported, require_support
from .diagnoses import diagnosis_of, registered
from .models import (
    ATTACK_DUPLICATE_WINDOW,
    ATTACK_FUTURE_TOLERANCE,
    ATTACK_MAX_DAYS_BACK,
    MAX_ATTACK_DURATION_SECONDS,
    AttackEvent,
    AttackLogConfirmation,
    BLACK_REMOVED,
    Case,
    CaseStatus,
    CaseVisit,
    DiagnosisType,
    DISEASE_TYPE_CHOICES_BY_DIAGNOSIS,
    NO_ATTACKS,
    NOT_EPILEPSY,
    SEIZURE_TYPE_REQUIRED,
    SeizureType,
    TOO_MANY_SEIZURE_TYPES,
    device_error,
    diagnosis_change_error,
    removed_types_error,
    seizure_type_colors_error,
)


class SeizureTypeColorSerializer(serializers.Serializer):
    """One seizure type of a case, the color the doctor gave it and what the
    patient reads next to that color. Reading: no patient_description = none.
    Writing: left out = unchanged, "" = removed (keep_descriptions)."""

    code = serializers.ChoiceField(choices=SeizureType.choices)
    color = serializers.ChoiceField(choices=COLOR_KEYS)
    patient_description = serializers.CharField(
        max_length=MAX_PATIENT_DESCRIPTION, allow_blank=True, required=False,
    )


class SeizureTypeColorsField(serializers.ListField):
    """Case.seizure_type_colors. App versions up to 0.1.19 can still send the
    removed color black. It is rejected, not replaced: that would move every
    color below it, and the patient has learned those. The exception is a
    screen that was open since before migration 0027 and sends the case as it
    was then: the result is what is stored already, so nothing changes."""

    child = SeizureTypeColorSerializer()

    def to_internal_value(self, data):
        if isinstance(data, list) and any(isinstance(i, dict) and i.get("color") == REMOVED_COLOR for i in data):
            try:
                data = without_black(data)
                unchanged = self._colors(data) == self._colors(self.parent.instance.seizure_type_colors)
            except (AttributeError, KeyError, TypeError, ValueError):  # a new case, or not a valid list
                unchanged = False
            if not unchanged:
                raise serializers.ValidationError([BLACK_REMOVED])
        return super().to_internal_value(data)

    @staticmethod
    def _colors(type_colors):
        return {item["code"]: item["color"] for item in type_colors}


class CaseSerializer(serializers.ModelSerializer):
    patient_name = serializers.SerializerMethodField()
    doctor_name = serializers.SerializerMethodField()
    device_type_name = serializers.CharField(
        source="device.device_type.name", read_only=True
    )
    # للعرض في ملخص الحالة (الطبيب/المهندس): رقم الجهاز وعيادته
    device_serial_number = serializers.CharField(
        source="device.serial_number", read_only=True, default=None
    )
    clinic_name = serializers.CharField(source="device.clinic.name", read_only=True, default=None)
    # Supervising engineers of the clinic of the case's device, for display
    # ([] without a device, clinic or engineer). responsible_engineer_name: the
    # first of them, for app versions up to 0.1.9.
    responsible_engineer_names = serializers.SerializerMethodField()
    responsible_engineer_name = serializers.SerializerMethodField()
    # الجلسات المكتملة فعلياً (تُحسب من TreatmentSession المرتبطة بالحالة)،
    # والجلسات المتبقية إذا كان total_sessions_planned محدداً.
    completed_sessions_count = serializers.SerializerMethodField()
    remaining_sessions_count = serializers.SerializerMethodField()
    # Epilepsy only, at least one: [{"code", "color", "patient_description"}], most severe color first.
    # The other rules (no type or color twice, ...) are in validate().
    seizure_type_colors = SeizureTypeColorsField(allow_empty=True, required=False)
    # Without the colors, for app versions up to 0.1.16. Reading: the codes,
    # most severe first. Writing: types the case already has keep their color
    # and new ones get the first free color (assign_colors); the order sent has
    # no meaning any more. Ignored when seizure_type_colors is sent too.
    seizure_types = serializers.ListField(
        child=serializers.ChoiceField(choices=SeizureType.choices),
        allow_empty=True, required=False,
    )
    # Display labels, same order (labels live only in SeizureType)
    seizure_type_labels = serializers.SerializerMethodField()

    class Meta:
        model = Case
        fields = [
            "id",
            "patient",
            "patient_name",
            "doctor",
            "doctor_name",
            "responsible_engineer_names",
            "responsible_engineer_name",
            "device",
            "device_type_name",
            "device_serial_number",
            "clinic_name",
            "device_setup_parameters",
            "age",
            "gender",
            "diagnosis_type",
            "disease_type",
            "seizure_type_colors",
            "seizure_types",
            "seizure_type_labels",
            "status",
            "monthly_episode_count",
            "episode_duration_minutes",
            "symptoms",
            "current_medications",
            "total_sessions_planned",
            "completed_sessions_count",
            "remaining_sessions_count",
            "initial_evaluation",
            "treatment_plan",
            "created_at",
            "updated_at",
        ]
        read_only_fields = ["id", "created_at", "updated_at"]

    def get_fields(self):
        """Plus one nested object per diagnosis with fields of its own ("pnp"),
        null on the cases of every other diagnosis."""
        fields = super().get_fields()
        for diagnosis in registered().values():
            fields[diagnosis.details_key] = diagnosis.details_serializer()
        return fields

    def get_patient_name(self, obj):
        # fallback لليوزرنيم لو first_name/last_name فاضيين
        return obj.patient.get_full_name() or obj.patient.username

    def get_doctor_name(self, obj):
        if not obj.doctor:
            return None
        return obj.doctor.get_full_name() or obj.doctor.username

    def get_seizure_type_labels(self, obj):
        labels = dict(SeizureType.choices)
        return [labels.get(item["code"], item["code"]) for item in by_severity(obj.seizure_type_colors)]

    def to_representation(self, obj):
        data = super().to_representation(obj)
        data["seizure_types"] = [item["code"] for item in by_severity(obj.seizure_type_colors)]
        request = self.context.get("request")
        if request is not None and not is_supported(request, obj.diagnosis_type):
            return for_old_app(data)
        return data

    def validate_gender(self, value):
        # "" and null both mean "not recorded": stored as NULL only
        return value or None

    def validate_seizure_types(self, value):
        if len(set(value)) != len(value):
            raise serializers.ValidationError("Each seizure type can be selected only once.")
        if len(value) > MAX_SEIZURE_TYPES:
            raise serializers.ValidationError(TOO_MANY_SEIZURE_TYPES)
        return value

    def get_responsible_engineer_names(self, obj):
        return engineer_fields(engineers_of_device(obj.device))["responsible_engineer_names"]

    def get_responsible_engineer_name(self, obj):
        return engineer_fields(engineers_of_device(obj.device))["responsible_engineer_name"]

    def _sessions_count(self, obj):
        # sessions_count محسوبة مسبقاً في CaseViewSet.get_queryset (annotate)؛
        # الاستعلام المنفصل فقط لنسخة لم تمر عليه (مثل رد الإنشاء).
        count = getattr(obj, "sessions_count", None)
        return obj.sessions.count() if count is None else count

    def get_completed_sessions_count(self, obj):
        return self._sessions_count(obj)

    def get_remaining_sessions_count(self, obj):
        if obj.total_sessions_planned is None:
            return None
        remaining = obj.total_sessions_planned - self._sessions_count(obj)
        return max(remaining, 0)

    def validate(self, attrs):
        """
        المريض لا يصل هنا إطلاقاً (الحالة للقراءة فقط عنده — راجع
        CaseViewSet.get_permissions). القواعد هنا للطبيب والمهندس:

        1. لا يمكن نقل حالة موجودة إلى مريض آخر.
        2. الطبيب ينشئ الحالات لنفسه فقط ولا يغيّر طبيب الحالة.
        3. حالة واحدة غير مغلقة لكل مريض — عند الإنشاء، وعند إعادة فتح
           حالة مغلقة. لو صار للمريض حالتان نشطتان بجهازين مختلفين،
           تُسجَّل جلساته أحياناً على هذا الجهاز وأحياناً على ذاك.
        4. جهاز واحد لكل مريض: الجهاز المرتبط بحالة أخرى غير مغلقة لا
           يُقبل. الحالة المغلقة (جهاز مُرجَع) لا تحجز الجهاز، وإعادة فتحها
           تُرفض إن صار جهازها مرتبطاً بحالة نشطة أخرى.
        5. disease_type (إن أُرسل) يجب أن ينتمي فعلاً لأنواع تشخيص
           الحالة (diagnosis_type). راجع DISEASE_TYPE_CHOICES_BY_DIAGNOSIS.

        القواعد 3 و4 مدعومة أيضاً بقيود في قاعدة البيانات (Case.Meta)
        تلتقط الطلبات المتزامنة التي تتجاوز هذا الفحص.
        """
        request = self.context.get("request")
        user = getattr(request, "user", None)

        if self.instance is not None and "patient" in attrs:
            if attrs["patient"] != self.instance.patient:
                raise serializers.ValidationError(
                    {"patient": "لا يمكن نقل الحالة إلى مريض آخر."}
                )

        if getattr(user, "role", None) == UserRole.DOCTOR:
            current_doctor = self.instance.doctor if self.instance else user
            if "doctor" in attrs and attrs["doctor"] not in (None, current_doctor):
                raise serializers.ValidationError(
                    {"doctor": "لا يمكنك إسناد الحالة لطبيب آخر."}
                )
            if self.instance is None:
                attrs["doctor"] = user

        patient = attrs.get("patient", getattr(self.instance, "patient", None))
        status = attrs.get("status", getattr(self.instance, "status", CaseStatus.IN_TREATMENT))
        if patient is not None and status != CaseStatus.CLOSED:
            other_active = Case.objects.filter(patient=patient).exclude(status=CaseStatus.CLOSED)
            if self.instance is not None:
                other_active = other_active.exclude(pk=self.instance.pk)
            if other_active.exists():
                raise serializers.ValidationError(
                    "هذا المريض لديه حالة نشطة بالفعل. أغلق حالته "
                    "الحالية (status=closed) أولاً قبل إنشاء أو إعادة "
                    "فتح حالة أخرى له."
                )

        device = attrs.get("device", getattr(self.instance, "device", None))
        if device is not None and status != CaseStatus.CLOSED:
            taken = Case.objects.filter(device=device).exclude(status=CaseStatus.CLOSED)
            if self.instance is not None:
                taken = taken.exclude(pk=self.instance.pk)
            if taken.exists():
                reopening = (
                    self.instance is not None
                    and self.instance.status == CaseStatus.CLOSED
                    and "device" not in attrs
                )
                if reopening:
                    raise serializers.ValidationError(
                        {"device": (
                            f"لا يمكن إعادة فتح الحالة: جهازها ({device.serial_number}) "
                            "مرتبط الآن بحالة نشطة لمريض آخر. اختر جهازاً آخر "
                            "أو أعد فتحها بدون جهاز."
                        )}
                    )
                raise serializers.ValidationError(
                    {"device": "هذا الجهاز مرتبط بحالة نشطة أخرى (جهاز واحد لكل مريض)."}
                )

        # 6. Seizure types: epilepsy only. Sent non-empty for another diagnosis
        #    = error. Changing the diagnosis away from epilepsy without sending
        #    them clears the stored ones.
        codes = attrs.pop("seizure_types", None)
        diagnosis = attrs.get("diagnosis_type", getattr(self.instance, "diagnosis_type", None))
        if diagnosis != DiagnosisType.EPILEPSY:
            if codes:
                raise serializers.ValidationError({"seizure_types": NOT_EPILEPSY})
            attrs.setdefault("seizure_type_colors", [])
        elif codes is not None and "seizure_type_colors" not in attrs:
            attrs["seizure_type_colors"] = assign_colors(codes, getattr(self.instance, "seizure_type_colors", None))
        if "seizure_type_colors" in attrs:
            attrs["seizure_type_colors"] = keep_descriptions(
                attrs["seizure_type_colors"], getattr(self.instance, "seizure_type_colors", None),
            )
            problem = seizure_type_colors_error(attrs["seizure_type_colors"], diagnosis)
            if not problem and diagnosis == DiagnosisType.EPILEPSY and attrs["seizure_type_colors"]:
                problem = removed_types_error(getattr(self.instance, "pk", None), attrs["seizure_type_colors"])
            if problem:
                raise serializers.ValidationError({"seizure_type_colors": problem})

        # 7. An epilepsy case has at least one type. An older case without any
        #    can still be changed otherwise (e.g. closed) without them.
        if diagnosis == DiagnosisType.EPILEPSY and (
            self.instance is None or "seizure_type_colors" in attrs or "diagnosis_type" in attrs
        ) and not attrs.get("seizure_type_colors", getattr(self.instance, "seizure_type_colors", None)):
            raise serializers.ValidationError({"seizure_type_colors": SEIZURE_TYPE_REQUIRED})

        disease_type = attrs.get("disease_type")
        if disease_type:
            diagnosis_type = attrs.get(
                "diagnosis_type",
                getattr(self.instance, "diagnosis_type", None),
            )
            allowed = dict(DISEASE_TYPE_CHOICES_BY_DIAGNOSIS.get(diagnosis_type, []))
            if disease_type not in allowed:
                raise serializers.ValidationError(
                    {
                        "disease_type": (
                            f'"{disease_type}" غير صالح لتشخيص "{diagnosis_type}".'
                        )
                    }
                )
        return self._validate_diagnosis(attrs, diagnosis)

    def _validate_diagnosis(self, attrs, diagnosis_type):
        """7. What the diagnosis itself requires (cases/diagnoses.py), its own
        record included, and a device that treats it."""
        case = self.instance
        request = self.context.get("request")
        if request is not None:
            require_support(request, diagnosis_type)
        change_error = diagnosis_change_error(case and case.diagnosis_type, diagnosis_type)
        if change_error:
            raise serializers.ValidationError({"diagnosis_type": change_error})

        # Checked when chosen: a type whose diagnoses change later keeps its cases
        if case is None or {"device", "diagnosis_type"} & attrs.keys():
            device = attrs.get("device", getattr(case, "device", None))
            if case is None or (device, diagnosis_type) != (case.device, case.diagnosis_type):
                wrong_device = device_error(device, diagnosis_type)
                if wrong_device:
                    raise serializers.ValidationError({"device": wrong_device})

        diagnosis = diagnosis_of(diagnosis_type)
        values = {f.name: getattr(case, f.attname, None) for f in Case._meta.concrete_fields} | attrs
        errors = diagnosis.case_errors(values, case)
        for other in registered().values():
            sent = attrs.get(other.details_relation)
            if other is not diagnosis:
                attrs.pop(other.details_relation, None)
                if sent:
                    errors[other.details_key] = "Only for cases of that diagnosis."
            elif sent or case is None or "disease_type" in attrs:
                stored = getattr(case, other.details_relation, None) if case else None
                blank = Case._meta.get_field(other.details_relation).related_model()
                details_errors = other.details_errors((stored or blank).values() | (sent or {}), values["disease_type"])
                if details_errors:
                    errors[other.details_key] = details_errors
        if errors:
            raise serializers.ValidationError(errors)
        return attrs

    def create(self, validated_data):
        return self._save_details(validated_data, super().create)

    def update(self, instance, validated_data):
        return self._save_details(validated_data, lambda data: super(CaseSerializer, self).update(instance, data))

    @staticmethod
    def _save_details(validated_data, save):
        """Saves the case, then the record of its diagnosis when one was sent."""
        records = {d.details_relation: validated_data.pop(d.details_relation, None) for d in registered().values()}
        with transaction.atomic():
            case = save(validated_data)
            for relation, details in records.items():
                if not details:  # validate() left only the one of this diagnosis
                    continue
                record = getattr(case, relation, None) or Case._meta.get_field(relation).related_model(case=case)
                for field, value in details.items():
                    setattr(record, field, value)
                record.save()
        return case


class AttackEventSerializer(serializers.ModelSerializer):
    """
    نوبة واحدة — ينشئها المريض لحالته فقط. القواعد (كلها بالسيرفر):
    - الحالة تخص المريض وغير مغلقة.
    - occurred_at: ليس بالمستقبل (سماحية 5 دقائق)، ولا قبل (اليوم - 7
      أيام) بتوقيت بغداد، ولا قبل يوم إنشاء الحالة.
    - duration_seconds: 1 .. الحد الأقصى حسب التشخيص.
    - severity: إلزامي 1–10 للشقيقة، ومرفوض للصرع.
    - took_medication: إلزامي.
    - seizure_type: epilepsy only, one of the case's current types. Required
      unless it is an older case without any types.
    - is_milder / milder_note, sent by versions 0.1.14 and 0.1.15, are no
      longer fields here: accepted and ignored like any unknown key.
    - ضغطة مكررة (طلب مطابق خلال 60 ثانية) تُرفض — يُعاد الفحص داخل قفل
      صف الحالة في create() حتى لا يمر طلبان متزامنان.
    """

    class Meta:
        model = AttackEvent
        fields = [
            "id",
            "case",
            "occurred_at",
            "time_is_approximate",
            "duration_seconds",
            "severity",
            "took_medication",
            "seizure_type",
            "created_at",
        ]
        read_only_fields = ["id", "created_at"]
        extra_kwargs = {
            "took_medication": {"required": True},
        }

    def validate(self, attrs):
        request = self.context["request"]
        case = attrs["case"]

        if case.patient_id != request.user.id:
            raise serializers.ValidationError({"case": "لا يمكنك تسجيل نوبة لحالة لا تخصك."})
        if case.status == CaseStatus.CLOSED:
            raise serializers.ValidationError({"case": "لا يمكن تسجيل نوبة على حالة مغلقة."})
        if not diagnosis_of(case.diagnosis_type).has_attacks:
            raise serializers.ValidationError({"case": NO_ATTACKS})

        occurred_at = attrs["occurred_at"]
        now = timezone.now()
        if occurred_at > now + ATTACK_FUTURE_TOLERANCE:
            raise serializers.ValidationError({"occurred_at": "لا يمكن تسجيل نوبة بوقت في المستقبل."})
        occurred_day = timezone.localdate(occurred_at)
        if occurred_day < timezone.localdate(now) - timedelta(days=ATTACK_MAX_DAYS_BACK):
            raise serializers.ValidationError(
                {"occurred_at": f"يمكن تسجيل النوبات خلال آخر {ATTACK_MAX_DAYS_BACK} أيام فقط."}
            )
        if occurred_day < timezone.localdate(case.created_at):
            raise serializers.ValidationError({"occurred_at": "وقت النوبة قبل تاريخ تسجيل الحالة."})

        duration = attrs["duration_seconds"]
        max_duration = MAX_ATTACK_DURATION_SECONDS[case.diagnosis_type]
        if duration < 1 or duration > max_duration:
            raise serializers.ValidationError(
                {"duration_seconds": f"مدة النوبة يجب أن تكون بين 1 و {max_duration} ثانية."}
            )

        severity = attrs.get("severity")
        if case.diagnosis_type == DiagnosisType.MIGRAINE:
            if severity is None or not 1 <= severity <= 10:
                raise serializers.ValidationError({"severity": "شدة النوبة مطلوبة (من 1 إلى 10)."})
        elif severity is not None:
            raise serializers.ValidationError({"severity": "الشدة تُسجَّل لنوبات الشقيقة فقط."})

        attrs["seizure_type"] = attrs.get("seizure_type") or None
        codes = case_type_codes(case)
        if codes and not attrs["seizure_type"]:
            raise serializers.ValidationError({"seizure_type": (
                "اختر لون النوبة. إذا لم تظهر لك الألوان فأغلق هذه النافذة وسجّل النوبة من جديد، أو حدّث التطبيق."
            )})
        if attrs["seizure_type"] and attrs["seizure_type"] not in codes:
            raise serializers.ValidationError({"seizure_type": (
                "لون النوبة لم يعد ضمن الألوان التي حددها طبيبك. أغلق هذه النافذة وسجّل النوبة من جديد."
            )})
        return attrs

    def create(self, validated_data):
        case = validated_data["case"]
        with transaction.atomic():
            Case.objects.select_for_update().get(pk=case.pk)
            duplicate = AttackEvent.objects.filter(
                case=case,
                occurred_at=validated_data["occurred_at"],
                duration_seconds=validated_data["duration_seconds"],
                severity=validated_data.get("severity"),
                took_medication=validated_data["took_medication"],
                seizure_type=validated_data["seizure_type"],
                created_at__gte=timezone.now() - ATTACK_DUPLICATE_WINDOW,
            ).exists()
            if duplicate:
                raise serializers.ValidationError("تم تسجيل هذه النوبة للتو.")
            return super().create(validated_data)


class AttackLogConfirmationSerializer(serializers.ModelSerializer):
    """
    تأكيد "هل لديك نوبات لم تسجّلها؟" — المريض لحالته فقط، وتأكيد واحد
    لكل يوم (بتوقيت بغداد) لكل حالة.
    """

    class Meta:
        model = AttackLogConfirmation
        fields = ["id", "case", "had_unlogged", "confirmed_at"]
        read_only_fields = ["id", "confirmed_at"]
        extra_kwargs = {"had_unlogged": {"required": True}}

    def validate(self, attrs):
        request = self.context["request"]
        case = attrs["case"]
        if case.patient_id != request.user.id:
            raise serializers.ValidationError({"case": "لا يمكنك التأكيد لحالة لا تخصك."})
        if case.status == CaseStatus.CLOSED:
            raise serializers.ValidationError({"case": "الحالة مغلقة."})
        if not diagnosis_of(case.diagnosis_type).has_attacks:
            raise serializers.ValidationError({"case": NO_ATTACKS})
        if AttackLogConfirmation.objects.filter(
            case=case, confirmed_at__date=timezone.localdate()
        ).exists():
            raise serializers.ValidationError("تم التأكيد اليوم بالفعل.")
        return attrs


class CaseVisitSerializer(serializers.ModelSerializer):
    """
    One clinic visit, written by the case's doctor (CaseVisitViewSet).
    visit_number and created_by are set by the server; the case cannot be
    changed afterwards. can_edit: the requesting doctor created this visit.
    """

    created_by_name = serializers.CharField(read_only=True)
    can_edit = serializers.SerializerMethodField()

    class Meta:
        model = CaseVisit
        fields = [
            "id",
            "case",
            "visit_number",
            "visit_date",
            *CaseVisit.TEXT_FIELDS,
            "created_by",
            "created_by_name",
            "can_edit",
            "created_at",
            "updated_at",
        ]
        read_only_fields = ["id", "visit_number", "created_by", "created_at", "updated_at"]

    def get_can_edit(self, obj):
        user = self.context["request"].user
        return user.role == UserRole.DOCTOR and obj.created_by_id == user.pk

    def validate_case(self, case):
        if self.instance is not None and case != self.instance.case:
            raise serializers.ValidationError("A visit cannot be moved to another case.")
        if case.doctor_id != self.context["request"].user.pk:
            raise serializers.ValidationError("You can only record visits for your own cases.")
        return case

    def validate_visit_date(self, value):
        if value > timezone.localdate():
            raise serializers.ValidationError(CaseVisit.FUTURE_MESSAGE)
        return value

    def validate(self, attrs):
        # attrs are already trimmed; a partial update keeps the stored texts
        if not any(attrs.get(f, getattr(self.instance, f, "")) for f in CaseVisit.TEXT_FIELDS):
            raise serializers.ValidationError(CaseVisit.EMPTY_MESSAGE)
        return attrs
