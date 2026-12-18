from django.db import migrations


def copy_to_list(apps, schema_editor):
    """Every clinic's current engineer becomes the first in its new list."""
    Clinic = apps.get_model("devices", "Clinic")
    for clinic in Clinic.objects.filter(responsible_engineer__isnull=False).order_by("pk"):
        clinic.responsible_engineers.add(clinic.responsible_engineer_id)
    # Stop (and roll back) rather than let 0006 drop the column with a loss
    for clinic in Clinic.objects.filter(responsible_engineer__isnull=False):
        if not clinic.responsible_engineers.filter(pk=clinic.responsible_engineer_id).exists():
            raise RuntimeError(f"Clinic #{clinic.pk}: engineer #{clinic.responsible_engineer_id} was not copied")


def copy_back(apps, schema_editor):
    """The old column holds one engineer: the first assigned is kept."""
    Clinic = apps.get_model("devices", "Clinic")
    Link = Clinic.responsible_engineers.through
    for clinic in Clinic.objects.all():
        first = Link.objects.filter(clinic_id=clinic.pk).order_by("pk").first()
        clinic.responsible_engineer_id = first.user_id if first else None
        clinic.save(update_fields=["responsible_engineer"])


class Migration(migrations.Migration):
    """Several supervising engineers per clinic, step 2 of 3: copy the data."""

    dependencies = [
        ("devices", "0004_clinic_responsible_engineers"),
    ]

    operations = [
        migrations.RunPython(copy_to_list, copy_back),
    ]
