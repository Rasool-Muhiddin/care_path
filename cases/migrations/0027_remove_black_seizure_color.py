from django.db import migrations, models

# Most severe first. Kept here, not imported: this must not change later.
OLD_COLORS = ("black", "red", "yellow", "blue", "green")
NEW_COLORS = OLD_COLORS[1:]


def names(types):
    return ", ".join(f"{item['color']}={item['code']}" for item in types)


def remove_black(apps, schema_editor):
    """The cases that use black: the same order of severity, colored from red
    down (black + red -> red + yellow). Descriptions stay with their type, and
    attacks store the type, so they follow it. Other cases do not change.
    update() keeps updated_at."""
    Case = apps.get_model("cases", "Case")
    cases = {
        case.pk: sorted(case.seizure_type_colors, key=lambda item: OLD_COLORS.index(item["color"]))
        for case in Case.objects.order_by("pk").only("pk", "seizure_type_colors") if case.seizure_type_colors
    }
    too_many = [pk for pk, types in cases.items() if len(types) > len(NEW_COLORS)]
    if too_many:
        # Which type to drop is the doctor's decision
        raise RuntimeError(f"Nothing was migrated. Cases with more than {len(NEW_COLORS)} seizure types: {too_many}")
    for pk, before in cases.items():
        if before[0]["color"] != "black":
            continue
        after = [{**item, "color": color} for item, color in zip(before, NEW_COLORS)]
        Case.objects.filter(pk=pk).update(
            seizure_type_colors=after, seizure_types=[item["code"] for item in after],
        )
        print(f"\n    Case {pk}: {names(before)} -> {names(after)}", end="")


class Migration(migrations.Migration):

    dependencies = [
        ("cases", "0026_seizure_type_colors"),
    ]

    operations = [
        migrations.AlterField(
            model_name="case",
            name="seizure_type_colors",
            field=models.JSONField(blank=True, db_default=models.Value([], models.JSONField()), default=list, help_text="Epilepsy only. One type per color; red is the most severe, green the least severe.", verbose_name="seizure types and colors"),
        ),
        # Back: the code before this accepts the new colors too, nothing to restore
        migrations.RunPython(remove_black, migrations.RunPython.noop),
    ]
