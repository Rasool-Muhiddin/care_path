from decimal import Decimal

from django.conf import settings
from django.core.exceptions import ValidationError
from django.core.validators import MinValueValidator
from django.db import models

from cases.diagnoses import diagnosis_of
from cases.models import Case
from devices.models import Device

# Stimulation current per session, in microamps (µA): > 0, at most 2
# decimals, no upper limit (the column holds up to 8 whole digits,
# 99999999.99). The Flutter dialog uses the same rules
# (lib/features/patient/models/stimulation_current.dart).
STIMULATION_CURRENT_MIN = Decimal("0.01")
STIMULATION_CURRENT_MAX_DIGITS = 10
STIMULATION_CURRENT_DECIMALS = 2


class TreatmentSession(models.Model):
    """
    جلسة علاجية واحدة باستخدام الجهاز ضمن حالة (Case) معيّنة.
    قد تُسجَّل الجلسة من قبل الطبيب أثناء الزيارة، أو من قبل المهندس
    عند إجراء صيانة/معايرة مرتبطة بجلسة علاج.
    """

    case = models.ForeignKey(Case, on_delete=models.CASCADE, related_name="sessions")
    device = models.ForeignKey(
        Device, on_delete=models.SET_NULL, null=True, related_name="sessions"
    )

    performed_by = models.ForeignKey(
        settings.AUTH_USER_MODEL,
        on_delete=models.SET_NULL,
        null=True,
        related_name="sessions_performed",
        help_text="الطبيب أو المهندس الذي نفّذ/أشرف على الجلسة",
    )

    session_date = models.DateTimeField()
    duration_minutes = models.PositiveIntegerField(null=True, blank=True)

    # إعدادات/معايرة الجهاز أثناء الجلسة — تُترك مرنة (JSON) لأن كل جهاز
    # قد يكون له معاملات مختلفة (شدة، تردد، مدة نبضة...) دون تعديل الموديل لاحقاً
    device_parameters = models.JSONField(
        default=dict, blank=True, help_text="إعدادات الجهاز أثناء هذه الجلسة"
    )

    doctor_notes = models.TextField(blank=True)

    # Stimulation current the patient used in this session (entered on "End
    # Session"). Nullable and optional in the API so older apps that don't
    # send it can still end sessions; the current app requires it. Old
    # sessions stay null (shown as "—").
    stimulation_current = models.DecimalField(
        "Stimulation current (µA)",
        max_digits=STIMULATION_CURRENT_MAX_DIGITS, decimal_places=STIMULATION_CURRENT_DECIMALS,
        null=True, blank=True,
        validators=[MinValueValidator(STIMULATION_CURRENT_MIN)],
        help_text="Stimulation current used in this session, in microamps, µA (> 0, at most 2 decimals)",
    )

    # The patient recorded yesterday's session today. session_date is then noon
    # of that day (the real time is not known), created_at the recording time.
    logged_late = models.BooleanField(
        default=False, db_default=False,
        help_text="Recorded by the patient one day after the session (the time of day is not known)",
    )

    created_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ["-session_date", "-id"]
        indexes = [
            # One session per Baghdad day of session_date (session_exists_on)
            models.Index(fields=["case", "session_date"], name="session_case_date_idx"),
        ]

    def clean(self):
        """The limits of the diagnosis, for the Django admin."""
        super().clean()
        if self.case_id is not None:
            errors = diagnosis_of(self.case.diagnosis_type).session_errors(self.duration_minutes, self.stimulation_current)
            if errors:
                raise ValidationError(errors)

    def __str__(self) -> str:
        return f"Session {self.session_date:%Y-%m-%d} - Case #{self.case_id}"


class MissedSessionAnswer(models.Model):
    """
    The patient's "No, I had no session yesterday" for a day without a
    recorded session; the app does not ask again about that day, on any of
    the patient's devices. "Yes" is not stored here: it is the session itself
    (TreatmentSession.logged_late).
    """

    case = models.ForeignKey(Case, on_delete=models.CASCADE, related_name="missed_session_answers")
    day = models.DateField(help_text="The day without a session (Baghdad)")
    answered_at = models.DateTimeField(auto_now_add=True)

    class Meta:
        ordering = ["-day", "-id"]
        verbose_name = '"No session yesterday" answer'
        verbose_name_plural = '"No session yesterday" answers'
        constraints = [models.UniqueConstraint(fields=["case", "day"], name="unique_missed_session_answer")]

    def __str__(self) -> str:
        return f"No session on {self.day} - Case #{self.case_id}"
