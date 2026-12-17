# -*- coding: utf-8 -*-
"""Музыкальный стриминговый сервис: Flask + psycopg2 (чистый SQL).
Универсальный CRUD для всех 27 таблиц на основе словаря метаданных T."""
import os
import hmac
import secrets
from urllib.parse import urlparse
import datetime as dt
from functools import wraps
import psycopg2
import psycopg2.extras
from markupsafe import Markup
from flask import (Flask, g, request, redirect, url_for, render_template,
                   flash, abort, session, jsonify)
from werkzeug.security import generate_password_hash, check_password_hash

app = Flask(__name__)
app.secret_key = os.getenv('SECRET_KEY', 'dev-secret-change-me')

# Параметры подключения к PostgreSQL (можно переопределить переменными окружения)
DB = dict(host=os.getenv('DB_HOST', 'localhost'), port=os.getenv('DB_PORT', '5432'),
          dbname=os.getenv('DB_NAME', 'music_streaming'),
          user=os.getenv('DB_USER', 'postgres'), password=os.getenv('DB_PASSWORD', 'postgres'))


# ───────────────────────── Работа с БД ─────────────────────────
def db():
    if 'db' not in g:
        g.db = psycopg2.connect(**DB)
        g.db.set_client_encoding('UTF8')
    return g.db


@app.teardown_appcontext
def close_db(_):
    c = g.pop('db', None)
    if c:
        c.close()


def q(sql, args=(), one=False, commit=False):
    """Выполнить SQL; вернуть строки (dict) или одну строку."""
    with db().cursor(cursor_factory=psycopg2.extras.RealDictCursor) as cur:
        cur.execute(sql, args)
        res = (cur.fetchone() if one else cur.fetchall()) if cur.description else cur.rowcount
    if commit:
        db().commit()
    return res


# Русские сообщения для CHECK-ограничений из дампа
CMSG = {
    'user_contact': 'Укажите телефон или e-mail (хотя бы одно поле).',
    'user_email': 'Некорректный формат e-mail.',
    'user_phone': 'Телефон должен быть в формате +79991112233 (от 8 до 15 цифр).',
    'image_url_abs': 'URL изображения должен начинаться с http:// или https:// (или /static/...).',
    'track_audio_abs': 'audio_url должен начинаться с http:// или https:// (или /static/...).',
    'track_published': 'Для статуса «Опубликован» нужна дата публикации.',
    'track_duration_sec_check': 'Длительность должна быть больше 0.',
    'playlist_album': 'Альбом: нужен главный исполнитель и дата выпуска; не альбом — исполнитель должен быть пуст.',
    'playlist_editorial': 'Альбомы и сборники могут быть только «Редакционными».',
    'playlist_flags': 'Плейлист не может быть одновременно альбомом и сборником.',
    'subscription_dates': 'Дата окончания должна быть позже даты начала.',
    'subscription_cancel': 'Дата отмены не может быть раньше даты начала.',
    'moderation_reason': 'Для решения, отличного от «Одобрен», укажите причину.',
    'playlist_dates': 'Дата обновления не может быть раньше даты создания.',
}


def err_text(e):
    c = getattr(e.diag, 'constraint_name', None)
    if c in CMSG:
        return CMSG[c]
    if e.pgcode == '23505':
        return 'Такая запись уже существует (нарушено условие уникальности%s).' % (': ' + c if c else '')
    if e.pgcode == '23503':
        return 'Нарушена связь между таблицами: запись используется в других таблицах или ссылается на несуществующую.'
    if e.pgcode == '23502':
        return 'Не заполнено обязательное поле: %s.' % e.diag.column_name
    if e.pgcode == '23514':
        return 'Нарушено ограничение CHECK: %s.' % c
    return (e.diag.message_primary or str(e)).strip()   # RAISE EXCEPTION из триггеров


def write(sql, args=()):
    """Изменяющий запрос с commit/rollback; возвращает число строк или None при ошибке."""
    try:
        n = q(sql, args, commit=True)
        return n
    except psycopg2.Error as e:
        db().rollback()
        flash(err_text(e), 'err')
        return None


# ───────────────────────── Метаданные таблиц ─────────────────────────
# Флаги колонки: r — обязательна; d — есть DEFAULT в БД (пусто → не передаём);
# x — только в списке (не в форме); l — скрыть в списке;
# a — заполняется из сессии при создании (в форме скрыто); h — скрыто в форме и обрабатывается отдельно
# (обложка — файлом или URL; status и published_at меняет только решение модерации).
# Типы: text, area, int, num, date, dt, bool, pass, enum:<имя>, fk:<таблица>
def C(n, label, t='text', f='', dv=None):
    return dict(n=n, label=label, t=t, f=f, dv=dv)


ENUMS = {'moderation_result': ['Одобрен', 'Отклонён', 'Снят'],
         'person_role': ['Автор музыки', 'Автор текста'],
         'playlist_kind': ['Пользовательский', 'Редакционный'],
         'track_status': ['На модерации', 'Опубликован', 'Отклонён', 'Снят']}

# Подпись для внешних ключей: (PK целевой таблицы, SQL-выражение над алиасом t)
LBL = {
    'app_user': ('user_id', 't.nickname'), 'artist': ('artist_id', 't.name'),
    'image': ('image_id', "t.image_id||' · '||regexp_replace(t.url, '^.*/', '')"), 'genre': ('genre_id', 't.name'),
    'label': ('label_id', 't.name'), 'age_rating': ('age_rating_id', 't.code'),
    'role': ('role_id', 't.name'), 'person': ('person_id', 't.name'),
    'playlist': ('playlist_id', 't.title'), 'subscription_plan': ('plan_id', 't.name'),
    'track': ('track_id', "t.title||' — '||(SELECT name FROM artist WHERE artist_id=t.main_artist_id)"),
    'subscription': ('subscription_id', "'№'||t.subscription_id||' · '||(SELECT nickname FROM app_user "
                     "WHERE user_id=t.user_id)||' · '||(SELECT name FROM subscription_plan WHERE plan_id=t.plan_id)"),
    'payment': ('payment_id', "'№'||t.payment_id||' · '||t.external_id"),
}

# Адрес обложки для превью (в списках и выпадающих списках)
LBL_IMG = {'image': 't.url', 'track': '(SELECT url FROM image WHERE image_id=t.image_id)',
           'artist': '(SELECT url FROM image WHERE image_id=t.image_id)', 'playlist': '(SELECT url FROM image WHERE image_id=t.image_id)'}

T = {}


def add(name, title, pk, cols, view='table', ro=False, soft=None, order=None):
    T[name] = dict(name=name, title=title, pk=pk, cols=cols, view=view, ro=ro, soft=soft,
                   order=order or ', '.join('m."%s"' % k for k in pk))


add('action_log', 'Журнал действий', ['log_id'], [
    C('log_id', '№', 'int', 'x'), C('user_id', 'Пользователь', 'fk:app_user', 'r'),
    C('action', 'Действие', 'text', 'r'), C('object_type', 'Тип объекта', 'text', 'r'),
    C('object_id', 'ID объекта', 'int', 'r'), C('created_at', 'Создано', 'dt', 'x')], order='m.log_id DESC')
add('age_rating', 'Возрастные рейтинги', ['age_rating_id'], [
    C('age_rating_id', '№', 'int', 'x'), C('code', 'Код (например, 18+)', 'text', 'r'),
    C('min_age', 'Мин. возраст', 'int', 'r')], order='m.min_age')
add('app_user', 'Пользователи', ['user_id'], [
    C('user_id', '№', 'int', 'x'), C('nickname', 'Никнейм', 'text', 'r'),
    C('email', 'E-mail'), C('phone', 'Телефон (+79991112233)'),
    C('password', 'Пароль (пусто — не менять)', 'pass', 'rl'),
    C('birth_date', 'Дата рождения', 'date', 'r'),
    C('marketing_consent', 'Согласие на рассылку', 'bool'),
    C('is_active', 'Активен', 'bool', '', True), C('created_at', 'Создан', 'dt', 'x'),
    C('pd_consent_at', 'Согласие на обработку ПДн', 'dt', 'r')],
    soft=dict(dele='is_active=false', res='is_active=true', dead='NOT m.is_active'))
add('artist', 'Исполнители', ['artist_id'], [
    C('artist_id', '№', 'int', 'x'), C('name', 'Название', 'text', 'r'),
    C('short_description', 'Краткое описание', 'area'), C('image_id', 'Обложка', 'fk:image', 'h')],
    view='cards', order='m.name')
add('artist_representative', 'Представители исполнителей', ['user_id', 'artist_id'], [
    C('user_id', 'Пользователь', 'fk:app_user', 'r'), C('artist_id', 'Исполнитель', 'fk:artist', 'r')])
add('artist_user_count', 'Слушатели по месяцам', ['artist_user_count_id'], [
    C('artist_user_count_id', '№', 'int', 'x'), C('artist_id', 'Исполнитель', 'fk:artist', 'r'),
    C('period_month', 'Месяц (1-е число)', 'date', 'r'), C('users_count', 'Слушателей', 'int', 'r'),
    C('created_at', 'Создано', 'dt', 'x')], order='m.period_month DESC, m.artist_id')
add('chart_entry', 'Чарты', ['period_month', 'track_id'], [
    C('period_month', 'Месяц', 'date', 'r'), C('track_id', 'Трек', 'fk:track', 'r'),
    C('position', 'Позиция', 'int', 'r'), C('plays_count', 'Прослушиваний', 'int', 'r')],
    order='m.period_month DESC, m."position"')
add('favorite_playlist', 'Избранные плейлисты', ['user_id', 'playlist_id'], [
    C('user_id', 'Пользователь', 'fk:app_user', 'ra'), C('playlist_id', 'Плейлист', 'fk:playlist', 'r'),
    C('added_at', 'Добавлено', 'dt', 'd')])
add('favorite_track', 'Избранные треки', ['user_id', 'track_id'], [
    C('user_id', 'Пользователь', 'fk:app_user', 'ra'), C('track_id', 'Трек', 'fk:track', 'r'),
    C('added_at', 'Добавлено', 'dt', 'd')])
add('genre', 'Жанры', ['genre_id'], [C('genre_id', '№', 'int', 'x'), C('name', 'Название', 'text', 'r')], order='m.name')
add('image', 'Изображения', ['image_id'], [
    C('image_id', '№', 'int', 'x'), C('url', 'URL (http(s):// или /static/images/файл.jpg)', 'text', 'r'),
    C('uploaded_by', 'Загрузил', 'fk:app_user', 'a'), C('created_at', 'Создано', 'dt', 'x')])
add('label', 'Лейблы', ['label_id'], [C('label_id', '№', 'int', 'x'), C('name', 'Название', 'text', 'r')], order='m.name')
add('listening', 'Прослушивания', ['listening_id'], [
    C('listening_id', '№', 'int', 'x'), C('user_id', 'Пользователь', 'fk:app_user', 'r'),
    C('track_id', 'Трек', 'fk:track', 'r'), C('started_at', 'Начало', 'dt', 'd'),
    C('seconds_played', 'Секунд прослушано', 'int', 'r')], order='m.listening_id DESC')
add('lyric', 'Тексты песен', ['lyric_id'], [
    C('lyric_id', '№', 'int', 'x'), C('track_id', 'Трек', 'fk:track', 'r'), C('text', 'Текст', 'area', 'r')])
add('moderation_decision', 'Решения модерации', ['decision_id'], [
    C('decision_id', '№', 'int', 'x'), C('track_id', 'Трек', 'fk:track', 'r'),
    C('moderator_id', 'Модератор', 'fk:app_user', 'ra'), C('decision', 'Решение', 'enum:moderation_result', 'r'),
    C('reason', 'Причина (обязательна, если не «Одобрен»)'), C('decided_at', 'Дата решения', 'dt', 'd')],
    order='m.decision_id DESC')
add('payment', 'Платежи', ['payment_id'], [
    C('payment_id', '№', 'int', 'x'), C('user_id', 'Пользователь', 'fk:app_user'),
    C('subscription_id', 'Подписка', 'fk:subscription'), C('amount', 'Сумма, ₽', 'num'),
    C('paid_at', 'Оплачен', 'dt'), C('external_id', 'Внешний ID')], ro=True)
add('person', 'Персоны (авторы)', ['person_id'], [C('person_id', '№', 'int', 'x'), C('name', 'Имя', 'text', 'r')], order='m.name')
add('playlist', 'Плейлисты', ['playlist_id'], [
    C('playlist_id', '№', 'int', 'x'), C('title', 'Название', 'text', 'r'), C('image_id', 'Обложка', 'fk:image', 'h'),
C('description', 'Описание', 'area'), C('kind', 'Тип', 'enum:playlist_kind', 'rm'),
C('created_by', 'Автор', 'fk:app_user', 'ra'), C('is_blocked', 'Заблокирован', 'bool', 'm'),
C('is_private', 'Приватный', 'bool'), C('album', 'Альбом', 'bool', 'm'), C('compilation', 'Сборник', 'bool', 'm'),
C('main_artist_id', 'Главный исполнитель (для альбома)', 'fk:artist', 'm'),
C('release_date', 'Дата выпуска (для альбома)', 'date', 'm'), C('created_at', 'Создан', 'dt', 'x')],
    view='cards', soft=dict(dele='is_blocked=true, updated_at=GREATEST(LOCALTIMESTAMP, created_at)',
                            res='is_blocked=false, updated_at=GREATEST(LOCALTIMESTAMP, created_at)', dead='m.is_blocked'))
add('playlist_track', 'Состав плейлистов', ['playlist_id', 'track_id'], [
    C('playlist_id', 'Плейлист', 'fk:playlist', 'r'), C('track_id', 'Трек', 'fk:track', 'r'),
    C('position', 'Позиция', 'int', 'r'), C('added_at', 'Добавлено', 'dt', 'd')],
    order='m.playlist_id, m."position"')
add('refund', 'Возвраты', ['refund_id'], [
    C('refund_id', '№', 'int', 'x'), C('payment_id', 'Платёж', 'fk:payment'), C('amount', 'Сумма, ₽', 'num'),
    C('reason', 'Причина'), C('refunded_at', 'Дата возврата', 'dt'), C('external_id', 'Внешний ID')], ro=True)
add('role', 'Роли', ['role_id'], [C('role_id', '№', 'int', 'x'), C('name', 'Название', 'text', 'r')])
add('subscription', 'Подписки', ['subscription_id'], [
    C('subscription_id', '№', 'int', 'x'), C('user_id', 'Пользователь', 'fk:app_user', 'r'),
    C('plan_id', 'Тариф', 'fk:subscription_plan', 'r'), C('started_at', 'Начало', 'dt', 'r'),
    C('expires_at', 'Окончание', 'dt', 'r'), C('cancelled_at', 'Отменена', 'dt')],
    soft=dict(dele='cancelled_at=GREATEST(LOCALTIMESTAMP, started_at)', res='cancelled_at=NULL',
              dead='m.cancelled_at IS NOT NULL'))
add('subscription_plan', 'Тарифы', ['plan_id'], [
    C('plan_id', '№', 'int', 'x'), C('name', 'Название', 'text', 'r'), C('price', 'Цена, ₽', 'num', 'r'),
    C('period_days', 'Период, дней', 'int', 'r')], order='m.price')
add('track', 'Треки', ['track_id'], [
    C('track_id', '№', 'int', 'x'), C('title', 'Название', 'text', 'r'),
    C('main_artist_id', 'Исполнитель', 'fk:artist', 'r'),
    C('audio_url', 'Аудио (http(s):// или /static/audio/файл.mp3)', 'text', 'r'),
    C('duration_sec', 'Длительность, сек', 'int', 'r'), C('image_id', 'Обложка', 'fk:image', 'h'),
    C('age_rating_id', 'Возрастной рейтинг', 'fk:age_rating', 'r'), C('genre_id', 'Жанр', 'fk:genre', 'r'),
    C('label_id', 'Лейбл', 'fk:label'), C('phonogram_source', 'Источник фонограммы'),
    C('status', 'Статус', 'enum:track_status', 'rh', 'На модерации'),
    C('proposed_by', 'Предложил (представитель исполнителя)', 'fk:app_user', 'ra'),
    C('created_at', 'Создан', 'dt', 'x'), C('published_at', 'Дата публикации', 'date', 'h')],
    view='tracks', soft=dict(dele="status='Снят'", dead="m.status='Снят'",
                             res="status=CASE WHEN published_at IS NOT NULL THEN 'Опубликован'::track_status "
                                 "ELSE 'На модерации'::track_status END"))
add('track_featured_artist', 'Приглашённые исполнители', ['track_id', 'artist_id'], [
    C('track_id', 'Трек', 'fk:track', 'r'), C('artist_id', 'Исполнитель', 'fk:artist', 'r'),
    C('position', 'Позиция', 'int', 'r')])
add('track_person', 'Авторы треков', ['track_id', 'person_id', 'role'], [
    C('track_id', 'Трек', 'fk:track', 'r'), C('person_id', 'Персона', 'fk:person', 'r'),
    C('role', 'Роль', 'enum:person_role', 'r')])
add('user_role', 'Роли пользователей', ['user_id', 'role_id'], [
    C('user_id', 'Пользователь', 'fk:app_user', 'r'), C('role_id', 'Роль', 'fk:role', 'r')])

GROUPS = {
    'Музыка': ['track', 'artist', 'playlist', 'playlist_track', 'genre', 'label', 'person', 'image',
               'age_rating', 'lyric', 'track_person', 'track_featured_artist', 'chart_entry', 'artist_user_count'],
    'Пользователи и подписки': ['app_user', 'subscription', 'subscription_plan', 'payment', 'refund', 'role',
                                'user_role', 'artist_representative'],
    'Активность': ['listening', 'favorite_track', 'favorite_playlist', 'moderation_decision', 'action_log'],
}
GROUP_OF = {n: names for names in GROUPS.values() for n in names}
assert len(T) == 27 and set(GROUP_OF) == set(T)


app.jinja_env.globals.update(T=T, ENUMS=ENUMS)   # доступны и внутри макросов


def meta(table):
    if table not in T:
        abort(404)
    return T[table]


# ───────────────────────── Фильтры ─────────────────────────
@app.template_filter('mmss')
def mmss(s):
    s = int(s or 0)
    return '%02d:%02d' % (s // 60, s % 60)


@app.template_filter('dtf')
def dtf(v):
    return '—' if v is None else v.strftime('%d.%m.%Y %H:%M')


@app.template_filter('dtin')
def dtin(v):
    if v is None:
        return ''
    if isinstance(v, dt.datetime):
        return v.strftime('%Y-%m-%dT%H:%M:%S')
    return v.isoformat() if isinstance(v, dt.date) else v


@app.template_filter('fmt')
def fmt(v, c):
    if v is None:
        return '—'
    if c['t'] == 'bool':
        return Markup('<i class="bi bi-check-circle-fill text-warning"></i>') if v \
            else Markup('<i class="bi bi-dash-circle mut"></i>')
    if c['t'] == 'pass':
        return '••••••'
    if isinstance(v, dt.datetime):
        return v.strftime('%d.%m.%Y %H:%M')
    if isinstance(v, dt.date):
        return v.strftime('%d.%m.%Y')
    return v

MONTHS_RU = ['января','февраля','марта','апреля','мая','июня',
             'июля','августа','сентября','октября','ноября','декабря']


@app.template_filter('month_ru')
def month_ru(v):
    if not v:
        return ''
    return f"{MONTHS_RU[v.month - 1]} {v.year}"


# ───────────────────────── Права доступа (матрица ролей) ─────────────────────────
# 1 Слушатель · 2 Представитель исполнителя · 3 Модератор · 4 Редактор (контент-менеджер) · 5 Администратор
ROLE_NAMES = {1: 'Слушатель', 2: 'Представитель исполнителя', 3: 'Модератор', 4: 'Редактор', 5: 'Администратор'}
STAFF = {3, 4, 5}                       # сотрудники
ANALYTICS_ROLES = tuple(sorted(STAFF))  # аналитика — только сотрудникам (иначе 403)

# ЗАПИСЬ (создание / изменение / удаление) по таблицам. Пустое множество — только просмотр.
# Особые правила (track, track_person, track_featured_artist, playlist, playlist_track, favorite_*) — в perm().
WRITE = {
    'genre': {4, 5}, 'label': {4, 5}, 'age_rating': {4, 5}, 'image': {4, 5},          # справочники контента
    'artist': {4}, 'lyric': {2, 4}, 'person': {4},                                        # контент-менеджер
    'app_user': {5}, 'role': {5}, 'user_role': {5}, 'artist_representative': {5},      # учётные записи и роли
    'subscription_plan': {5}, 'subscription': {5},                                      # тарифы и подписки
    'moderation_decision': {3},                                                         # модерация
    'payment': set(), 'refund': set(), 'action_log': set(), 'listening': set(),         # финансы и журналы — чтение / система
    'chart_entry': set(), 'artist_user_count': set(),
}
# ПРОСМОТР. Публичные экраны: track, artist, playlist, subscription_plan. Остальное — по ролям.
STAFF_ONLY_READ = {'action_log', 'artist_user_count', 'chart_entry', 'listening', 'moderation_decision',
                   'user_role', 'artist_representative', 'role'}
VIEW_ROLES = {
    'genre': {3, 4, 5}, 'label': {3, 4, 5}, 'age_rating': {3, 4, 5}, 'person': {3, 4, 5}, 'image': {3, 4, 5},
    'lyric': {3, 4, 5}, 'track_person': {3, 4, 5}, 'track_featured_artist': {3, 4, 5}, 'playlist_track': {3, 4, 5},
    'chart_entry': {3, 4, 5}, 'artist_user_count': {3, 4, 5},
    'moderation_decision': {3, 5}, 'action_log': {3, 5}, 'listening': {5},
    'payment': {5}, 'refund': {5}, 'role': {5}, 'user_role': {5}, 'artist_representative': {5},
}
assert STAFF_ONLY_READ <= set(VIEW_ROLES) and all(r <= STAFF for r in VIEW_ROLES.values())
# «Свои строки»: любой вошедший видит свои, администратор — все
OWN = {'app_user': 'm.user_id=%s', 'subscription': 'm.user_id=%s',
       'favorite_track': 'm.user_id=%s', 'favorite_playlist': 'm.user_id=%s'}
OWN_ALL = {5}
COVER_TABLES = ('artist', 'track', 'playlist')            # у этих таблиц обложка загружается файлом или URL
REP_FROZEN = {'title', 'main_artist_id', 'audio_url', 'duration_sec', 'age_rating_id'}   # после публикации — только модерация


class UserError(Exception):
    """Нарушение правила предметной области, найденное приложением (сообщение показывается пользователю)."""


def uid():
    return session.get('user_id')


def roles():
    return set(session.get('roles', []))


def deny(msg):
    flash('Недостаточно прав: ' + msg, 'err')
    abort(403)


def roles_ok(need, sub=False):
    if not uid():
        return False, 'войдите в систему.'
    if not roles() & set(need):
        return False, 'нужна роль «%s».' % '» или «'.join(ROLE_NAMES[r] for r in sorted(need))
    if sub and not session.get('has_sub'):
        return False, 'нужна активная подписка.'
    return True, ''


def require_roles(*role_ids, sub=False):
    """Декоратор маршрута: пускает только пользователей с одной из ролей (и подпиской, если sub=True)."""
    def deco(f):
        @wraps(f)
        def w(*a, **kw):
            ok, msg = roles_ok(role_ids, sub)
            if not ok:
                deny(msg)
            return f(*a, **kw)
        return w
    return deco


def cached(key, sql, arg):
    cache = g.setdefault('_c', {})
    if (key, str(arg)) not in cache:
        cache[(key, str(arg))] = q(sql, (arg,), one=True) or abort(404)
    return cache[(key, str(arg))]


def pl_attrs(pid):
    return cached('pl', 'SELECT kind, album, compilation, created_by, is_private, is_blocked '
                        'FROM playlist WHERE playlist_id=%s', pid)


def track_attrs(tid):
    return cached('tr', 'SELECT proposed_by, status, main_artist_id FROM track WHERE track_id=%s', tid)


def own_artists():
    """Исполнители, с которыми связан текущий пользователь (artist_representative)."""
    if '_oa' not in g:
        g._oa = {r['artist_id'] for r in q('SELECT artist_id FROM artist_representative WHERE user_id=%s', (uid(),))}
    return g._oa


def is_rep_only():
    return 2 in roles() and 4 not in roles()


def playlist_ok(kind, album, comp, owner):
    """Редакционный плейлист, альбом и сборник — редактор; пользовательский — слушатель с подпиской (свой)."""
    if kind == 'Редакционный' or album or comp:
        return 4 in roles(), 'альбомы, сборники и редакционные плейлисты может менять только редактор.'
    if not (1 in roles() and session.get('has_sub')):
        return False, 'пользовательские плейлисты — только слушатель с активной подпиской.'
    if owner is not None and str(owner) != str(uid()):
        return False, 'это чужой плейлист.'
    return True, ''


def perm(table, action, row=None):
    """Проверка записи. action: new | edit | delete (delete включает снятие, блокировку и восстановление)."""
    if table in ('payment', 'refund'):
        return False, 'платежи и возвраты доступны только для чтения.'
    if not uid():
        return False, 'войдите в систему.'
    if table in ('favorite_track', 'favorite_playlist'):
        ok, msg = roles_ok([1], sub=True)
        if ok and row and str(row['user_id']) != str(uid()):
            return False, 'можно менять только своё избранное.'
        return ok, msg
    if table == 'track':
        if action == 'new':
            return roles_ok([2, 4])               # предлагает представитель; редактор — от имени представителя
        if action == 'delete':
            return roles_ok([3])                  # снятие и возврат — только решением модерации
        ok, msg = roles_ok([2, 4])
        if ok and row and 4 not in roles() and str(row.get('proposed_by')) != str(uid()):
            return False, 'представитель может менять только свои треки.'
        return ok, msg
    if table in ('track_person', 'track_featured_artist'):
        ok, msg = roles_ok([2, 4])
        if ok and row and 4 not in roles() and str(track_attrs(row['track_id'])['proposed_by']) != str(uid()):
            return False, 'представитель может менять только свои треки.'
        return ok, msg
    if table == 'lyric':
        ok, msg = roles_ok([2, 4])
        if ok and row and 4 not in roles():
            tid = row.get('track_id')
            if tid and str(track_attrs(tid)['proposed_by']) != str(uid()):
                return False, 'представитель может менять текст только своих треков.'
        return ok, msg
    if table in ('playlist', 'playlist_track'):
        if action == 'new':
            ok = 4 in roles() or (1 in roles() and bool(session.get('has_sub')))
            return ok, 'создавать плейлисты могут слушатели с подпиской и редакторы.'
        if table == 'playlist' and action == 'delete' and 3 in roles():
            return True, ''                       # модератор блокирует и разблокирует плейлисты
        p = row if table == 'playlist' else pl_attrs(row['playlist_id'])
        return playlist_ok(p['kind'], p['album'], p['compilation'], p['created_by'])
    if not WRITE.get(table):
        return False, 'раздел доступен только для просмотра.'
    return roles_ok(WRITE[table])


def perm_vals(table, vals, row=None):
    """Проверка новых значений: нельзя сделать свой плейлист редакционным, предложить трек чужого исполнителя и т.п."""
    if table == 'playlist':
        return playlist_ok(vals.get('kind'), vals.get('album'), vals.get('compilation'),
                           row['created_by'] if row else None)
    if table == 'playlist_track' and vals.get('playlist_id'):
        p = pl_attrs(vals['playlist_id'])
        return playlist_ok(p['kind'], p['album'], p['compilation'], p['created_by'])
    if table == 'track' and is_rep_only() and vals.get('main_artist_id'):
        if int(vals['main_artist_id']) not in own_artists():
            return False, 'треки можно предлагать только для своих исполнителей.'
    if table in ('track_person', 'track_featured_artist') and 4 not in roles() and vals.get('track_id'):
        if str(track_attrs(vals['track_id'])['proposed_by']) != str(uid()):
            return False, 'представитель может менять только свои треки.'
        
    if table == 'lyric' and 4 not in roles() and vals.get('track_id'):
        if str(track_attrs(vals['track_id'])['proposed_by']) != str(uid()):
            return False, 'представитель может менять текст только своих треков.'
    
    return True, ''


def can_view(table):
    if table in VIEW_ROLES:
        return bool(roles() & VIEW_ROLES[table])
    if table in OWN:
        return bool(uid())                        # свои строки (администратор — все)
    return True                                   # track, artist, playlist, subscription_plan


def view_only(table):
    return table in ('payment', 'refund') or WRITE.get(table) == set()


def annotate(table, rows):
    for r in rows:
        r['_e'] = perm(table, 'edit', r)[0]
        r['_d'] = perm(table, 'delete', r)[0]
    return rows


def fav_ok():
    return 1 in roles() and bool(session.get('has_sub'))


def show_ads():
    """Реклама: гость и слушатель без подписки (сотрудники рекламу не видят)."""
    return not session.get('has_sub') and not roles() & STAFF


def field_mode(t, c, creating=True, row=None):
    """Как поле ведёт себя в форме: skip — не показывать и не менять; session — из сессии; form — ввод пользователя."""
    f, n = c['f'], c['n']
    if 'x' in f or 'h' in f:
        return 'skip'
    if 'm' in f and not roles() & STAFF:
        return 'skip'
    if 'a' in f:
        if t['name'] == 'track' and n == 'proposed_by' and 4 in roles() and 2 not in roles():
            return 'form' if creating else 'skip'          # редактор выбирает представителя, от имени которого грузит трек
        return 'session' if creating else 'skip'
    if t['name'] == 'track' and row and is_rep_only() and row['status'] in ('Опубликован', 'Снят') and n in REP_FROZEN:
        return 'skip'                                      # опубликованный трек представитель правит только по метаданным
    return 'form'


app.jinja_env.tests['can_view'] = lambda name: can_view(name)      # {{ names|select('can_view') }}
app.jinja_env.globals.update(
    can_view=can_view, view_only=view_only, is_role=lambda n: n in roles(), ROLE_NAMES=ROLE_NAMES,
    can_new=lambda n: perm(n, 'new')[0], fav_ok=fav_ok, my_id=uid, show_ads=show_ads, field_mode=field_mode,
    is_staff=lambda: bool(roles() & STAFF), can_analytics=lambda: bool(roles() & set(ANALYTICS_ROLES)),
    TRACK_STATUSES=ENUMS['track_status'], COVER_TABLES=COVER_TABLES)


def fetch_row(t, pk):
    parts = pk.split('~')
    if len(parts) != len(t['pk']):
        abort(404)
    where = ' AND '.join('m."%s"=%%s' % k for k in t['pk'])
    return q('SELECT * FROM "%s" m WHERE %s' % (t['name'], where), parts, one=True) or abort(404)


def guard(action):
    """Декоратор CRUD-маршрутов: право на действие над таблицей и (при pk) над конкретной строкой."""
    def deco(f):
        @wraps(f)
        def w(**kw):
            t = meta(kw['table'])
            ok, msg = perm(t['name'], action, fetch_row(t, kw['pk']) if kw.get('pk') else None)
            if not ok:
                deny(msg)
            return f(**kw)
        return w
    return deco


def run_tx(fn):
    """Выполняет fn(cursor) в одной транзакции. Ошибка БД или правила → ROLLBACK и русское сообщение."""
    try:
        with db().cursor(cursor_factory=psycopg2.extras.RealDictCursor) as cur:
            res = fn(cur)
        db().commit()
        return res
    except psycopg2.Error as e:
        db().rollback()
        flash(err_text(e), 'err')
    except UserError as e:
        db().rollback()
        flash(str(e), 'err')
    return None


def log_action(cur, action, table, obj_id):
    """Журнал действий модераторов, редакторов и администраторов (таблица action_log)."""
    if roles() & STAFF and obj_id is not None:
        cur.execute('INSERT INTO action_log (user_id, action, object_type, object_id) VALUES (%s,%s,%s,%s)',
                    (uid(), action, table, obj_id))


# ───────────────────────── Вход, гость, регистрация ─────────────────────────
def check_pw(stored, given):
    if stored.startswith('pbkdf2:'):
        return check_password_hash(stored, given)
    return hmac.compare_digest(stored.encode(), given.encode())      # открытый пароль из тестовых данных дампа


def load_session():
    """Обновляет в session: user_id, nickname, roles (из user_role), has_sub (действующая подписка)."""
    u = q("SELECT user_id, nickname, EXTRACT(YEAR FROM age(CURRENT_DATE, birth_date))::int AS age "
          "FROM app_user WHERE user_id=%s AND is_active", (session['user_id'],), one=True)
    if not u:
        session.clear()
        return
    session['guest'] = False
    session['roles'] = [r['role_id'] for r in q('SELECT role_id FROM user_role WHERE user_id=%s ORDER BY role_id',
                                                (u['user_id'],))]
    session['has_sub'] = bool(q("SELECT 1 FROM subscription WHERE user_id=%s AND started_at <= CURRENT_TIMESTAMP "
                                "AND CURRENT_TIMESTAMP < expires_at AND cancelled_at IS NULL LIMIT 1",
                                (u['user_id'],)))
    session['nickname'], session['age'] = u['nickname'], u['age']


def start_session(user_id):
    session.clear()
    session['user_id'] = user_id
    load_session()


OPEN_ENDPOINTS = {'login', 'register', 'guest', 'static'}


@app.before_request
def auth_gate():
    """Без входа и без режима гостя доступны только вход, регистрация и статика."""
    if request.endpoint in OPEN_ENDPOINTS:
        return None
    if session.get('user_id'):
        load_session()                            # актуализирует роли и подписку; при блокировке очистит сессию
        if session.get('user_id'):
            return None
    if session.get('guest'):
        return None
    if request.path.startswith('/api/'):
        return jsonify(ok=False, error='Войдите в систему.'), 401
    return redirect(url_for('login'))


@app.route('/login', methods=['GET', 'POST'])
def login():
    if request.method == 'POST':
        u = q('SELECT user_id, password, is_active FROM app_user WHERE nickname=%s',
              (request.form.get('nickname', '').strip(),), one=True)
        if not u or not check_pw(u['password'], request.form.get('password', '')):
            flash('Неверный никнейм или пароль.', 'err')
        elif not u['is_active']:
            flash('Учётная запись заблокирована.', 'err')
        else:
            start_session(u['user_id'])
            flash('Вы вошли как %s.' % session['nickname'], 'success')
            return redirect(url_for('home'))
    elif session.get('user_id'):
        return redirect(url_for('home'))
    return render_template('login.html')


@app.route('/guest', methods=['GET', 'POST'])
def guest():
    session.clear()
    session['guest'] = True
    return redirect(url_for('home'))


@app.route('/logout', methods=['GET', 'POST'])
def logout():
    session.clear()
    return redirect(url_for('login'))


@app.route('/register', methods=['GET', 'POST'])
def register():
    """Регистрация: app_user (хэш пароля) и роль «Слушатель» (user_role) в одной транзакции."""
    f = request.form
    if request.method == 'POST':
        nick, pw = f.get('nickname', '').strip(), f.get('password', '')
        email, phone = f.get('email', '').strip() or None, f.get('phone', '').strip() or None
        errs = []
        try:
            bd = dt.date.fromisoformat(f.get('birth_date', ''))
            if not dt.date(1900, 1, 1) <= bd <= dt.date.today():
                errs.append('Проверьте дату рождения.')
        except ValueError:
            bd = None
            errs.append('Укажите дату рождения.')
        if not nick:
            errs.append('Укажите никнейм.')
        if not (email or phone):
            errs.append('Укажите телефон или e-mail.')
        if len(pw) < 6:
            errs.append('Пароль — не короче 6 символов.')
        if pw != f.get('password2', ''):
            errs.append('Пароли не совпадают.')
        if f.get('pd_consent') != '1':
            errs.append('Нужно согласие на обработку персональных данных.')
        if not errs:
            def tx(cur):
                cur.execute('INSERT INTO app_user (nickname, email, phone, password, birth_date, marketing_consent, '
                            'pd_consent_at) VALUES (%s,%s,%s,%s,%s,%s,LOCALTIMESTAMP) RETURNING user_id',
                            (nick, email, phone, generate_password_hash(pw, method='pbkdf2:sha256'), bd,
                             f.get('marketing_consent') == '1'))
                new_id = cur.fetchone()['user_id']
                cur.execute('INSERT INTO user_role (user_id, role_id) VALUES (%s, 1)', (new_id,))   # 1 = Слушатель
                return new_id
            new_id = run_tx(tx)
            if new_id:
                start_session(new_id)
                flash('Регистрация завершена. Добро пожаловать в «Мы.музыка»!', 'success')
                return redirect(url_for('home'))
        for e in errs:
            flash(e, 'err')
    return render_template('register.html', f=f, now_date=dt.date.today().isoformat())


@app.errorhandler(403)
def forbidden(_):
    return render_template('403.html'), 403


@app.errorhandler(404)
def not_found(_):
    return render_template('404.html'), 404


@app.context_processor
def ctx():
    me = dict(id=uid(), nick=session.get('nickname'), roles=sorted(roles()), has_sub=session.get('has_sub'),
              age=session.get('age')) if uid() else None
    return dict(T=T, GROUPS=GROUPS, GROUP_OF=GROUP_OF, me=me, guest=bool(session.get('guest')) and not me)


# ───────────────────────── Выборки ─────────────────────────
def like(s):
    return '%' + s.replace('\\', '\\\\').replace('%', '\\%').replace('_', '\\_') + '%'


def generic_rows(t):
    sel = ['m.*']
    for c in t['cols']:
        if c['t'].startswith('fk:'):
            ref = c['t'][3:]
            k, e = LBL[ref]
            sel.append('(SELECT %s FROM "%s" t WHERE t."%s"=m."%s") AS "%s__l"' % (e, ref, k, c['n'], c['n']))
            if ref in LBL_IMG:                         # миниатюра рядом с названием
                sel.append('(SELECT %s FROM "%s" t WHERE t."%s"=m."%s") AS "%s__i"' % (LBL_IMG[ref], ref, k, c['n'], c['n']))
    if t['soft']:
        sel.append('(%s) AS _dead' % t['soft']['dead'])
    where, args = [], []
    if t['name'] in OWN and not roles() & OWN_ALL:        # свои строки (администратор — все)
        where.append(OWN[t['name']])
        args.append(uid())
    names = {c['n'] for c in t['cols']}
    for k, v in request.args.items():            # универсальный фильтр ?f_<колонка>=значение
        if k.startswith('f_') and k[2:] in names:
            where.append('m."%s"=%%s' % k[2:])
            args.append(v)
    sql = 'SELECT %s FROM "%s" m %s ORDER BY %s LIMIT 500' % (
        ', '.join(sel), t['name'], ('WHERE ' + ' AND '.join(where)) if where else '', t['order'])
    rows = q(sql, args)
    for r in rows:
        r['_pk'] = '~'.join(str(r[k]) for k in t['pk'])
        r.setdefault('_dead', False)
    return annotate(t['name'], rows)


TRACK_SQL = """
SELECT m.track_id, m.title, m.status, m.duration_sec, m.audio_url, m.proposed_by, m.main_artist_id, m.genre_id,
       a.name AS artist, i.url AS cover, ar.code AS age, g.name AS genre, (m.status='Снят') AS _dead,
       m.track_id::text AS _pk, {fav} AS fav {extra},
       (SELECT d.reason FROM moderation_decision d WHERE d.track_id=m.track_id
          ORDER BY d.decided_at DESC, d.decision_id DESC LIMIT 1) AS reason,
       (SELECT string_agg(fa.name, ', ' ORDER BY f."position") FROM track_featured_artist f
          JOIN artist fa ON fa.artist_id=f.artist_id WHERE f.track_id=m.track_id) AS feats
FROM track m JOIN artist a ON a.artist_id=m.main_artist_id
JOIN age_rating ar ON ar.age_rating_id=m.age_rating_id JOIN genre g ON g.genre_id=m.genre_id
LEFT JOIN image i ON i.image_id=m.image_id {join}
WHERE {where} ORDER BY {order} {limit}"""
AGE_SQL = "(SELECT EXTRACT(YEAR FROM age(CURRENT_DATE, birth_date)) FROM app_user WHERE user_id=%s)"


def track_rows(join='', where=None, args=(), order='m.track_id', extra='', limit='', search=None):
    """Единая выдача треков. Гость — опубликованные 0+; слушатель — опубликованные по возрасту
    (birth_date → age_rating.min_age); представитель дополнительно видит свои треки во всех статусах;
    сотрудники (модератор, редактор, администратор) — все. Поиск: название, основной и совместные исполнители."""
    w, a = list(where or ['TRUE']), list(args)
    if search:
        lk = like(search)
        w.append("(m.title ILIKE %s OR a.name ILIKE %s OR EXISTS (SELECT 1 FROM track_featured_artist f2 "
                 "JOIN artist fa2 ON fa2.artist_id=f2.artist_id WHERE f2.track_id=m.track_id AND fa2.name ILIKE %s))")
        a += [lk, lk, lk]
    if not roles() & STAFF:
        if uid():
            cond, ca = "(m.status='Опубликован' AND ar.min_age <= %s)" % AGE_SQL, [uid()]
        else:
            cond, ca = "(m.status='Опубликован' AND ar.min_age <= 0)", []
        if 2 in roles():
            cond, ca = '(%s OR m.proposed_by=%%s)' % cond, ca + [uid()]
        w.append(cond)
        a += ca
    fav = ('EXISTS (SELECT 1 FROM favorite_track ft0 WHERE ft0.track_id=m.track_id AND ft0.user_id=%s)'
           if uid() else 'FALSE')
    if uid():
        a = [uid()] + a
    sql = TRACK_SQL.format(fav=fav, extra=extra, join=join, where=' AND '.join(w), order=order, limit=limit)
    return annotate('track', q(sql, a))


ARTIST_SQL = """SELECT m.artist_id, m.artist_id::text AS _pk, m.name, m.short_description, i.url AS cover, FALSE AS _dead,
 (SELECT COUNT(*) FROM track t WHERE t.main_artist_id=m.artist_id AND t.status='Опубликован') AS tracks
 FROM artist m LEFT JOIN image i ON i.image_id=m.image_id {where} ORDER BY m.name {limit}"""
PLAYLIST_SQL = """SELECT m.playlist_id, m.playlist_id::text AS _pk, m.title, m.description, m.kind, m.is_private, m.album,
 m.compilation, m.created_by, m.main_artist_id, m.release_date, m.is_blocked AS _dead, i.url AS cover,
 u.nickname AS author, ar.name AS main_artist,
 {fav} AS fav, (SELECT COUNT(*) FROM playlist_track p WHERE p.playlist_id=m.playlist_id) AS cnt
 FROM playlist m LEFT JOIN image i ON i.image_id=m.image_id JOIN app_user u ON u.user_id=m.created_by
 LEFT JOIN artist ar ON ar.artist_id=m.main_artist_id WHERE {where} ORDER BY m.playlist_id {limit}"""


def artist_rows(search=None, limit=''):
    return annotate('artist', q(ARTIST_SQL.format(where='WHERE m.name ILIKE %s' if search else '', limit=limit),
                                (like(search),) if search else ()))


def playlist_rows(search=None, favorites=False, where=None, args=(), limit=''):
    """Закрытые и заблокированные плейлисты видны только автору и сотрудникам."""
    w, a = [], []
    if search:
        w.append('m.title ILIKE %s')
        a.append(like(search))
    if not roles() & STAFF:
        if uid():
            w.append('((NOT m.is_blocked AND NOT m.is_private))')
        else:
            w.append('(NOT m.is_blocked AND NOT m.is_private)')
    if favorites:
        w.append('m.playlist_id IN (SELECT playlist_id FROM favorite_playlist WHERE user_id=%s)')
        a.append(uid())
    if where:
        w += where
        a += list(args)
    fav = 'EXISTS (SELECT 1 FROM favorite_playlist fp0 WHERE fp0.playlist_id=m.playlist_id AND fp0.user_id=%s)' \
        if uid() else 'FALSE'
    if uid():
        a = [uid()] + a
    return annotate('playlist', q(PLAYLIST_SQL.format(fav=fav, where=' AND '.join(w) or 'TRUE', limit=limit), a))


CHART_EXTRA = (', ce."position" AS pos, ce.plays_count AS plays, (SELECT c2."position" FROM chart_entry c2 '
               "WHERE c2.track_id=m.track_id AND c2.period_month=(ce.period_month - interval '1 month')::date) AS prev_pos")


def chart_months():
    return [r['m'] for r in q('SELECT DISTINCT period_month AS m FROM chart_entry ORDER BY 1 DESC')]


def chart_rows(month, limit=''):
    return track_rows(join='JOIN chart_entry ce ON ce.track_id=m.track_id', where=['ce.period_month=%s'],
                      args=[month], order='ce."position"', extra=CHART_EXTRA, limit=limit)


def greeting():
    h = dt.datetime.now().hour
    return 'Доброе утро' if 5 <= h < 12 else 'Добрый день' if h < 17 else 'Добрый вечер' if h < 23 else 'Доброй ночи'


# ───────────────────────── Витрина и экраны ─────────────────────────
@app.route('/')
def home():
    qs = request.args.get('q', '').strip()
    if qs:
        return render_template('home.html', q=qs, hello=greeting(), tracks=track_rows(search=qs, limit='LIMIT 30'),
                               artists=artist_rows(qs, limit='LIMIT 12'), playlists=playlist_rows(qs))
    months = chart_months()
    return render_template(
        'home.html', q='', hello=greeting(), chart_month=months[0] if months else None,
        tracks=track_rows(where=["m.status='Опубликован'"], order='m.published_at DESC NULLS LAST, m.track_id DESC',
                          limit='LIMIT 12'),
        chart=chart_rows(months[0], 'LIMIT 10') if months else [],
        playlists=playlist_rows(limit='LIMIT 12'), artists=artist_rows(limit='LIMIT 12'))


@app.route('/<table>')
def listing(table):
    t = meta(table)
    if not can_view(table):
        deny('раздел «%s» недоступен.' % t['title'] if uid() else 'войдите в систему, чтобы открыть раздел «%s».' % t['title'])
    qs = request.args.get('q', '').strip()
    status = request.args.get('status', '') if roles() & STAFF else ''
    if t['view'] == 'tracks':
        w, a = [], []
        if request.args.get('artist', '').isdigit():
            w.append('m.main_artist_id=%s')
            a.append(request.args['artist'])
        if status in ENUMS['track_status']:
            w.append('m.status=%s')
            a.append(status)
        if request.args.get('mine') and uid():                 # «Мои треки» представителя
            w.append('m.proposed_by=%s')
            a.append(uid())
        rows = track_rows(where=w or None, args=a, search=qs)
    elif table == 'artist':
        rows = artist_rows(qs)
    elif table == 'playlist':
        rows = playlist_rows(qs)
    else:
        rows = generic_rows(t)
    return render_template('list.html', t=t, rows=rows, group=GROUP_OF[table], q=qs, status=status,
                           mine=bool(request.args.get('mine')))


def track_picker(tid):
    rows = track_rows(where=['m.track_id=%s'], args=[tid])
    if not rows:
        flash('Трек не найден или недоступен для вашего возраста.', 'err')
        abort(404)
    return rows[0]


def my_playlists():
    """Плейлисты, в которые текущий пользователь может добавлять треки."""
    if not uid():
        return []
    rows = q("SELECT playlist_id, title, kind, album, compilation, created_by, is_blocked FROM playlist "
             "WHERE created_by=%s OR kind='Редакционный' ORDER BY title", (uid(),))
    return [r for r in rows if not (r['album'] or r['compilation'] or r['is_blocked']) and perm('playlist', 'edit', r)[0]]


@app.route('/track/<int:tid>')
def track_detail(tid):
    tr = track_picker(tid)
    info = q("""SELECT m.created_at, m.published_at, m.phonogram_source, m.audio_url, lb.name AS label, u.nickname AS proposer
                FROM track m LEFT JOIN label lb ON lb.label_id=m.label_id JOIN app_user u ON u.user_id=m.proposed_by
                WHERE m.track_id=%s""", (tid,), one=True)
    feats = q('SELECT a.artist_id, a.name FROM track_featured_artist f JOIN artist a ON a.artist_id=f.artist_id '
              'WHERE f.track_id=%s ORDER BY f."position"', (tid,))
    persons = q('SELECT p.name, tp.role FROM track_person tp JOIN person p ON p.person_id=tp.person_id '
                'WHERE tp.track_id=%s ORDER BY tp.role, p.name', (tid,))
    lyrics = q('SELECT lyric_id, "text" FROM lyric WHERE track_id=%s ORDER BY lyric_id', (tid,))
    similar = track_rows(where=['m.track_id<>%s', '(m.genre_id=%s OR m.main_artist_id=%s)'],
                         args=[tid, tr['genre_id'], tr['main_artist_id']], limit='LIMIT 8')
    owner = str(tr['proposed_by']) == str(uid())
    history = q("""SELECT d.decided_at, d.decision, d.reason, u.nickname FROM moderation_decision d
                   JOIN app_user u ON u.user_id=d.moderator_id WHERE d.track_id=%s ORDER BY d.decided_at DESC""",
                (tid,)) if (roles() & STAFF or owner) else []
    return render_template('track_detail.html', r=tr, info=info, feats=feats, persons=persons, lyrics=lyrics,
                           similar=similar, history=history, playlists=my_playlists())


@app.route('/artist/<int:aid>')
def artist_detail(aid):
    a = q('SELECT a.artist_id, a.name, a.short_description, i.url AS cover FROM artist a '
          'LEFT JOIN image i ON i.image_id=a.image_id WHERE a.artist_id=%s', (aid,), one=True) or abort(404)
    a['_pk'] = str(aid)
    a['_e'], a['_d'] = perm('artist', 'edit')[0], perm('artist', 'delete')[0]
    listeners = q('SELECT users_count, period_month FROM artist_user_count WHERE artist_id=%s '
                  'ORDER BY period_month DESC LIMIT 1', (aid,), one=True)
    tracks = track_rows(where=['(m.main_artist_id=%s OR EXISTS (SELECT 1 FROM track_featured_artist fx '
                               'WHERE fx.track_id=m.track_id AND fx.artist_id=%s))'], args=[aid, aid], limit='LIMIT 50')
    albums = playlist_rows(where=['m.album AND m.main_artist_id=%s'], args=[aid])
    playlists = playlist_rows(where=['NOT m.album AND EXISTS (SELECT 1 FROM playlist_track px JOIN track tx '
                                     'ON tx.track_id=px.track_id WHERE px.playlist_id=m.playlist_id '
                                     'AND tx.main_artist_id=%s)'], args=[aid])
    return render_template('artist_detail.html', a=a, listeners=listeners, tracks=tracks, albums=albums,
                           playlists=playlists)


@app.route('/playlist/<int:pid>')
def playlist_detail(pid):
    p = pl_attrs(pid)
    if (p['is_blocked'] or p['is_private']) and not roles() & STAFF and str(p['created_by']) != str(uid()):
        deny('плейлист закрыт автором или заблокирован.')
    pl = playlist_rows(where=['m.playlist_id=%s'], args=[pid])[0]
    tracks = track_rows(join='JOIN playlist_track pt ON pt.track_id=m.track_id', where=['pt.playlist_id=%s'],
                        args=[pid], order='pt."position"')
    can_edit_tracks = perm('playlist_track', 'edit', {'playlist_id': pid})[0] and not (p['album'] or p['compilation'])
    return render_template('playlist_detail.html', p=pl, tracks=tracks, can_edit_tracks=can_edit_tracks)


@app.route('/playlist/<int:pid>/tracks')
def playlist_tracks(pid):
    return redirect(url_for('playlist_detail', pid=pid))


@app.route('/charts')
def charts():
    months = chart_months()
    sel = months[0] if months else None
    try:
        chosen = dt.date.fromisoformat(request.args.get('m', ''))
        sel = chosen if chosen in months else sel
    except ValueError:
        pass
    return render_template('charts.html', months=months, sel=sel, rows=chart_rows(sel) if sel else [])


@app.post('/track/<int:tid>/add-to-playlist')
def add_to_playlist(tid):
    """Добавление трека в плейлист: позиция = последняя + 1, обновляется дата плейлиста."""
    try:
        pid = int(request.form.get('pid', ''))
    except ValueError:
        abort(400)
    p = pl_attrs(pid)
    ok, msg = playlist_ok(p['kind'], p['album'], p['compilation'], p['created_by'])
    if not ok:
        deny(msg)
    track_picker(tid)

    def tx(cur):
        cur.execute('SELECT 1 FROM playlist_track WHERE playlist_id=%s AND track_id=%s', (pid, tid))
        if cur.fetchone():
            raise UserError('Этот трек уже есть в плейлисте.')
        cur.execute('SELECT COALESCE(MAX("position"), 0) + 1 AS n FROM playlist_track WHERE playlist_id=%s', (pid,))
        cur.execute('INSERT INTO playlist_track (playlist_id, track_id, "position") VALUES (%s,%s,%s)',
                    (pid, tid, cur.fetchone()['n']))
        cur.execute('UPDATE playlist SET updated_at=GREATEST(LOCALTIMESTAMP, created_at) WHERE playlist_id=%s', (pid,))
        log_action(cur, 'добавление трека в плейлист', 'playlist', pid)
        return True
    if run_tx(tx):
        flash('Трек добавлен в плейлист.', 'success')
    return redirect(request.referrer or url_for('track_detail', tid=tid))


@app.post('/playlist/<int:pid>/remove-track/<int:tid>')
def remove_from_playlist(pid, tid):
    p = pl_attrs(pid)
    ok, msg = playlist_ok(p['kind'], p['album'], p['compilation'], p['created_by'])
    if not ok:
        deny(msg)

    def tx(cur):
        cur.execute('DELETE FROM playlist_track WHERE playlist_id=%s AND track_id=%s', (pid, tid))
        cur.execute('UPDATE playlist SET updated_at=GREATEST(LOCALTIMESTAMP, created_at) WHERE playlist_id=%s', (pid,))
        log_action(cur, 'удаление трека из плейлиста', 'playlist', pid)
        return True
    if run_tx(tx):
        flash('Трек убран из плейлиста.', 'success')
    return redirect(request.referrer or url_for('playlist_detail', pid=pid))


@app.route('/admin/representatives', methods=['GET', 'POST'])
@require_roles(5)
def assign_representative():
    """Администратор связывает пользователя с исполнителем и выдаёт ему роль «Представитель исполнителя»."""
    if request.method == 'POST':
        try:
            u_id, a_id = int(request.form['user_id']), int(request.form['artist_id'])
        except (KeyError, ValueError):
            abort(400)

        def tx(cur):
            cur.execute('INSERT INTO artist_representative (user_id, artist_id) VALUES (%s,%s)', (u_id, a_id))
            cur.execute('INSERT INTO user_role (user_id, role_id) VALUES (%s, 2) ON CONFLICT DO NOTHING', (u_id,))
            log_action(cur, 'назначение представителя', 'artist', a_id)
            return True
        if run_tx(tx):
            flash('Представитель назначен: связь с исполнителем создана, роль выдана.', 'success')
        return redirect(url_for('assign_representative'))
    return render_template(
        'assign_rep.html',
        users=q('SELECT user_id, nickname FROM app_user WHERE is_active ORDER BY nickname'),
        artists=q('SELECT artist_id, name FROM artist ORDER BY name'),
        links=q('SELECT r.user_id, r.artist_id, u.nickname, a.name FROM artist_representative r '
                'JOIN app_user u ON u.user_id=r.user_id JOIN artist a ON a.artist_id=r.artist_id ORDER BY a.name, u.nickname'))


# ───────────────────────── Избранное ─────────────────────────
def require_fav():
    if not fav_ok():
        deny('избранное доступно слушателям с активной подпиской.' if uid() else 'войдите в систему.')


@app.route('/favorites')
def favorites():
    tracks = playlists = []
    if fav_ok():
        tracks = track_rows(join='JOIN favorite_track fv ON fv.track_id=m.track_id', where=['fv.user_id=%s'],
                            args=[uid()], order='fv.added_at DESC')
        playlists = playlist_rows(favorites=True)
    return render_template('favorites.html', tracks=tracks, playlists=playlists,
                           tab='playlists' if request.args.get('tab') == 'playlists' else 'tracks')


@app.post('/favorite/track/<int:tid>')
def favorite_track_toggle(tid):
    """Нажатие добавляет трек в избранное, повторное — убирает (составной PK user_id + track_id)."""
    require_fav()
    ok = q("SELECT 1 FROM track t JOIN age_rating ar ON ar.age_rating_id=t.age_rating_id "
           "WHERE t.track_id=%%s AND t.status='Опубликован' AND ar.min_age <= %s" % AGE_SQL, (tid, uid()), one=True)

    def tx(cur):
        cur.execute('DELETE FROM favorite_track WHERE user_id=%s AND track_id=%s', (uid(), tid))
        if cur.rowcount:
            return 'removed'
        if not ok:
            raise UserError('Трек недоступен: он не опубликован или не подходит по возрасту.')
        cur.execute('INSERT INTO favorite_track (user_id, track_id) VALUES (%s,%s)', (uid(), tid))
        return 'added'
    res = run_tx(tx)
    if res:
        flash('Трек добавлен в избранное.' if res == 'added' else 'Трек убран из избранного.', 'success')
    return redirect(request.referrer or url_for('favorites'))


@app.post('/favorite/playlist/<int:pid>')
def favorite_playlist_toggle(pid):
    require_fav()
    p = pl_attrs(pid)

    def tx(cur):
        cur.execute('DELETE FROM favorite_playlist WHERE user_id=%s AND playlist_id=%s', (uid(), pid))
        if cur.rowcount:
            return 'removed'
        if p['is_private'] or p['is_blocked']:           # то же правило проверяет триггер БД
            raise UserError('Плейлист нельзя добавить в избранное: он приватный или заблокирован.')
        cur.execute('INSERT INTO favorite_playlist (user_id, playlist_id) VALUES (%s,%s)', (uid(), pid))
        return 'added'
    res = run_tx(tx)
    if res:
        flash('Плейлист добавлен в избранное.' if res == 'added' else 'Плейлист убран из избранного.', 'success')
    return redirect(request.referrer or url_for('favorites', tab='playlists'))


# ───────────────────────── Формы и CRUD ─────────────────────────
def fk_options(t):
    """Варианты для <select> внешних ключей: id, читаемое название, адрес превью (если у объекта есть обложка)."""
    opts = {}
    for c in t['cols']:
        if c['t'].startswith('fk:') and field_mode(t, c) == 'form':
            ref = c['t'][3:]
            k, e = LBL[ref]
            cond = ''
            if t['name'] == 'track' and c['n'] == 'main_artist_id' and is_rep_only():
                cond = 'WHERE t.artist_id IN (SELECT artist_id FROM artist_representative WHERE user_id=%d)' % uid()
            if t['name'] == 'track' and c['n'] == 'proposed_by':          # редактор выбирает среди представителей
                cond = 'WHERE t.user_id IN (SELECT user_id FROM artist_representative)'
            opts[c['n']] = q('SELECT t."%s" AS id, %s AS lbl, %s AS img FROM "%s" t %s ORDER BY 2' % (
                k, e, LBL_IMG.get(ref, 'NULL'), ref, cond))
    return opts


def parse_form(t, creating, row=None):
    vals, errs = {}, []
    for c in t['cols']:
        n, f = c['n'], c['f']
        mode = field_mode(t, c, creating, row)
        if mode == 'skip':
            continue
        if mode == 'session':                         # автор, модератор, владелец — из сессии
            vals[n] = uid()
            continue
        lst = request.form.getlist(n)
        raw = (lst[-1] if lst else '').strip()
        if c['t'] == 'bool':
            v = raw == '1'
        elif raw == '':
            if (c['t'] == 'pass' and not creating) or 'd' in f:
                continue
            v = None
        else:
            v = raw
        if v is None and 'r' in f:
            errs.append('Поле «%s» обязательно.' % c['label'].split(' (')[0])
        if isinstance(v, str) and n in ('url', 'audio_url') and v.startswith('/'):
            v = request.host_url.rstrip('/') + v           # локальные файлы → абсолютный URL (CHECK из дампа)
        if c['t'] == 'pass' and v:
            v = generate_password_hash(v, method='pbkdf2:sha256')
        vals[n] = v
    if t['name'] == 'playlist' and not roles() & STAFF:
        vals['kind'] = 'Пользовательский'
        vals['album'] = False
        vals['compilation'] = False
        vals['is_blocked'] = False
        vals['main_artist_id'] = None
        vals['release_date'] = None
    return vals, errs


MAX_IMG = 2 * 1024 * 1024
IMG_SIGS = ((b'\x89PNG\r\n\x1a\n', 'png'), (b'\xff\xd8\xff', 'jpg'), (b'GIF87a', 'gif'), (b'GIF89a', 'gif'))


def bad_image_url(url):
    """Ссылка на картинку должна вести на файл, а не на страницу (например, /wiki/Файл:… в Википедии)."""
    u = urlparse(url)
    host = (u.hostname or '').lower()
    if not url.lower().startswith(('http://', 'https://')):
        return 'Адрес обложки должен начинаться с http:// или https://.'
    if '/wiki/' in u.path or (host.endswith(('wikipedia.org', 'wikimedia.org')) and host != 'upload.wikimedia.org'):
        return ('Это ссылка на страницу, а не на файл. Откройте картинку, скопируйте «прямую ссылку» '
                '(upload.wikimedia.org/…/имя.jpg) и вставьте её.')
    return None


def read_cover():
    """Обложка: файл cover_file или адрес cover_url. None — не задана, False — ошибка (сообщение уже показано)."""
    f = request.files.get('cover_file')
    if f and f.filename:
        data = f.read(MAX_IMG + 1)
        ext = next((e for sig, e in IMG_SIGS if data.startswith(sig)), None)
        if data[:4] == b'RIFF' and data[8:12] == b'WEBP':
            ext = 'webp'
        if len(data) > MAX_IMG:
            flash('Файл больше 2 МБ.', 'err')
        elif ext is None or f.filename.rsplit('.', 1)[-1].lower() not in ('png', 'jpg', 'jpeg', 'gif', 'webp'):
            flash('Допустимые форматы обложки: PNG, JPG, GIF, WEBP.', 'err')
        else:
            return 'file', data, ext
        return False
    url = request.form.get('cover_url', '').strip()
    if url:
        if url.startswith('/'):
            url = request.host_url.rstrip('/') + url
        msg = bad_image_url(url)
        if msg:
            flash(msg, 'err')
            return False
        return 'url', url, None
    return None


def save_row(cur, t, vals, pk, cover, saved):
    """Сохранение строки (и обложки) одной транзакцией + журнал + побочные эффекты модерации."""
    if cover:
        if cover[0] == 'file':
            os.makedirs(os.path.join(app.static_folder, 'images'), exist_ok=True)
            name = '%s.%s' % (secrets.token_hex(8), cover[2])
            path = os.path.join(app.static_folder, 'images', name)
            with open(path, 'wb') as fh:
                fh.write(cover[1])
            saved.append(path)
            url = request.host_url.rstrip('/') + '/static/images/' + name
        else:
            url = cover[1]
        cur.execute('SELECT image_id, uploaded_by FROM image WHERE url=%s', (url,))
        ex = cur.fetchone()
        if ex and t['name'] == 'playlist' and str(ex['uploaded_by']) != str(uid()):
            raise UserError('Обложка плейлиста должна быть загружена его автором: это изображение чужое.')
        if ex:
            vals['image_id'] = ex['image_id']
        else:
            cur.execute('INSERT INTO image (url, uploaded_by) VALUES (%s,%s) RETURNING image_id', (url, uid()))
            vals['image_id'] = cur.fetchone()['image_id']
    cols = list(vals)
    single = len(t['pk']) == 1
    if pk:
        where = ' AND '.join('m."%s"=%%s' % k for k in t['pk'])
        extra = ', updated_at=GREATEST(LOCALTIMESTAMP, created_at)' if t['name'] == 'playlist' else ''
        cur.execute('UPDATE "%s" m SET %s%s WHERE %s' % (t['name'], ', '.join('"%s"=%%s' % c for c in cols), extra, where),
                    [vals[c] for c in cols] + pk.split('~'))
        n = cur.rowcount
        obj_id = int(pk) if single else None
    else:
        cur.execute('INSERT INTO "%s" (%s) VALUES (%s)%s' % (
            t['name'], ', '.join('"%s"' % c for c in cols), ', '.join(['%s'] * len(cols)),
            ' RETURNING "%s"' % t['pk'][0] if single else ''), [vals[c] for c in cols])
        n = 1
        obj_id = cur.fetchone()[t['pk'][0]] if single else None
    if n:
        log_action(cur, 'изменение' if pk else 'создание', t['name'], obj_id)
        if t['name'] == 'moderation_decision' and not pk:        # решение модератора меняет статус трека
            st = {'Одобрен': 'Опубликован', 'Отклонён': 'Отклонён', 'Снят': 'Снят'}[vals['decision']]
            cur.execute("UPDATE track SET status=%s, published_at=CASE WHEN %s='Опубликован' "
                        "THEN COALESCE(published_at, CURRENT_DATE) ELSE published_at END WHERE track_id=%s",
                        (st, st, vals['track_id']))
            log_action(cur, 'решение модерации: ' + vals['decision'], 'track', int(vals['track_id']))
        if t['name'] == 'lyric' and is_rep_only() and vals.get('track_id'):
            cur.execute("UPDATE track SET status='На модерации' "
                        "WHERE track_id=%s AND status IN ('Опубликован','Снят','Отклонён')",
                        (vals['track_id'],))
    
    return n


def form_view(t, pk=None):
    row = fetch_row(t, pk) if pk else None
    creating = not pk
    vals = {c['n']: c['dv'] for c in t['cols']}
    if request.method == 'GET':
        if row:
            vals = dict(row, password=None)
        else:
            for k, v in request.args.items():           # предзаполнение: /moderation_decision/new?track_id=6&decision=Снят
                if k in vals and field_mode(t, next(c for c in t['cols'] if c['n'] == k)) == 'form':
                    vals[k] = v
    frozen = bool(t['name'] == 'track' and row and is_rep_only() and row['status'] in ('Опубликован', 'Снят'))
    if request.method == 'POST':
        vals, errs = parse_form(t, creating, row)
        ok, msg = perm_vals(t['name'], vals, row)
        if not ok:
            deny(msg)
        cover = read_cover() if t['name'] in COVER_TABLES else None
        if cover is False:
            errs.append('Исправьте обложку и сохраните снова.')
        if t['name'] in COVER_TABLES and cover is None and request.form.get('cover_clear') == '1':
            vals['image_id'] = None
        if t['name'] == 'track' and row and is_rep_only() and row['status'] == 'Отклонён':
            vals['status'] = 'На модерации'                # исправленный трек уходит на повторную проверку
        if t['name'] == 'track' and row and is_rep_only() and row['status'] in ('Опубликован', 'Снят'):
            changed = False
            # 1) сравнить текст песни (lyric_text) со старым текстом из таблицы lyric
            ltext_now = (request.form.get('lyric_text') or '').strip()
            old_lyric = (q('SELECT "text" FROM lyric WHERE track_id=%s', (row['track_id'],), one=True) or {}).get('text') or ''
            if ltext_now != old_lyric:
                changed = True
            # 1.1) сравнить соисполнителей (track_featured_artist)
            if not changed:
                main_aid = int(vals.get('main_artist_id') or row.get('main_artist_id') or 0)
                new_feats = []
                for x in request.form.getlist('feat_artist_id'):
                    if x.isdigit() and int(x) != main_aid and int(x) not in new_feats:
                        new_feats.append(int(x))
                old_feats = [r['artist_id'] for r in q('SELECT artist_id FROM track_featured_artist WHERE track_id=%s ORDER BY "position"', (row['track_id'],))]
                if new_feats != old_feats:
                    changed = True
            # 1.2) сравнить авторов (track_person)
            if not changed:
                new_persons = set()
                for pid, role in zip(request.form.getlist('person_id'), request.form.getlist('person_role')):
                    if pid.isdigit() and role in ENUMS['person_role']:
                        new_persons.add((int(pid), role))
                old_persons = {(r['person_id'], r['role']) for r in q('SELECT person_id, role FROM track_person WHERE track_id=%s', (row['track_id'],))}
                if new_persons != old_persons:
                    changed = True
            # 2) сравнить остальные поля из формы
            if not changed:
                for k, v in vals.items():
                    if k == 'status':
                        continue
                    old = row.get(k)
                    if isinstance(old, bool) or isinstance(v, bool):
                        same = bool(v) == bool(old)
                    else:
                        same = ('' if v is None else str(v).strip()) == ('' if old is None else str(old).strip())
                    if not same:
                        changed = True
                        break
            # 3) если менялась обложка (файл/URL/снятие)
            if not changed and (request.files.get('cover_file') or (request.form.get('cover_url') or '').strip()
                                or request.form.get('cover_clear') == '1'):
                changed = True
            if changed:
                vals['status'] = 'На модерации'
        for e in errs:
            flash(e, 'err')
        if not errs:
            saved = []
            n = run_tx(lambda cur: save_row(cur, t, vals, pk, cover, saved))
            if not n:
                for p in saved:
                    os.path.exists(p) and os.remove(p)      # транзакция откатилась — файл не нужен
            if n:
                if t['name'] == 'track':
                    ltext = (request.form.get('lyric_text') or '').strip()
                    prop_id = vals.get('proposed_by') or uid()
                    tid_new = int(pk) if pk else (q('SELECT track_id FROM track WHERE proposed_by=%s '
                                                    'ORDER BY track_id DESC LIMIT 1', (prop_id,), one=True) or {}).get('track_id')
                    if tid_new:
                        if ltext:
                            write('INSERT INTO lyric (track_id, "text") VALUES (%s,%s) '
                                  'ON CONFLICT (track_id) DO UPDATE SET "text"=EXCLUDED."text"', (tid_new, ltext))
                        else:
                            write('DELETE FROM lyric WHERE track_id=%s', (tid_new,))

                        # Сохранение соисполнителей (track_featured_artist)
                        write('DELETE FROM track_featured_artist WHERE track_id=%s', (tid_new,))
                        main_aid = int(vals.get('main_artist_id') or (row['main_artist_id'] if row else 0) or 0)
                        seen_a = {main_aid}
                        pos = 1
                        for raw_aid in request.form.getlist('feat_artist_id'):
                            if raw_aid.isdigit():
                                aid = int(raw_aid)
                                if aid not in seen_a:
                                    seen_a.add(aid)
                                    write('INSERT INTO track_featured_artist (track_id, artist_id, "position") VALUES (%s,%s,%s)',
                                          (tid_new, aid, pos))
                                    pos += 1

                        # Сохранение авторов музыки и текста (track_person)
                        write('DELETE FROM track_person WHERE track_id=%s', (tid_new,))
                        seen_p = set()
                        for raw_pid, role in zip(request.form.getlist('person_id'), request.form.getlist('person_role')):
                            if raw_pid.isdigit() and role in ENUMS['person_role']:
                                key = (int(raw_pid), role)
                                if key not in seen_p:
                                    seen_p.add(key)
                                    write('INSERT INTO track_person (track_id, person_id, role) VALUES (%s,%s,%s)',
                                          (tid_new, key[0], role))

                flash('Запись сохранена.', 'success')
                return redirect(url_for('listing', table=t['name']))
            if n == 0:
                flash('Запись не найдена.', 'err')
        vals = {c['n']: (request.form.getlist(c['n']) or [''])[-1] for c in t['cols']}
    cur_cover = None
    if t['name'] in COVER_TABLES and row and row.get('image_id'):
        cur_cover = (q('SELECT url FROM image WHERE image_id=%s', (row['image_id'],), one=True) or {}).get('url')
    lyric_text = ''
    all_artists, all_persons, cur_feats, cur_persons = [], [], [], []
    if t['name'] == 'track':
        all_artists = q('SELECT artist_id AS id, name AS lbl FROM artist ORDER BY name')
        all_persons = q('SELECT person_id AS id, name AS lbl FROM person ORDER BY name')
        if row:
            lr = q('SELECT "text" FROM lyric WHERE track_id=%s', (row['track_id'],), one=True)
            lyric_text = lr['text'] if lr else ''
            cur_feats = [r['artist_id'] for r in q('SELECT artist_id FROM track_featured_artist WHERE track_id=%s ORDER BY "position"', (row['track_id'],))]
            cur_persons = q('SELECT person_id, role FROM track_person WHERE track_id=%s', (row['track_id'],))
    return render_template('form.html', t=t, pk=pk, row=row, vals=vals, opts=fk_options(t), cur_cover=cur_cover,
                           frozen=frozen, lyric_text=lyric_text,
                           all_artists=all_artists, all_persons=all_persons,
                           cur_feats=cur_feats, cur_persons=cur_persons)

@app.route('/<table>/new', methods=['GET', 'POST'])
@guard('new')
def new(table):
    return form_view(meta(table))


@app.route('/<table>/<path:pk>/edit', methods=['GET', 'POST'])
@guard('edit')
def edit(table, pk):
    return form_view(meta(table), pk)


def soft_or_hard(table, pk, restore=False):
    t = meta(table)
    parts = pk.split('~')
    where = ' AND '.join('"%s"=%%s' % k for k in t['pk'])
    if t['soft']:
        sql = 'UPDATE "%s" SET %s WHERE %s' % (t['name'], t['soft']['res' if restore else 'dele'], where)
        msg = 'Запись восстановлена.' if restore else 'Запись деактивирована (мягкое удаление).'
        act = 'восстановление' if restore else 'деактивация'
    else:
        sql, msg, act = 'DELETE FROM "%s" WHERE %s' % (t['name'], where), 'Запись удалена.', 'удаление'

    def tx(cur):
        cur.execute(sql, parts)
        if cur.rowcount and len(parts) == 1:
            log_action(cur, act, t['name'], int(parts[0]))
        return cur.rowcount
    if run_tx(tx):
        flash(msg, 'success')
    return redirect(request.referrer or url_for('listing', table=table))


@app.post('/<table>/<path:pk>/delete')
@guard('delete')
def delete(table, pk):
    if table == 'track':      # снятие трека оформляется решением модерации (причина обязательна)
        return redirect(url_for('new', table='moderation_decision', track_id=pk, decision='Снят'))
    return soft_or_hard(table, pk)


@app.post('/<table>/<path:pk>/restore')
@guard('delete')
def restore(table, pk):
    if table == 'track':      # возврат в каталог — тоже решением модерации
        return redirect(url_for('new', table='moderation_decision', track_id=pk, decision='Одобрен'))
    if not meta(table)['soft']:
        abort(404)
    return soft_or_hard(table, pk, True)


# ───────────────────────── API прослушиваний ─────────────────────────
@app.post('/api/listening')
def api_listening():
    """Запись прослушивания: только для вошедшего пользователя, опубликованный трек, возраст по birth_date."""
    d = request.get_json(force=True, silent=True) or {}
    if not uid():
        return jsonify(ok=False, error='Гостям прослушивания не записываются.'), 401
    try:
        r = q("""INSERT INTO listening (user_id, track_id, seconds_played)
                 SELECT u.user_id, t.track_id, 0 FROM app_user u, track t
                 JOIN age_rating ar ON ar.age_rating_id=t.age_rating_id
                 WHERE u.user_id=%s AND t.track_id=%s AND u.is_active AND t.status='Опубликован'
                   AND ar.min_age <= EXTRACT(YEAR FROM age(CURRENT_DATE, u.birth_date))
                 RETURNING listening_id""", (uid(), int(d.get('track_id', 0))), commit=True)
    except (psycopg2.Error, ValueError, TypeError) as e:
        db().rollback()
        return jsonify(ok=False, error=err_text(e) if isinstance(e, psycopg2.Error) else 'Неверный запрос'), 400
    if not r:
        return jsonify(ok=False, error='Трек недоступен этому слушателю (статус или возрастной рейтинг).'), 403
    return jsonify(ok=True, id=r[0]['listening_id'])


@app.post('/api/listening/<int:lid>')
def api_listening_progress(lid):
    d = request.get_json(force=True, silent=True) or {}
    try:
        q('UPDATE listening SET seconds_played=GREATEST(seconds_played, %s) WHERE listening_id=%s AND user_id=%s',
          (max(int(d.get('seconds', 0)), 0), lid, uid() or 0), commit=True)
    except (psycopg2.Error, ValueError, TypeError):
        db().rollback()
        return jsonify(ok=False), 400
    return jsonify(ok=True)


# ───────────────────────── Аналитика (4 запроса с JOIN) ─────────────────────────
SQL_TOP = """
SELECT t.title, a.name AS artist, g.name AS genre, ar.code AS age, COUNT(l.listening_id) AS plays,
       COUNT(DISTINCT l.user_id) AS listeners, COALESCE(SUM(l.seconds_played), 0) AS seconds
FROM track t JOIN artist a ON a.artist_id = t.main_artist_id JOIN genre g ON g.genre_id = t.genre_id
JOIN age_rating ar ON ar.age_rating_id = t.age_rating_id LEFT JOIN listening l ON l.track_id = t.track_id
WHERE t.status = 'Опубликован' GROUP BY t.track_id, t.title, a.name, g.name, ar.code
ORDER BY plays DESC, seconds DESC, t.title LIMIT 10"""
SQL_LISTENERS = """
SELECT a.name AS artist, to_char(date_trunc('month', l.started_at), 'YYYY-MM') AS period,
       COUNT(DISTINCT l.user_id) AS listeners, COUNT(*) AS plays, c.users_count AS stored
FROM listening l JOIN track t ON t.track_id = l.track_id JOIN artist a ON a.artist_id = t.main_artist_id
LEFT JOIN artist_user_count c ON c.artist_id = a.artist_id AND c.period_month = date_trunc('month', l.started_at)::date
GROUP BY a.artist_id, a.name, date_trunc('month', l.started_at), c.users_count
ORDER BY period DESC, listeners DESC, a.name"""
SQL_SUBS = """
SELECT s.subscription_id AS sid, p.name AS plan, p.price, s.started_at, s.expires_at, s.cancelled_at,
       pm.amount AS paid, COALESCE(rf.refunded, 0) AS refunded,
       CASE WHEN s.cancelled_at IS NOT NULL THEN 'Отменена' WHEN s.expires_at > LOCALTIMESTAMP THEN 'Активна'
            ELSE 'Истекла' END AS status
FROM subscription s JOIN subscription_plan p ON p.plan_id = s.plan_id
LEFT JOIN payment pm ON pm.subscription_id = s.subscription_id
LEFT JOIN (SELECT payment_id, SUM(amount) AS refunded FROM refund GROUP BY payment_id) rf ON rf.payment_id = pm.payment_id
{where} ORDER BY s.started_at DESC"""
SQL_PL = """
SELECT p.title AS playlist, pt."position" AS pos, t.title, a.name AS artist, g.name AS genre, ar.code AS age, t.duration_sec
FROM playlist p JOIN playlist_track pt ON pt.playlist_id = p.playlist_id JOIN track t ON t.track_id = pt.track_id
JOIN artist a ON a.artist_id = t.main_artist_id JOIN genre g ON g.genre_id = t.genre_id
JOIN age_rating ar ON ar.age_rating_id = t.age_rating_id {where} ORDER BY p.title, pt."position\""""


def analytics():
    only = request.args.get('active') == '1'
    pl = request.args.get('pl') or ''
    return render_template(
        'analytics.html', top=q(SQL_TOP), listeners=q(SQL_LISTENERS), only=only, pl=pl,
        subs=q(SQL_SUBS.format(where="WHERE s.cancelled_at IS NULL AND s.expires_at > LOCALTIMESTAMP" if only else '')),
        ptracks=q(SQL_PL.format(where='WHERE p.playlist_id=%s' if pl else ''), (pl,) if pl else ()),
        playlists=q('SELECT playlist_id, title FROM playlist ORDER BY title'))


if ANALYTICS_ROLES:
    analytics = require_roles(*ANALYTICS_ROLES)(analytics)
app.add_url_rule('/analytics', 'analytics', analytics)


if __name__ == '__main__':
    app.run(debug=True)
