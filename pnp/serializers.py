from django.utils import timezone
from rest_framework import serializers

from cases.models import DiagnosisType
from cases.scoping import scoped_cases
from treatments.models import TreatmentSession

from . import rules
from .models import PnpDetails, SymptomCheckIn


class PnpDetailsSerializer(serializers.ModelSerializer):
    """The "pnp" object of a case. Its rules (rules.py) need the neuropathy type
    of the case, so CaseSerializer checks them."""

    bmi = serializers.DecimalField(max_digits=5, decimal_places=1, read_only=True)
    expected_end_date = serializers.DateField(read_only=True)
    actual_end_date = serializers.DateField(read_only=True)

    class Meta:
        model = PnpDetails
        exclude = ["id", "case"]


class SymptomCheckInSerializer(serializers.ModelSerializer):
    """The patient rates the symptoms of the case once, on the day the session
    was recorded: a later answer would not describe that session."""

    session_date = serializers.DateTimeField(source="session.session_date", read_only=True)

    class Meta:
        model = SymptomCheckIn
        fields = ["id", "session", "session_date", "ratings", "created_at"]
        read_only_fields = ["id", "created_at"]
        # Checked in validate(), in the patient's language
        extra_kwargs = {"session": {"validators": []}}

    def validate(self, attrs):
        session: TreatmentSession = attrs["session"]
        case = session.case
        if not scoped_cases(self.context["request"].user).filter(pk=case.pk).exists():
            raise serializers.ValidationError({"session": "هذه الجلسة لا تخصك."})
        if case.diagnosis_type != DiagnosisType.PNP:
            raise serializers.ValidationError({"session": "Only for peripheral neuropathy cases."})
        if timezone.localdate(session.created_at) != timezone.localdate():
            raise serializers.ValidationError({"session": "يمكن تقييم الأعراض في يوم تسجيل الجلسة فقط."})
        if SymptomCheckIn.objects.filter(session=session).exists():
            raise serializers.ValidationError({"session": "تم تقييم الأعراض لهذه الجلسة بالفعل."})
        error = rules.severities_error(attrs["ratings"], allowed=case.pnp_details.symptoms)
        if error or not attrs["ratings"]:
            raise serializers.ValidationError({"ratings": "قيّم أعراضك من 1 إلى 10."})
        return attrs
