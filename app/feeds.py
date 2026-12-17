"""Два синтетических ответа повторяют разную разметку площадок."""
from datetime import date
from decimal import Decimal, InvalidOperation
import re

PROFILES = {"trudvsem": "Работа России", "jobicy": "Jobicy"}
FIXTURE_DATE = "2026-11-29"
SCENARIOS = {
    "base": "Две страницы",
    "revised": "Обновление заголовка",
    "quality": "Ошибки в данных",
    "timeout": "Сбой второй страницы",
}


def pages(source, scenario):
    if source == "trudvsem":
        first = {
            "id": "LAB-R1", "job-name": "Инженер данных · учебный импорт",
            "company": "Учебная команда Маяк", "city": "Москва", "region": "Москва",
            "skills": ["SQL", "Python"], "money": [120000, 180000, "RUB", "month"],
        }
        second = dict(first, id="LAB-R2", city="Казань", region="Татарстан",
                      **{"job-name": "Аналитик данных · учебный импорт", "money": None})
        title_key, id_key = "job-name", "id"
    else:
        first = {
            "id": "LAB-J1", "jobTitle": "Data Engineer · учебный импорт",
            "companyName": "Training North", "jobGeo": "Berlin", "country": "Germany",
            "tags": ["Python", "PostgreSQL"], "money": [60000, 80000, "EUR", "year"],
        }
        second = dict(first, id="LAB-J2", jobTitle="BI Analyst · учебный импорт",
                      jobGeo="Riga", country="Latvia", money=None)
        title_key, id_key = "jobTitle", "id"
    if scenario == "revised":
        first[title_key] += " v2"
    yield [first]
    if scenario == "timeout":
        raise TimeoutError("Имитация тайм-аута: ответ второй страницы отсутствует")
    if scenario == "quality":
        yield [dict(second, **{id_key: "LAB-BAD", title_key: ""}), first,
               dict(second, money=[100, 50, "RUB", "month"])]
    else:
        yield [second]


def normalize(source, raw):
    ru = source == "trudvsem"
    title = raw["job-name" if ru else "jobTitle"].strip()
    external_id = str(raw["id"]).strip()
    if not external_id or not title:
        raise ValueError("Отсутствует ID или заголовок")
    salary, warning = normalize_salary(raw["money"])
    return {
        "external_id": external_id, "title": title,
        "company": raw.get("company" if ru else "companyName"),
        "city": raw.get("city" if ru else "jobGeo"),
        "region": raw.get("region" if ru else "country"),
        "skills": sorted({x.strip().lower() for x in raw["skills" if ru else "tags"] if x.strip()}),
        "work_format": "remote", **salary,
        "published_on": date.fromisoformat(FIXTURE_DATE).isoformat(),
        "source_url": None,
    }, warning


def normalize_salary(money):
    low, high, currency, period = money or (None, None, None, None)
    raw = {"min": str(low) if low is not None else None, "max": str(high) if high is not None else None,
           "currency": currency, "period": period}
    warning = ""
    if isinstance(currency, str):
        code = currency.strip().upper()
        currency = "RUB" if code in ("RUR", "₽", "«РУБ.»", "РУБ.", "РУБ") else code
    currency = currency if isinstance(currency, str) and re.fullmatch(r"[A-Z]{3}", currency) else None
    period = period.strip().lower() if isinstance(period, str) else None

    try:
        low, high = (Decimal(str(value).strip().replace(",", ".")) if value is not None else None
                     for value in (low, high))
        if (any(value is not None and (not value.is_finite() or not 0 <= value < 10**16)
                for value in (low, high)) or low is not None and high is not None and low > high):
            raise InvalidOperation
    except InvalidOperation:
        low = high = currency = period = None
        warning = "Некорректный диапазон зарплаты. Зарплата сохранена как неизвестная"
    return {
        "salary_min": str(low) if low is not None else None,
        "salary_max": str(high) if high is not None else None,
        "salary_currency": currency, "salary_period": period,
        "salary_source": raw if any(value is not None for value in raw.values()) else None,
    }, warning
