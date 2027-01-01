import re
from datetime import datetime, time, timedelta

from django.db import transaction
from django.utils import timezone
from rest_framework import serializers

from cases.app_support import require_support
from cases.diagnoses import diagnosis_of
from cases.models import Case, CaseStatus
from cases.scoping import scoped_cases

from .models import (
    STIMULATION_CURRENT_DECIMALS,
    STIMULATION_CURRENT_MAX_DIGITS,
    STIMULATION_CURRENT_MIN,
    MissedSessionAnswer,
    TreatmentSession,
)

DAILY_LIMIT_MESSAGE = "تم تسجيل الجلسة اليومية بالفعل اليوم. حاول مرة أخرى غداً."
YESTERDAY_LIMIT_MESSAGE = "جلسة يوم أمس مسجّلة بالفعل."
ONLY_YESTERDAY_MESSAGE = "يمكن تسجيل جلسة اليوم أو يوم أمس فقط."


def session_exists_on(case, day) -> bool:
    """At most one session per calendar day (Baghdad, the server's clock)."""
    return TreatmentSession.objects.filter(case=case, session_date__date=day).exists()


def yesterday():
    return timezone.localdate() - timedelta(days=1)


def can_be_logged_late(case, day) -> bool:
    """Only yesterday, not before the case was registered, on an open case."""
    return day == yesterday() and day >= timezone.localdate(case.created_at) and case.status != CaseStatus.CLOSED


def ask_about_yesterday(case) -> bool:
    """Whether the app shows "you did not record yesterday's session"."""
    day = yesterday()
    return (
        diagnosis_of(case.diagnosis_type).asks_about_yesterday
        and can_be_logged_late(case, day)
        and not session_exists_on(case, day)
        and not MissedSessionAnswer.objects.filter(case=case, day=day).exists()
    )


class PlainDecimalField(serializers.DecimalField):
    """DecimalField that takes plain numbers only: "12.5", ".5", 12.5 —
    not "1e3", "NaN" or "Infinity" (DRF's DecimalField accepts exponents)."""

    _PLAIN = re.compile(r"^\d+(\.\d*)?$|^\.\d+$")

    def to_internal_value(self, data):
        text = str(data).strip() if isinstance(data, (str, int, float)) and not isinstance(data, bool) else None
        if text is None or not self._PLAIN.match(text.lstrip("-")):
            self.fail("invalid")
        return super().to_internal_value(data)


class TreatmentSessionSerializer(serializers.ModelSerializer):
    performed_by_name = serializers.SerializerMethodField()
    # The day of the session, sent only for yesterday's session. It must be
    # today or yesterday by the server's clock: a dialog left open past
    # midnight is rejected instead of being saved on another day. session_date
    # stays ignored: every older app sends it, from the phone's clock.
    for_date = serializers.DateField(write_only=True, required=False)
    # Optional for older apps; the current app always sends it. Returned as a
    # string ("1.50", DRF default), null for sessions without a value.
    stimulation_current = PlainDecimalField(
        # No upper limit; only the column size (8 whole digits) bounds it
        max_digits=STIMULATION_CURRENT_MAX_DIGITS, decimal_places=STIMULATION_CURRENT_DECIMALS,
        required=False, allow_null=True, min_value=STIMULATION_CURRENT_MIN,
        error_messages={
            "min_value": "يجب أن يكون تيار التحفيز أكبر من صفر.",
            "max_whole_digits": "قيمة تيار التحفيز كبيرة جداً.",
            "max_digits": "قيمة تيار التحفيز كبيرة جداً.",
            "max_decimal_places": "تيار التحفيز يقبل رقمين عشريين على الأكثر.",
            "invalid": "أدخل رقماً صحيحاً لتيار التحفيز.",
        },
    )

    class Meta:
        model = TreatmentSession
        fields = [
            "id",
            "case",
            "device",
            "performed_by",
            "performed_by_name",
            "session_date",
            "for_date",
            "logged_late",
            "duration_minutes",
            "device_parameters",
            "doctor_notes",
            "stimulation_current",
            "created_at",
        ]
        # device يُؤخذ دائماً من جهاز الحالة نفسها (case.device)، وليس من الطلب
        read_only_fields = ["id", "device", "performed_by", "logged_late", "created_at"]

    def get_performed_by_name(self, obj):
        if not obj.performed_by:
            return None
        return obj.performed_by.get_full_name() or obj.performed_by.username

    def validate(self, attrs):
        """
        الإنشاء فقط (لا تعديل عبر الـ API)، والمستخدم مريض دائماً
        (TreatmentSessionViewSet.get_permissions):
        1. الحالة يجب أن تكون حالته (scoped_cases).
        2. لا جلسات على حالة مغلقة.
        3. لا يمكنه إرسال doctor_notes — هذا الحقل خاص بملاحظات الطبيب.
        4. اليوم أو يوم أمس فقط (for_date)، وجلسة واحدة لكل يوم. يُعاد
           الفحص داخل قفل في create() لمنع طلبين متزامنين.
        5. What the diagnosis requires (cases/diagnoses.py).
        """
        user = self.context["request"].user
        case = attrs.get("case")
        if case is None or not scoped_cases(user).filter(pk=case.pk).exists():
            raise serializers.ValidationError(
                {"case": "لا يمكنك تسجيل جلسة لحالة لا تخصك."}
            )
        if case.status == CaseStatus.CLOSED:
            raise serializers.ValidationError(
                {"case": "لا يمكن تسجيل جلسة على حالة مغلقة."}
            )
        require_support(self.context["request"], case.diagnosis_type)
        if "doctor_notes" in self.initial_data:
            raise serializers.ValidationError(
                "لا يمكن للمريض تعديل الحقول التالية: doctor_notes"
            )
        day = attrs.setdefault("for_date", timezone.localdate())
        if day != timezone.localdate() and not can_be_logged_late(case, day):
            raise serializers.ValidationError({"for_date": ONLY_YESTERDAY_MESSAGE})
        self._check_free(case, day)
        diagnosis, minutes = diagnosis_of(case.diagnosis_type), attrs.get("duration_minutes")
        errors = (
            diagnosis.session_errors(minutes, attrs.get("stimulation_current"))
            or diagnosis.refuse_new_session(case, minutes)
        )
        if errors:
            raise serializers.ValidationError(errors)
        return attrs

    @staticmethod
    def _check_free(case, day):
        if session_exists_on(case, day):
            raise serializers.ValidationError(
                DAILY_LIMIT_MESSAGE if day == timezone.localdate() else YESTERDAY_LIMIT_MESSAGE
            )

    def create(self, validated_data):
        # نسجّل تلقائياً من نفّذ الجلسة، وعلى أي جهاز (جهاز الحالة نفسها).
        # وقت الجلسة هو وقت السيرفر. قفل صف الحالة يجعل طلبين متزامنين
        # يمرّان واحداً تلو الآخر، فيرى الثاني جلسة الأول.
        case = validated_data["case"]
        validated_data["performed_by"] = self.context["request"].user
        validated_data["device"] = case.device
        day = validated_data.pop("for_date")
        late = day != timezone.localdate()
        validated_data["logged_late"] = late
        validated_data["session_date"] = (
            timezone.make_aware(datetime.combine(day, time(12))) if late else timezone.now()
        )
        with transaction.atomic():
            Case.objects.select_for_update().get(pk=case.pk)
            self._check_free(case, day)
            if late:  # "No" on one device, then "Yes" on another
                MissedSessionAnswer.objects.filter(case=case, day=day).delete()
            return super().create(validated_data)


class MissedSessionAnswerSerializer(serializers.Serializer):
    """POST /api/sessions/yesterday/: "No, I had no session on [day]"."""

    case = serializers.PrimaryKeyRelatedField(queryset=Case.objects.all())
    day = serializers.DateField()

    def validate(self, attrs):
        case, day = attrs["case"], attrs["day"]
        if not scoped_cases(self.context["request"].user).filter(pk=case.pk).exists():
            raise serializers.ValidationError({"case": "لا يمكنك الإجابة لحالة لا تخصك."})
        if not can_be_logged_late(case, day):
            raise serializers.ValidationError({"day": "الإجابة ممكنة عن يوم أمس فقط."})
        if session_exists_on(case, day):
            raise serializers.ValidationError(YESTERDAY_LIMIT_MESSAGE)
        return attrs

    def create(self, validated_data):
        # Answered twice (two devices): the first answer stays
        return MissedSessionAnswer.objects.get_or_create(**validated_data)[0]
