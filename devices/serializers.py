from django.db import transaction
from rest_framework import serializers

from accounts.models import User, UserRole

from .models import Clinic, Device, DeviceType, treats_error


def engineer_fields(engineers) -> dict:
    """The supervising engineers as every endpoint returns them. The two single
    fields (first assigned engineer) are for app versions up to 0.1.9."""
    names = [e.get_full_name() or e.username for e in engineers]
    return {
        "responsible_engineers": [e.pk for e in engineers],
        "responsible_engineer_names": names,
        "responsible_engineer": engineers[0].pk if engineers else None,
        "responsible_engineer_name": names[0] if names else None,
    }


class ClinicSerializer(serializers.ModelSerializer):
    """Write responsible_engineers (list of ids). responsible_engineer (one id
    or null) is what app versions up to 0.1.9 send: they only see the first
    engineer, so it replaces or removes that one and keeps the others."""

    responsible_engineers = serializers.PrimaryKeyRelatedField(
        many=True, queryset=User.objects.filter(role=UserRole.ENGINEER), required=False, write_only=True,
    )
    responsible_engineer = serializers.PrimaryKeyRelatedField(
        queryset=User.objects.filter(role=UserRole.ENGINEER), required=False, allow_null=True, write_only=True,
    )

    class Meta:
        model = Clinic
        fields = [
            "id",
            "name",
            "address",
            "phone_number",
            "contact_person",
            "responsible_engineers",
            "responsible_engineer",
            "created_at",
        ]
        read_only_fields = ["id", "created_at"]

    def to_representation(self, obj):
        return {**super().to_representation(obj), **engineer_fields(obj.engineers())}

    def _pop_engineers(self, validated_data, current):
        """The new list of engineers, or None when the request doesn't change it."""
        many = validated_data.pop("responsible_engineers", None)
        has_single = "responsible_engineer" in validated_data
        single = validated_data.pop("responsible_engineer", None)
        if many is not None:
            return many
        if not has_single:
            return None
        if current and single == current[0]:
            return current
        return ([single] if single else []) + current[1:]

    @transaction.atomic
    def create(self, validated_data):
        engineers = self._pop_engineers(validated_data, [])
        clinic = super().create(validated_data)
        clinic.set_engineers(engineers or [])
        return clinic

    @transaction.atomic
    def update(self, instance, validated_data):
        engineers = self._pop_engineers(validated_data, instance.engineers())
        clinic = super().update(instance, validated_data)
        if engineers is not None:
            clinic.set_engineers(engineers)
        return clinic


class DeviceTypeSerializer(serializers.ModelSerializer):
    class Meta:
        model = DeviceType
        fields = [
            "id",
            "name",
            "description",
            "setup_schema",
            "is_active",
            # Not sent by app versions up to 0.1.20: unchanged, or the default
            "treats",
            "created_at",
            "updated_at",
        ]
        read_only_fields = ["id", "created_at", "updated_at"]

    def validate_treats(self, value):
        error = treats_error(value)
        if error:
            raise serializers.ValidationError(error)
        return value


class DeviceSerializer(serializers.ModelSerializer):
    clinic_name = serializers.CharField(source="clinic.name", read_only=True)
    device_type_name = serializers.CharField(source="device_type.name", read_only=True)
    # يُرسَل مع كل جهاز حتى تعرف واجهة الطبيب مباشرة أي حقول إعداد تعرض
    # عند اختيار هذا الجهاز، دون طلب إضافي منفصل لـ DeviceType
    device_type_setup_schema = serializers.JSONField(
        source="device_type.setup_schema", read_only=True
    )
    # The diagnoses it can be chosen for (DeviceType.treats)
    treats = serializers.ListField(read_only=True)
    # False إذا كان الجهاز مرتبطاً بحالة غير مغلقة (أي مع مريض حالياً)، بصرف
    # النظر عن حالة الجهاز نفسه (status). الحالات المغلقة (جهاز مُرجَع) لا
    # تُحتسب. يستثني حالة "exclude_case_id" الممرّرة من الـ view (لعرض جهاز
    # الحالة الحالية كـ "متاح" أثناء تعديلها)
    is_available = serializers.SerializerMethodField()

    def get_is_available(self, obj):
        # is_linked محسوبة في DeviceViewSet.get_queryset (مع احترام
        # ?exclude_case)؛ الاستعلام المنفصل فقط لنسخة لم تمر عليه (رد الإنشاء/التعديل).
        is_linked = getattr(obj, "is_linked", None)
        if is_linked is None:
            is_linked = obj.cases.exclude(status="closed").exists()
        return not is_linked

    class Meta:
        model = Device
        fields = [
            "id",
            "serial_number",
            "device_type",
            "device_type_name",
            "device_type_setup_schema",
            "treats",
            "clinic",
            "clinic_name",
            "status",
            "is_available",
            "installed_at",
            "last_maintenance_at",
            "created_at",
            "updated_at",
        ]
        read_only_fields = ["id", "created_at", "updated_at"]