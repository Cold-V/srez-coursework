import os
from pathlib import Path

import django

BASE_DIR = Path(__file__).resolve().parent
DJANGO_ADMIN_DIR = Path(django.__file__).resolve().parent / "contrib" / "admin"
SECRET_KEY = os.environ["SREZ_SECRET_KEY"]
DEBUG = False
ALLOWED_HOSTS = ["localhost", "127.0.0.1"]
ROOT_URLCONF = "views"
INSTALLED_APPS = ["django.contrib.staticfiles", "presentation"]
MIDDLEWARE = [
    "django.contrib.sessions.middleware.SessionMiddleware",
    "django.middleware.csrf.CsrfViewMiddleware",
]
SESSION_ENGINE = "django.contrib.sessions.backends.signed_cookies"
SESSION_COOKIE_SAMESITE = "Strict"
SESSION_COOKIE_AGE = 3600
TEMPLATES = [{
    "BACKEND": "django.template.backends.django.DjangoTemplates",
    "DIRS": [BASE_DIR / "templates", DJANGO_ADMIN_DIR / "templates"],
    "OPTIONS": {"context_processors": ["django.template.context_processors.request"]},
}]
STATIC_URL = "/static/"
STATICFILES_DIRS = [BASE_DIR / "static", DJANGO_ADMIN_DIR / "static"]
LANGUAGE_CODE = "ru"
USE_TZ = True
TIME_ZONE = "Europe/Moscow"
