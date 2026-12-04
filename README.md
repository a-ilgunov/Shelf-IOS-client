# Полка — iOS-клиент

SwiftUI-клиент учебного проекта «Полка» (iOS 17+). Серверная часть — [alina965/Shelf](https://github.com/alina965/Shelf).

## Запуск

**Без сервера:** Edit Scheme → Run → Arguments → включить `-ShelfMocks YES`.

**С сервером:** поднять локальный стенд в Docker:

```sh
cd Stand
./start.sh
```

Приложение ходит на `http://localhost:8080/api/v1`. Для iPhone замените `localhost` на IP Мака в аргументе `-ShelfAPIBaseURL`.

Collection Service ещё не готов, поэтому коллекции работают на тестовых ответах: [CollectionAPI.md](CollectionAPI.md).

## Тесты

```sh
xcodebuild -project Shelf.xcodeproj -scheme Shelf -destination 'platform=iOS Simulator,name=iPhone 17' test
```
