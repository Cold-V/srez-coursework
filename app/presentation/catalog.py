from django import forms

from feeds import PROFILES
from storage import MODE
from .analytics import salary_label
from .labels import CONDITION_LABELS
from .templatetags.vacancy_ui import experience_label


def vacancy_card(row):
    years = row["experience_years"]
    monthly = (row["salary_min_rub_month"], row["salary_max_rub_month"])
    rubles = (row["salary_min_rub"], row["salary_max_rub"])
    comparable = any(amount is not None for amount in monthly)
    has_amount = row["salary_min"] is not None or row["salary_max"] is not None
    has_rubles = any(amount is not None for amount in rubles)
    display = salary_label(*(monthly if comparable else rubles))
    if has_amount and not has_rubles:
        display = "Рублёвый эквивалент недоступен"
    basis = "мес." if comparable else {"hour": "ч", "hourly": "ч", "day": "день",
        "daily": "день", "week": "нед.", "weekly": "нед."}.get(row["salary_period"])
    return {
        **row, "origin": "api" if MODE == "real" else "demo", "published": row["published_on"],
        "source_name": PROFILES[row["source_code"]],
        "initials": "".join(word[0] for word in (row["company"] or "").split()[:2]),
        "experience": "Без опыта" if years == 0 else f"{years} г." if years is not None else None,
        "work_format": "on_site" if row["work_format"] == "onsite" else row["work_format"],
        "salary_display": display, "salary_basis": basis, "salary_comparable": comparable,
        "salary_has_amount": has_amount, "salary_has_rubles": has_rubles,
    }


def choices(values):
    return [("", "Любой"), *((value, value) for value in sorted({value for value in values if value}))]


class Filters(forms.Form):
    q = forms.CharField(label="Поиск", max_length=120, required=False, widget=forms.TextInput(
        attrs={"placeholder": "Должность, компания, навык", "type": "search"}))
    city = forms.ChoiceField(label="Город", required=False)
    region = forms.ChoiceField(label="Регион публикации", required=False)
    salary = forms.DecimalField(label="Зарплата от, ₽/мес.", min_value=0, max_value=10_000_000, decimal_places=2, required=False,
        help_text="Сравниваем суммы в рублях за месяц. Берём верхнюю границу, а если её нет — нижнюю.",
        widget=forms.NumberInput(attrs={"placeholder": "120000", "step": "0.01"}))
    experience = forms.ChoiceField(label="Опыт", required=False)
    skill = forms.ChoiceField(label="Навык", required=False)
    employment = forms.ChoiceField(label="Тип занятости", required=False)
    work_format = forms.ChoiceField(label="Формат работы", required=False)
    source_code = forms.ChoiceField(label="Источник", required=False,
                                     choices=[("", "Все источники"), *PROFILES.items()])
    market_segment = forms.ChoiceField(label="Сегмент", required=False,
        choices=[("", "Все сегменты"), ("ru", "Россия"), ("intl", "Международный")])

    def __init__(self, data, jobs):
        super().__init__(data)
        for key in ("city", "region"):
            self.fields[key].choices = choices(job[key] for job in jobs)
        self.fields["experience"].choices = [
            (value, experience_label(label)) for value, label in choices(job["experience"] for job in jobs)
        ]
        self.fields["skill"].choices = choices(skill for job in jobs for skill in job["skills"])
        for key in ("employment", "work_format"):
            labels = CONDITION_LABELS[key]
            self.fields[key].choices = [("", "Любой"), *((value, labels.get(value, value))
                for value in sorted({job[key] for job in jobs if job[key]}))]
