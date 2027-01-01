import uuid

from django.conf import settings
from django.contrib.auth import get_user_model
from django.core.exceptions import ValidationError
from django.db import models, transaction


class Clinic(models.Model):
    """العيادة أو المركز الطبي الذي يستخدم الجهاز/الأجهزة."""

    name = models.CharField(max_length=150)
    address = models.CharField(max_length=255, blank=True)
    phone_number = models.CharField(max_length=20, blank=True)
    contact_person = models.CharField(
        max_length=100, blank=True, help_text="اسم الشخص المسؤول في العيادة"
    )

    # Supervising engineers of this clinic (none, one or several). Each of them
    # may reply to its patients and is notified of their messages. Read them
    # with engineers(), which keeps the assignment order.
    responsible_engineers = models.ManyToManyField(
        settings.AUTH_USER_MODEL,
        blank=True,
        related_name="supervised_clinics",
        limit_choices_to={"role": "engineer"},
        verbose_name="supervising engineers",
    )

    created_at = models.DateTimeField(auto_now_add=True)

    def __str__(self) -> str:
        return self.name

    def engineers(self) -> list:
        """Supervising engineers, first assigned first. The first one is what
        the API returns in the single-engineer fields that app versions up to
        0.1.9 read."""
        if "responsible_engineers" in getattr(self, "_prefetched_objects_cache", {}):
            return list(self.responsible_engineers.all())  # engineers_prefetch(): ordered
        return list(_in_assignment_order(self.responsible_engineers.all()))

    def set_engineers(self, engineers) -> None:
        """Replace the supervising engineers; the given order is kept."""
        engineers = list(dict.fromkeys(engineers))
        if engineers == self.engineers():
            return
        with transaction.atomic():
            self.responsible_engineers.clear()
            for engineer in engineers:  # one by one: add(*many) doesn't keep the order
                self.responsible_engineers.add(engineer)


def _in_assignment_order(engineers):
    # The link table is already joined by the relation (same table name Django
    # itself relies on in prefetch_related); its id grows with each assignment.
    return engineers.extra(order_by=[f"{Clinic.responsible_engineers.through._meta.db_table}.id"])


def engineers_prefetch(path="responsible_engineers"):
    """prefetch_related() argument for lists that call Clinic.engineers();
    path: the lookup to Clinic.responsible_engineers from the queryset's model."""
    return models.Prefetch(path, queryset=_in_assignment_order(get_user_model().objects.all()))


def engineers_of_device(device) -> list:
    """Supervising engineers of the device's clinic; [] without a device, a
    clinic or an engineer."""
    clinic = device.clinic if device else None
    return clinic.engineers() if clinic else []


def default_treats() -> list[str]:
    """The diagnoses of every device type from before this field, and of a
    device without a type (DiagnosisType values, cases/models.py)."""
    return ["migraine", "epilepsy"]


class DeviceType(models.Model):
    """
    نوع الجهاز العلاجي (مثال: النوع A، النوع B، النوع C).
    مصمم كجدول منفصل (وليس enum ثابت بالكود) حتى يمكن إضافة
    أنواع جديدة مستقبلاً من لوحة admin مباشرة بدون تعديل الكود.

    setup_schema: تعريف مرن (JSON) لشكل حقول "إعدادات الجهاز" الخاصة
    بهذا النوع. يبقى فارغًا {} إلى أن تُحدَّد الحقول التفصيلية لاحقًا؛
    عندها يمكن تعبئته دون أي تعديل على البنية (migration) من جديد.
    مثال مستقبلي:
        {
          "fields": [
            {"key": "intensity", "label": "شدة الجلسة", "type": "number"},
            {"key": "mode", "label": "نمط التشغيل", "type": "choice",
             "choices": ["A", "B"]}
          ]
        }
    """

    name = models.CharField(max_length=100, unique=True, help_text="اسم/رمز نوع الجهاز، مثال: النوع A")
    description = models.TextField(blank=True)
    setup_schema = models.JSONField(
        default=dict,
        blank=True,
        help_text="تعريف مرن لحقول إعداد هذا النوع، يُملأ لاحقًا بعد تحديد الحقول",
    )
    is_active = models.BooleanField(
        default=True, help_text="لإخفاء نوع قديم دون حذفه إذا توقف استخدامه"
    )

    # The diagnoses this type is for: only its devices can be chosen for a case.
    # db_default: the previous code can still insert types after the migration.
    treats = models.JSONField(
        default=default_treats, db_default=models.Value(default_treats(), models.JSONField()),
        help_text="The diagnoses this device type treats. Doctors can choose its devices only for these.",
    )

    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    def __str__(self) -> str:
        return self.name

    def clean(self):
        super().clean()
        error = treats_error(self.treats)
        if error:
            raise ValidationError({"treats": error})


def treats_error(value) -> str | None:
    """What is wrong with a DeviceType.treats value (API and admin)."""
    from cases.models import DiagnosisType  # imports this module

    if not isinstance(value, list) or not value or any(code not in DiagnosisType.values for code in value):
        return "Select at least one diagnosis from the list."
    return "Each diagnosis can be selected only once." if len(set(value)) != len(value) else None


class DeviceStatus(models.TextChoices):
    ACTIVE = "active", "Active"
    MAINTENANCE = "maintenance", "Under Maintenance"
    INACTIVE = "inactive", "Inactive"


class Device(models.Model):
    """
    جهاز علاجي فعلي (للشقيقة/الصرع) مُسلَّم لعيادة معيّنة.
    serial_number يجب أن يكون فريدًا لتتبع كل جهاز بدقة.
    """

    id = models.UUIDField(primary_key=True, default=uuid.uuid4, editable=False)
    serial_number = models.CharField(max_length=50, unique=True)

    # نوع الجهاز — يحدد شكل نافذة الإعدادات في التطبيق عند إنشاء Case
    device_type = models.ForeignKey(
        DeviceType,
        on_delete=models.PROTECT,
        null=True,
        blank=True,
        related_name="devices",
        help_text="نوع الجهاز، يحدد شكل حقول الإعداد الخاصة به",
    )

    clinic = models.ForeignKey(
        Clinic, on_delete=models.SET_NULL, null=True, blank=True, related_name="devices"
    )
    status = models.CharField(
        max_length=20, choices=DeviceStatus.choices, default=DeviceStatus.ACTIVE
    )

    installed_at = models.DateField(null=True, blank=True)
    last_maintenance_at = models.DateField(null=True, blank=True)

    created_at = models.DateTimeField(auto_now_add=True)
    updated_at = models.DateTimeField(auto_now=True)

    def __str__(self) -> str:
        return self.serial_number

    @property
    def treats(self) -> list[str]:
        return self.device_type.treats if self.device_type else default_treats()