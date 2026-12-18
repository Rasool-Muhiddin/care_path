from django.db import migrations


class Migration(migrations.Migration):
    """Several supervising engineers per clinic, step 3 of 3: drop the old
    single-engineer column (its data was copied and checked in 0005)."""

    dependencies = [
        ("devices", "0005_copy_clinic_engineers"),
    ]

    operations = [
        migrations.RemoveField(
            model_name="clinic",
            name="responsible_engineer",
        ),
    ]
