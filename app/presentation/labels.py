FIELD_LABELS = {
    'country': 'Страна вакансии',
    'region': 'Регион публикации',
    'city': 'Город вакансии',
    'remote_eligibility': 'Допуск к удалённой работе',
    'employment': 'Тип занятости',
    'schedule': 'График работы',
    'work_format': 'Формат работы',
    'experience_years': 'Опыт',
}


CONDITION_LABELS = {
    'employment': {
        'full_time': 'Полная занятость', 'part_time': 'Частичная занятость',
        'temporary': 'Временная занятость', 'internship': 'Стажировка',
        'contract': 'Контракт', 'freelance': 'Фриланс',
    },
    'schedule': {
        'full_day': 'Полный рабочий день', 'part_day': 'Неполный рабочий день',
        'irregular': 'Ненормированный рабочий день',
        'shift': 'Сменный график', 'flexible': 'Гибкий график', 'rotation': 'Вахтовый метод',
    },
    'work_format': {
        'remote': 'Удалённая работа', 'on_site': 'На месте', 'hybrid': 'Гибридная работа',
    },
}
