import re

from django.db import transaction
from django.utils import timezone
from rest_framework import serializers

from cases.models import Case, CaseStatus
from cases.scoping import scoped_cases

from .models import (
    STIMULATION_CURRENT_DECIMALS,
    STIMULATION_CURRENT_MAX_DIGITS,
    STIMULATION_CURRENT_MIN,
    TreatmentSession,
)

DAILY_LIMIT_MESSAGE = "تم تسجيل الجلسة اليومية بالفعل اليوم. حاول مرة أخرى غداً."


def patient_logged_today(case) -> bool:
    """نعتمد على وقت السيرفر (created_at) وليس أي تاريخ يرسله العميل."""
    return TreatmentSession.objects.filter(
        case=case, created_at__date=timezone.localdate()
    ).exists()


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
            "duration_minutes",
            "device_parameters",
            "doctor_notes",
            "stimulation_current",
            "created_at",
        ]
        # device يُؤخذ دائماً من جهاز الحالة نفسها (case.device)، وليس من الطلب
        read_only_fields = ["id", "device", "performed_by", "created_at"]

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
        4. جلسة واحدة في اليوم فقط (زر "إنهاء الجلسة اليومية"). يُعاد
           الفحص داخل قفل في create() لمنع طلبين متزامنين.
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
        if "doctor_notes" in self.initial_data:
            raise serializers.ValidationError(
                "لا يمكن للمريض تعديل الحقول التالية: doctor_notes"
            )
        if patient_logged_today(case):
            raise serializers.ValidationError(DAILY_LIMIT_MESSAGE)
        return attrs

    def create(self, validated_data):
        # نسجّل تلقائياً من نفّذ الجلسة، وعلى أي جهاز (جهاز الحالة نفسها).
        # وقت الجلسة هو وقت السيرفر. قفل صف الحالة يجعل طلبين متزامنين
        # يمرّان واحداً تلو الآخر، فيرى الثاني جلسة الأول.
        case = validated_data["case"]
        validated_data["performed_by"] = self.context["request"].user
        validated_data["device"] = case.device
        validated_data["session_date"] = timezone.now()
        with transaction.atomic():
            Case.objects.select_for_update().get(pk=case.pk)
            if patient_logged_today(case):
                raise serializers.ValidationError(DAILY_LIMIT_MESSAGE)
            return super().create(validated_data)
