import re

from django import template
from ..labels import CONDITION_LABELS

register = template.Library()

# Only explicit source identifiers control the accent; unknown sources stay neutral.
SOURCE_STYLES = {
    'hh': 'hh', 'headhunter': 'hh', 'remotive': 'remotive',
    'trudvsem': 'trudvsem', 'jobicy': 'jobicy', 'superjob': 'superjob',
}
SALARY_PERIOD_LABELS = {'hour': 'час', 'day': 'день', 'week': 'неделю', 'month': 'месяц', 'year': 'год'}


@register.filter
def source_style(job):
    if job.get('origin') != 'api':
        return 'neutral'
    return SOURCE_STYLES.get(job.get('source_code'), 'neutral')


@register.filter
def salary_period_label(value):
    return SALARY_PERIOD_LABELS.get(value, '')


@register.filter
def condition_label(value, field):
    return CONDITION_LABELS[field].get(value, '')


@register.filter
def vacancy_plural(count):
    if 11 <= count % 100 <= 14:
        return 'вакансий'
    return {1: 'вакансия', 2: 'вакансии', 3: 'вакансии', 4: 'вакансии'}.get(count % 10, 'вакансий')


@register.filter
def experience_label(value):
    # The short label is still used as the value in existing filter URLs.
    match = re.fullmatch(r'([0-9]+) г\.', value or '')
    if not match:
        return value
    years = int(match[1])
    if 11 <= years % 100 <= 14:
        unit = 'лет'
    else:
        unit = {1: 'год', 2: 'года', 3: 'года', 4: 'года'}.get(years % 10, 'лет')
    return f'{years} {unit}'
