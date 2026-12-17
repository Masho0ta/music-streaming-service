## 1. Подключение к базе данных

| Параметр | Значение |
|---|---|
| СУБД | PostgreSQL 14+ (UTF-8) |
| Хост | `localhost` |
| Порт | `5432` |
| База данных | `music_streaming` |
| Пользователь | `postgres` |
| Пароль | `postgres` |

```text
postgresql://postgres:postgres@localhost:5432/music_streaming
```

Параметры можно переопределить переменными окружения `DB_HOST`, `DB_PORT`, `DB_NAME`, `DB_USER`, `DB_PASSWORD` и `SECRET_KEY`. Если они не заданы, используются значения выше.

## 2. Создание таблиц и загрузка данных

Структура таблиц, ENUM, ограничения, триггеры и тестовые данные находятся в дампе `music_streaming.sql`.

```bash
psql -h localhost -U postgres -d postgres -c "CREATE DATABASE music_streaming ENCODING 'UTF8' TEMPLATE template0;"
psql -h localhost -U postgres -d music_streaming -f music_streaming.sql
```

Дамп также можно выполнить в pgAdmin (Query Tool или PSQL Tool).

## 3. Запуск приложения

```bash
python -m venv venv

# Windows:
venv\Scripts\activate
# Linux / macOS:
source venv/bin/activate

pip install -r requirements.txt
python app.py
```

Откройте в браузере: http://127.0.0.1:5000

## 4. Тестовые учётные записи

| Никнейм | Пароль | Роли | Что можно проверить |
|---|---|---|---|
| `patrick_bateman` | `dorsia_830` | Администратор, Модератор, Редактор | Доступ ко всем 27 таблицам (`payment` и `refund` только для чтения), пользователи, роли, представители (`/admin/representatives`), подписки |
| Гость (без входа) | — | Неавторизованный | Опубликованные треки 0+, реклама, запрет избранного и истории |
| `tylerderden` | `project_mayhem` | Слушатель (с подпиской) | Треки по возрасту, плейлисты, избранное, отключение рекламы |
| `JonnySilverhand` | `cyberpunk` | Слушатель (без подписки) | Реклама, запрет на создание плейлистов и избранное |
| `mia_wallace` | `royale_with_cheese` | Слушатель (без подписки), Представитель исполнителя | Предложение треков (только привязанных артистов), изменение названия, текста, авторов и соисполнителей (с возвратом на модерацию) |
| `officer_k` | `baseline_test` | Модератор | Все треки (включая «На модерации» и «Снят»), одобрение/отклонение/снятие с причиной, блокировка плейлистов, аналитика и аудит |
| `benan` | `<ПАРОЛЬ_BENAN>` | Слушатель, Редактор | Справочники, создание исполнителей (`artist`) и авторов (`person`), альбомы, сборники, редакционные плейлисты |
