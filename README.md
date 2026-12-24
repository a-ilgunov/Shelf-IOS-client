# Полка — iOS-клиент

SwiftUI-клиент учебного проекта «Полка» (iOS 17+). Серверная часть — [alina965/Shelf](https://github.com/alina965/Shelf).

## Установка на iPhone

Приложение подключено к общему тестовому серверу `https://212-34-146-138.sslip.io/api/v1`, свой сервер поднимать не нужно. Нужны Mac с Xcode и iPhone с iOS 17 или новее.

1. `git clone https://github.com/a-ilgunov/Shelf-IOS-client`, открыть `Shelf.xcodeproj`.
2. Xcode → Settings → Accounts: добавить свой Apple ID (подойдёт бесплатный).
3. Таргет Shelf → Signing & Capabilities: выбрать свой Team и заменить Bundle Identifier на уникальный, например `ru.shelf.ios.ivan`.
4. Подключить iPhone, включить на нём Режим разработчика (Настройки → Конфиденциальность и безопасность), выбрать его в Xcode и нажать Run.

С бесплатным Apple ID приложение работает 7 дней, потом его нужно установить заново.

## Запуск

**Без сервера:** Edit Scheme → Run → Arguments → включить `-ShelfMocks YES`.

**Со своим сервером:** общий стенд команды из [alina965/Shelf](https://github.com/alina965/Shelf) (`deploy/`):

```sh
git clone https://github.com/alina965/Shelf Stand/team
cd Stand/team && git submodule update --init --recursive --checkout
cd deploy && sh init-env.sh
echo 'COMPOSE_FILE=compose.yaml:compose.override.yaml:../../team-lan.yaml' >> .env  # порт 8080 и для iPhone
docker compose up -d --build
docker compose exec -T postgres psql -U postgres -d catalog_db < ../../../Tools/catalog-test-data.sql
```

Включите в схеме аргумент `-ShelfAPIBaseURL http://localhost:8080/api/v1`. Для iPhone замените `localhost` на IP Мака.

Фото в постах и заявках хранятся в S3: для локальной проверки поднимите Garage (`docker compose -f Stand/compose.yaml up -d s3`) и укажите его адрес и ключи в `CATALOG_S3_*` и `COMMUNITY_S3_*` в `deploy/.env`.

Без сервера коллекции отвечают тестовыми ответами из [CollectionAPI.md](CollectionAPI.md).

## Тесты

```sh
xcodebuild -project Shelf.xcodeproj -scheme Shelf -destination 'platform=iOS Simulator,name=iPhone 17' test
```
