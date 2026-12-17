from django import template

from axon_admin.dashboard import dashboard_stats

register = template.Library()


@register.simple_tag
def axon_dashboard():
    return dashboard_stats()
