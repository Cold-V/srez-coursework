"""Calendar series for saved vacancies, registered changes and import activity."""

from calendar import monthrange
from collections import Counter, defaultdict
from datetime import date, timedelta

from django.utils.timezone import get_default_timezone, localdate

SALARY_FIELDS = {'salary_min', 'salary_max', 'salary_currency', 'salary_period'}


PERIODS = {'day': ('Дни', 14), 'week': ('Недели', 8), 'month': ('Месяцы', 12)}
SERIES = (
    ('published', 'Публикации вакансий', 'Публикаций', 'Дата публикации или создания в источнике'),
    ('received', 'Первое получение', 'Публикаций', 'Время первого получения системой'),
    ('changed', 'Подтверждённые изменения', 'Событий', 'Время регистрации изменения системой'),
)
CHANGE_TYPES = {
    'salary': 'Зарплата', 'title': 'Название', 'conditions': 'Условия работы',
    'status': 'Статус', 'other': 'Другие поля',
}
CONDITIONS = {'employment', 'work_format', 'experience_years', 'city', 'region'}
SERVICE_FIELDS = {
    'first_fetched_at', 'last_fetched_at', 'last_checked_at', 'updated_at',
    'source_updated_at', 'source_status_checked_at',
}


def bucket_start(day, period):
    if period == 'week':
        return day - timedelta(days=day.weekday())
    if period == 'month':
        return day.replace(day=1)
    return day


def shift_bucket(day, period, count):
    if period == 'month':
        year, month = divmod(day.year * 12 + day.month - 1 + count, 12)
        return day.replace(year=year, month=month + 1)
    return day + timedelta(days=count * (7 if period == 'week' else 1))


def bucket_end(day, period):
    if period == 'month':
        return day.replace(day=monthrange(day.year, day.month)[1])
    if period == 'week':
        return day + timedelta(days=min(6, (date.max - day).days))
    return day


def change_type(field):
    if field in SALARY_FIELDS:
        return 'salary'
    if field in CONDITIONS:
        return 'conditions'
    return {'title': 'title', 'source_status': 'status'}.get(field, 'other')


def history_events(changes):
    events = defaultdict(set)
    for vacancy, run, detected, field, old, new in changes:
        if field in SERVICE_FIELDS or old == new or (field == 'source_status' and old is None):
            continue
        types = events[vacancy, run, detected]
        types.add(change_type(field))
        if field == 'source_status' and new == 'closed':
            types.add('closed')
    return events


def observation(days, sources, bounds, activity):
    result = Counter()
    for source in sources:
        limits = bounds.get(source)
        for day in days:
            if limits is None or not limits[0] <= day <= limits[1]:
                result['outside'] += 1
                continue
            states = activity[source, day]
            if states:
                result.update(states)
            else:
                result['missing'] += 1
    return result


def timeline_data(publications, changes, runs, history_sources, period, page, metric=None, full=False):
    zone = get_default_timezone()
    dates = {key: Counter() for key, *_ in SERIES}
    unknown = Counter()
    import_bounds = defaultdict(set)
    history_bounds = defaultdict(set)
    for source, published, received in publications:
        if published is None:
            unknown['published'] += 1
        else:
            dates['published'][published] += 1
        if received is None:
            unknown['received'] += 1
        else:
            day = localdate(received, zone)
            dates['received'][day] += 1
            import_bounds[source].add(day)

    event_types = defaultdict(Counter)
    for (_, _, detected), types in history_events(changes).items():
        day = localdate(detected, zone)
        dates['changed'][day] += 1
        event_types[day].update(types)

    import_activity = defaultdict(set)
    history_activity = defaultdict(set)
    for source, mode, started, finished, status in runs:
        start = localdate(started, zone)
        end = localdate(finished, zone) if finished else start
        state = status if finished else 'unfinished'
        operations = [(history_bounds, history_activity)]
        if mode != 'status':
            operations.append((import_bounds, import_activity))
        for bounds, activity in operations:
            bounds[source].update((start, end))
            activity[source, end].add(state)
            if start != end:
                activity[source, start].add('unfinished')

    import_bounds = {s: (min(days), max(days)) for s, days in import_bounds.items()}
    history_bounds = {s: (min(days), max(days)) for s, days in history_bounds.items()}
    all_days = set().union(*dates.values())
    all_days.update(day for limits in history_bounds.values() for day in limits)
    # The selected event determines the window; import dates must not hide older publications.
    if metric and dates[metric]:
        all_days = set(dates[metric])
    series = [
        {'key': key, 'label': label, 'unit': unit, 'basis': basis, 'total': dates[key].total(),
         'unknown': unknown[key], 'points': [], 'shown': 0, 'first': min(dates[key], default=None),
         'last': max(dates[key], default=None)}
        for key, label, unit, basis in SERIES
    ]
    result = {'period': period, 'periods': PERIODS, 'series': series, 'rows': [], 'page': 0,
              'older': None, 'newer': None, 'zone': str(zone), 'types': [], 'closed': 0}
    if not all_days:
        return result

    earliest, latest = min(all_days), max(all_days)
    first_bucket, last_bucket = bucket_start(earliest, period), bucket_start(latest, period)
    size = PERIODS[period][1]
    if period == 'month':
        distance = (last_bucket.year - first_bucket.year) * 12 + last_bucket.month - first_bucket.month
    else:
        distance = (last_bucket - first_bucket).days // (7 if period == 'week' else 1)
    if full:
        # Bound calendar work even for a valid date thousands of years in the past.
        size = min(distance + 1, 120)
    page = min(page, distance // size)
    start_offset = max(-distance, -(page + 1) * size + 1)
    end_offset = -page * size
    result.update(page=page, older=page + 1 if distance + start_offset else None,
                  newer=page - 1 if page else None)
    totals_by_type = Counter()
    for offset in range(start_offset, end_offset + 1):
        start = shift_bucket(last_bucket, period, offset)
        end = bucket_end(start, period)
        days = [start + timedelta(days=index) for index in range((end - start).days + 1)]
        imports = observation(days, history_sources, import_bounds, import_activity)
        observed = observation(days, history_sources, history_bounds, history_activity)
        cells = []
        for item in series:
            key = item['key']
            count = sum(dates[key][day] for day in days)
            activity = observed if key == 'changed' else imports
            fully_observed = (bool(history_sources) and activity['success'] == len(days) * len(history_sources)
                              and not any(activity[state] for state in ('failed', 'partial', 'unfinished')))
            # A successful limited import cannot establish zero publications at the source.
            value = count if count or (key != 'published' and fully_observed) else None
            item['points'].append(value)
            item['shown'] += count
            cells.append(value)
        for day in days:
            totals_by_type.update(event_types[day])
        result['rows'].append({'start': start, 'end': end, 'cells': cells,
                               'imports': imports, 'history': observed})
    result.update(start=result['rows'][0]['start'], end=result['rows'][-1]['end'],
                  types=[(label, totals_by_type[key]) for key, label in CHANGE_TYPES.items() if totals_by_type[key]],
                  closed=totals_by_type['closed'])
    return result
