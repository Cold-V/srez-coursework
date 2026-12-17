from django import template

register = template.Library()


@register.simple_tag
def timeline_plot(timeline):
    rows = timeline['rows']
    item = next(item for item in timeline['series'] if item['key'] == timeline.get('metric', 'published'))
    ceiling = max((count for count in item['points'] if count is not None), default=0) or 1
    points = []
    for index, (row, count) in enumerate(zip(rows, item['points'])):
        if count is not None:
            points.append({'x': round(100 * (index + .5) / len(rows), 3),
                           'y': round(100 * count / ceiling, 3), 'count': count,
                           'start': row['start'], 'end': row['end']})
    return {'key': item['key'], 'label': item['label'], 'unit': item['unit'],
            'points': points, 'ceiling': ceiling, 'width': 70 / len(rows) if rows else 0,
            'has_points': bool(points)}


@register.simple_tag
def distribution(rows, total):
    visible, other = (rows[:4], rows[4:]) if len(rows) > 5 else (rows, [])
    if other:
        visible.append({'label': 'Другие', 'count': sum(row['count'] for row in other)})
    count_before = 0
    segments = []
    for row in visible:
        count = row['count']
        segments.append({
            **row,
            'percent': round(100 * count / total) if total else 0,
            'length': round(100 * count / total, 6) if total else 0,
            'offset': round(100 * count_before / total, 6) if total else 0,
        })
        count_before += count
    return {'rows': segments, 'other': other}
