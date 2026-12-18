from django.conf import settings
from django.db import migrations, models


class Migration(migrations.Migration):
    """Several supervising engineers per clinic, step 1 of 3: add the new
    relation next to the old single-engineer column (0005 copies, 0006 drops)."""

    dependencies = [
        ("devices", "0003_remove_device_model_name_remove_device_notes"),
        migrations.swappable_dependency(settings.AUTH_USER_MODEL),
    ]

    operations = [
        migrations.AddField(
            model_name="clinic",
            name="responsible_engineers",
            field=models.ManyToManyField(
                blank=True, limit_choices_to={"role": "engineer"}, related_name="supervised_clinics",
                to=settings.AUTH_USER_MODEL, verbose_name="supervising engineers",
            ),
        ),
    ]
