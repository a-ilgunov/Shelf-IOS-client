# Collection Service: тестовые ответы iOS-клиента

С 21.12.2026 приложение работает с настоящим Collection Service (`ShelfCollectionServiceReady` включён в `Info.plist`). Эти ответы из `Shelf/Collections/CollectionServiceStub.swift` остались для режима без сервера (`ShelfMocks`) и юнит-тестов. Клиент принимает оба формата: числовые id и курсоры сервиса, `items_count` и вложенную страницу `items: {items, next_cursor}`. Полей **[доп.]** сервис не отдаёт: имя владельца клиент берёт из User Service, а коллекции, где лежит объект, находит сам по своим коллекциям.

Основа — раздел 6.3 проектного документа «Полка: микросервисная архитектура, API и задачи первой версии» (L01–L12) и требования #18048–#18055, #18216. Ниже описано, какие ответы ожидает клиент. Поля, которых нет в таблице документа, отмечены **[доп.]**: их нужно согласовать с разработчиком Collection Service.

Общие правила совпадают с остальными сервисами: префикс `/api/v1`, JSON в `snake_case`, даты ISO 8601 UTC, `Authorization: Bearer <access_token>`, списки `{"items": [...], "next_cursor": null}` с `limit` 1–20, ошибки `{"error":{"code","message","fields"?},"request_id"}`.

## Объекты

`Collection`:

```json
{
  "id": "c1", "owner_id": "u1",
  "owner": {"id": "u1", "username": "Мария", "avatar_url": null},
  "name": "Любимые", "description": "Истории, к которым хочется возвращаться.",
  "created_at": "2026-11-20T10:00:00Z", "updated_at": "2026-11-21T09:00:00Z",
  "item_count": 2,
  "visibility": "public"
}
```

- `visibility` (`private` | `friends` | `public`) отдаётся только владельцу.
- **[доп.]** `owner` — для строки «Владелец: …» без отдельного запроса к User Service.
- **[доп.]** `item_count` — для строки «2 объекта» (требование #18049, п. 3.1).

`CollectionItem`:

```json
{
  "id": "i1", "object_id": "17",
  "object": {"id": "17", "title": "Маленький принц", "category_id": "1", "image_url": null,
             "rating_summary": {"average": 8.9, "count": 326}, "rating_summary_status": "available"},
  "object_status": "available",
  "status": "Прочитано",
  "rating": 0
}
```

- `status` и `rating` — значения владельца коллекции по паре (пользователь, объект), одинаковые во всех его коллекциях.
- `rating: 0` — полноценная оценка, `rating: null` — оценки нет.
- `object_status`: `available`, `unavailable` (Catalog не ответил, `object: null`) или `not_found` (объект удалён из каталога).

`ObjectInteraction`:

```json
{"object_id": "17", "status": null, "rating": 0, "collection_ids": ["c1"]}
```

- **[доп.]** `collection_ids` — свои коллекции, где лежит объект. По ним карточка объекта показывает «Этот объект есть в коллекции «…»» и решает, можно ли менять статус: статус разрешён только для объекта из своей коллекции (#18054, п. 4.5). Если поле не придёт, клиент покажет управление статусом и опирается на ответ сервера.

## Методы

| ID | Запрос | Успех | Ошибки, которые обрабатывает клиент |
|---|---|---|---|
| L01 | `POST /collections` `{name, description?, visibility?}` + `Idempotency-Key` | `201` Collection, по умолчанию `private` | `400 VALIDATION_FAILED` с `fields.name`/`fields.description`/`fields.visibility` |
| L02 | `GET /users/{id}/collections?limit&cursor` | `200 {items: [CollectionPreview], next_cursor, total}` | `403 FORBIDDEN`: профиль владельца закрыт для зрителя |
| L03 | `GET /collections/{id}?q&limit&cursor` | `200` Collection + `items`, `next_cursor` | `404 COLLECTION_NOT_FOUND`: и для несуществующей, и для недоступной |
| L04 | `PATCH /collections/{id}` `{name?, description?, visibility?}` | `200` Collection | `400 VALIDATION_FAILED`, `403 FORBIDDEN`, `404 COLLECTION_NOT_FOUND` |
| L05 | `DELETE /collections/{id}` | `204` | `403`, `404 COLLECTION_NOT_FOUND` |
| L06 | `POST /collections/{id}/items` `{object_id}` + `Idempotency-Key` | `201` CollectionItem | `404 OBJECT_NOT_FOUND`, `409 ALREADY_ADDED`, `403 FORBIDDEN`, `404 COLLECTION_NOT_FOUND` |
| L07 | `DELETE /collections/{id}/items/{item_id}` | `204` | `404 ITEM_NOT_FOUND`, `403 FORBIDDEN` |
| L08 | `GET /users/me/objects/{object_id}` | `200` ObjectInteraction | `404 OBJECT_NOT_FOUND` |
| L09 | `PUT /users/me/objects/{object_id}/status` `{status}` | `200` ObjectInteraction | `400 INVALID_STATUS`, `409 OBJECT_NOT_IN_COLLECTION` **[доп.]** |
| L10 | `DELETE /users/me/objects/{object_id}/status` | `204` | — |
| L11 | `PUT /users/me/objects/{object_id}/rating` `{rating}` | `200` ObjectInteraction | `400 INVALID_RATING` (не целое, вне 0–10) |
| L12 | `DELETE /users/me/objects/{object_id}/rating` | `204`, в том числе если оценки не было | — |

Пояснения:

- **L02.** `CollectionPreview` = `{id, name, created_at, item_count, visibility?}`. **[доп.]** `total` — число коллекций, видимых зрителю: «Коллекции 8» в профиле (в документе: «закрытые записи не учитываются в выдаваемом количестве»). Список отсортирован от новых к старым.
- **L04.** `description: null` удаляет описание; отсутствующее поле не меняется.
- **Повтор с тем же `Idempotency-Key`** возвращает прежний результат и не создаёт вторую коллекцию или второй элемент.
- **Удаление коллекции** (L05) не удаляет статусы и оценки: при повторном добавлении объекта они возвращаются.

## Тестовые данные

- В офлайн-режиме (`-ShelfMocks YES`) у пользователя Anna четыре коллекции: «Книги» — «Все», «Фильмы» — «Только я», «Сериалы» — «Только друзья», «Аниме» — «Только я». У Анны есть статусы и оценки, в том числе оценка 0 у «1984».
- При работе со стендом у текущего пользователя коллекций изначально нет. У любого другого пользователя появляется набор QA-пользователя U-04: «Книги» («Все»), «Фильмы» («Только друзья»), «Игры» («Только я») с объектами из реального каталога.
- Доступ «Только друзья» и закрытые профили проверяются через User Service тем же способом, каким это будет делать Collection Service.
- Данные стенда хранятся в `Application Support/collection-test-backend.json` и переживают перезапуск приложения.

Проверки контракта собраны в `ShelfTests/CollectionContractTests.swift`.
