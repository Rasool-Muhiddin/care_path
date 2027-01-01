from django.apps import AppConfig


class PnpConfig(AppConfig):
    default_auto_field = "django.db.models.BigAutoField"
    name = "pnp"
    verbose_name = "Peripheral neuropathy (PNP)"

    def ready(self):
        from cases.diagnoses import register
        from cases.models import DiagnosisType

        from .diagnosis import PeripheralNeuropathy

        register(DiagnosisType.PNP, PeripheralNeuropathy())
