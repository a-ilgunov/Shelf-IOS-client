# Полка — iOS-клиент

SwiftUI-клиент проекта «Полка» (iOS 17+). Серверная часть: [alina965/Shelf](https://github.com/alina965/Shelf).

## Режимы запуска

| Режим | Как включить | Что используется |
|---|---|---|
| Стенд (по умолчанию) | — | User, Catalog и Community — настоящие сервисы. Collection отвечает тестовыми ответами по контракту ([CollectionAPI.md](CollectionAPI.md)) |
| Офлайн | аргумент запуска `-ShelfMocks YES` | все данные тестовые; так запускаются UI-тесты |

Аргументы запуска уже есть в схеме Shelf (Edit Scheme → Run → Arguments), по умолчанию выключены.

## Локальный стенд

Пока арендованного сервера нет, все готовые сервисы поднимаются локально в Docker. Нужен запущенный Docker Desktop и около 6 ГБ свободного места.

```sh
cd Stand
./start.sh          # первый запуск: скачает код сервисов, соберёт их и наполнит каталог
./start.sh --pull   # обновить код сервисов из GitHub и пересобрать
docker compose down # остановить (данные в базе сохраняются)
```

| Что | Где |
|---|---|
| Nginx-шлюз | `http://localhost:8080/api/v1`; с iPhone — `http://<IP Мака>:8080/api/v1` |
| User Service | `/auth`, `/users`, `/friend-requests` |
| Catalog Service | `/catalog/...`, база заполняется из `Tools/catalog-test-data.sql` |
| Community Service | `/communities`, `/feed` |
| PostgreSQL | одна база на сервис: `users`, `catalog`, `community` |

Collection Service ещё не написан. Его маршруты на шлюзе отвечают `503`, а приложение работает с коллекциями через встроенные тестовые ответы. Права доступа к коллекциям при этом проверяются через настоящий User Service.

Чтобы приложение работало со стендом, поставьте в `Shelf/Info.plist` `ShelfMocks` в `false` (или передайте аргумент запуска `-ShelfMocks NO`). Для телефона замените `localhost` в `ShelfAPIBaseURL` на IP Мака; `start.sh` печатает готовый адрес.

## Адреса сервисов

Клиент ходит через Nginx-шлюз: все публичные маршруты находятся под `/api/v1`.

- `ShelfAPIBaseURL` — адрес шлюза. По умолчанию `http://localhost:8080/api/v1`. Задаётся в `Shelf/Info.plist` или аргументом `-ShelfAPIBaseURL <url>`.
- `ShelfUserServiceURL`, `ShelfCatalogServiceURL`, `ShelfCommunityServiceURL`, `ShelfCollectionServiceURL` — адреса отдельных сервисов для локального запуска без шлюза. Например, `-ShelfUserServiceURL http://localhost:8081` и `-ShelfCatalogServiceURL http://localhost:8082`. Community Service уже сам добавляет `/api/v1` к своим путям, поэтому его адрес указывается с префиксом.
- `ShelfCollectionServiceReady` — включить, когда Collection Service будет развёрнут.

Сессия хранится в Keychain, если при входе отмечено «Запомнить меня». Access-токен обновляется через `POST /auth/refresh` автоматически; отозванная или истёкшая сессия возвращает на экран входа.

## Что подключено к серверу

| Функция | Сервис | Методы |
|---|---|---|
| Регистрация, вход, выход, обновление токена | User | U01–U04 |
| Мой профиль, чужой профиль, приватность | User | U05, U07 |
| Поиск пользователей | User | U06 |
| Заявки, друзья, удаление из друзей, блокировка | User | U08–U16 |
| Разделы, список и поиск объектов, карточка объекта | Catalog | C01–C03 |
| Поиск и создание сообществ | Community | O01, O02 |
| Коллекции, состав, статусы, оценки | Collection (тестовые ответы) | L01–L12 |

Ещё не подключено, потому что на сервере нет нужных методов:

- список сообществ пользователя (O08 в Community Service ещё не реализован);
- подтверждение почты и восстановление пароля (задача D14 после MVP);
- отзывы, прогресс и внешние оценки (D01, D02).

## Тесты

```sh
xcodebuild -project Shelf.xcodeproj -scheme Shelf -destination 'platform=iOS Simulator,name=iPhone 17' test
```

- `ShelfTests` — контракт Collection Service на тестовых ответах и разбор ответов User и Catalog.
- `ShelfUITests` — сценарии в офлайн-режиме: вход, профиль, каталог, карточка объекта, коллекции, поиск, дружба.
- `UserServiceIntegrationTests` — регистрация, вход, обновление токена и полный цикл дружбы на живом User Service. Без адреса сервера тест пропускается. Запуск:

  ```sh
  TEST_RUNNER_SHELF_USER_SERVICE_URL=http://localhost:8081 xcodebuild -project Shelf.xcodeproj -scheme Shelf \
    -destination 'platform=iOS Simulator,name=iPhone 17' -only-testing:ShelfTests/UserServiceIntegrationTests test
  ```

## Тестовые данные каталога

База Catalog Service после запуска пустая. В `Tools/catalog-test-data.sql` лежат 8 разделов со статусами из макетов и 40 объектов. Скрипт можно запускать повторно:

```sh
docker compose exec -T db psql -U postgres -d CatalogDb < Tools/catalog-test-data.sql
```

Прямые ссылки: `shelf://object/{id}`, `shelf://collection/{id}`, `shelf://user/{id}`.
