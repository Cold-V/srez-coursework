from collections import Counter, defaultdict
from decimal import Decimal, ROUND_HALF_UP
from statistics import median

from .labels import CONDITION_LABELS, FIELD_LABELS


def money(value):
    fixed = f"{Decimal(value):,.2f}".rstrip("0").rstrip(".")
    return fixed.replace(",", "\u00a0").replace(".", ",")


def salary_label(low, high):
    if low is not None and high is not None:
        return f"{money(low)}–{money(high)} ₽" if low != high else f"{money(low)} ₽"
    if low is not None:
        return f"от {money(low)} ₽"
    if high is not None:
        return f"до {money(high)} ₽"
    return "Не указана"


def salary_estimate(job):
    values = [value for value in (job["salary_min_rub_month"], job["salary_max_rub_month"]) if value is not None]
    return sum(values) / len(values) if values else None


def summary(jobs):
    salaries = [value for job in jobs if (value := salary_estimate(job)) is not None]
    salary_present = sum(job["salary_min"] is not None or job["salary_max"] is not None for job in jobs)
    return {
        "total": len(jobs), "salary_count": len(salaries),
        "salary_present_count": salary_present,
        "salary_coverage": round(100 * len(salaries) / len(jobs), 1) if jobs else 0,
        "median_salary": money(median(salaries)) + " ₽" if salaries else "Нет данных",
        "city_count": len({job["city"] for job in jobs if job["city"]}),
        "skill_count": len({skill for job in jobs for skill in (job["skills"] or ())}),
    }


def salary_chart(jobs):
    samples = defaultdict(list)
    for job in jobs:
        value = salary_estimate(job)
        if value is not None:
            samples[job["direction"] or "Не указано"].append(value)
    rows = [{"label": label, "value": median(values), "count": len(values)}
            for label, values in samples.items()]
    rows.sort(key=lambda row: row["value"], reverse=True)
    maximum = max((row["value"] for row in rows), default=0) or 1
    for row in rows:
        row["percent"] = round(row["value"] / maximum * 100)
    return rows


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


def chart_data(jobs):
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
        'salary_rows': salary_chart(jobs),
        'semantic_groups': semantic_groups(jobs),
    }
