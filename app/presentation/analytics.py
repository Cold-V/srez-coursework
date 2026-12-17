from collections import Counter, defaultdict
from decimal import Decimal, ROUND_HALF_UP
from statistics import median

from .labels import CONDITION_LABELS, FIELD_LABELS


def money(value):
    return f'{round(value):,}'.replace(',', ' ')


def salary_label(low, high, currency='RUB'):
    suffix = ' ₽' if currency == 'RUB' else f' {currency}' if currency else ' (валюта не указана)'
    if low is not None and high is not None:
        if low == high:
            return f'{money(low)}{suffix}'
        return f'{money(low)}–{money(high)}{suffix}'
    if low is not None:
        return f'от {money(low)}{suffix}'
    if high is not None:
        return f'до {money(high)}{suffix}'
    return 'Не указана'


SALARY_CURRENCIES = ('RUB', 'USD')


def salary_estimate(job):
    values = [value for value in (job['salary_min'], job['salary_max']) if value is not None]
    return Decimal(sum(values)) / len(values) if values else None


def summary(jobs):
    salaries = [value for job in jobs if job['salary_currency'] == 'RUB' and job.get('salary_period') == 'month'
                and (value := salary_estimate(job)) is not None]
    salary_present = sum(job['salary_min'] is not None or job['salary_max'] is not None for job in jobs)
    return {
        'total': len(jobs), 'salary_count': len(salaries),
        'salary_present_count': salary_present,
        'salary_coverage': round(salary_present * 100 / len(jobs), 1) if jobs else 0,
        'median_salary': money(median(salaries)) + ' ₽' if salaries else 'Нет данных',
        'city_count': len({job['city'] for job in jobs if job['city']}),
        'skill_count': len({skill for job in jobs for skill in (job['skills'] or ())}),
    }


def salary_charts(jobs, currencies=SALARY_CURRENCIES):
    samples = defaultdict(lambda: defaultdict(list))
    for job in jobs:
        currency, period = job['salary_currency'], job.get('salary_period')
        if (currency in currencies and period in ('month', 'year')
                and (value := salary_estimate(job)) is not None):
            samples[currency, period][job['direction'] or 'Не указано'].append(value)

    groups = []
    for currency in currencies:
        for period, source_period, divisor in (
            ('month', 'month', 1), ('year', 'year', 1), ('calculated_month', 'year', 12),
        ):
            by_direction = samples[currency, source_period]
            values = [value for direction_values in by_direction.values() for value in direction_values]
            rows = [{'label': label, 'value': median(direction_values) / divisor, 'count': len(direction_values)}
                    for label, direction_values in by_direction.items()]
            rows.sort(key=lambda row: row['value'], reverse=True)
            maximum = max((row['value'] for row in rows), default=0) or 1
            for row in rows:
                row['percent'] = round(row['value'] / maximum * 100)
            groups.append({
                'currency': currency, 'period': period, 'rows': rows,
                'count': len(values), 'excluded': len(jobs) - len(values),
                'median': median(values) / divisor if values else None,
            })
    return groups


def semantic_groups(jobs):
    groups = {}
    for field in ('region', 'city', *CONDITION_LABELS):
        counts = Counter(job.get(field) for job in jobs)
        labels = CONDITION_LABELS.get(field, {})
        groups[field] = {
            'label': FIELD_LABELS[field],
            'rows': [
                {'label': labels.get(value, value) if value is not None else 'Не определено',
                 'count': count, 'percent': round(100 * count / len(jobs))}
                for value, count in counts.most_common()
            ],
        }
    return groups


def skill_percent(count, total):
    return (Decimal(count) * 100 / total).quantize(Decimal('0.1'), rounding=ROUND_HALF_UP)


def chart_data(jobs, *, salary_currencies=SALARY_CURRENCIES):
    skill_lists = [job['skills'] for job in jobs if job['skills'] is not None]
    known_skills = len(skill_lists)
    skill_counts = Counter(skill for skills in skill_lists for skill in dict.fromkeys(skills))
    direction_counts = Counter(job['direction'] or 'Не указано' for job in jobs)
    return {
        'skills': [{'label': label, 'count': count, 'percent': skill_percent(count, known_skills)}
                   for label, count in skill_counts.most_common()],
        'skill_coverage': {
            'known': known_skills,
            'listed': sum(bool(skills) for skills in skill_lists),
            'empty': skill_lists.count([]),
            'missing': len(jobs) - known_skills,
            'percent': skill_percent(known_skills, len(jobs)) if jobs else None,
        },
        'directions': [{'label': label, 'count': count, 'percent': round(count / len(jobs) * 100)}
                       for label, count in direction_counts.most_common()],
        'salary_groups': salary_charts(jobs, salary_currencies),
        'semantic_groups': semantic_groups(jobs),
    }
