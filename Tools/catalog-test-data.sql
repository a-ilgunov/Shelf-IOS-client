-- Test data for Catalog Service: 8 sections with the statuses from the Figma mockups and 40 objects.
-- Safe to run more than once. Apply after the service has created its tables:
--   docker compose exec -T db psql -U postgres -d CatalogDb < catalog-test-data.sql
-- Normalized names of books/films/anime/games match the Catalog import endpoints.

INSERT INTO categories ("Name", "NormalizedName", supports_status, allowed_statuses) VALUES
  ('Книги',       'books',    true,  ARRAY['Хочу прочитать','Читаю','Прочитано','Отложено','Не дочитано']),
  ('Манга',       'manga',    true,  ARRAY['Хочу прочитать','Читаю','Прочитано','Отложено','Не дочитано']),
  ('Мультфильмы', 'cartoons', true,  ARRAY['Хочу посмотреть','Смотрю','Просмотрено','Отложено','Не досмотрено']),
  ('Фильмы',      'films',    true,  ARRAY['Хочу посмотреть','Смотрю','Просмотрено','Отложено','Не досмотрено']),
  ('Аниме',       'anime',    true,  ARRAY['Хочу посмотреть','Смотрю','Просмотрено','Отложено','Не досмотрено']),
  ('Видеоигры',   'games',    true,  ARRAY['Хочу пройти','Прохожу','Пройдено','Отложено','Брошено']),
  ('Фигурки',     'figures',  false, ARRAY[]::text[]),
  ('Сериалы',     'series',   true,  ARRAY['Хочу посмотреть','Смотрю','Просмотрено','Отложено','Не досмотрено'])
ON CONFLICT ("NormalizedName") DO NOTHING;

INSERT INTO catalog_objects ("Title", "Description", "CategoryId", "ImageKey")
SELECT v.title, v.description, c."Id", NULL
FROM (VALUES
  ('1984', 'Антиутопия о тотальной слежке, переписанной истории и человеке, который решился сомневаться.', 'books'),
  ('Аватар', NULL, 'films'),
  ('Акира', NULL, 'manga'),
  ('Атака титанов', NULL, 'anime'),
  ('Ведьмак 3', NULL, 'games'),
  ('Ведьмак. Последнее желание', NULL, 'books'),
  ('Вино из одуванчиков', NULL, 'books'),
  ('Во все тяжкие', NULL, 'series'),
  ('Ван-Пис', NULL, 'manga'),
  ('Геральт из Ривии', NULL, 'figures'),
  ('Гордость и предубеждение', NULL, 'books'),
  ('Дюна', NULL, 'books'),
  ('Дюна', NULL, 'films'),
  ('Интерстеллар', 'Команда исследователей отправляется через червоточину, чтобы найти человечеству новый дом.', 'films'),
  ('Магическая битва', NULL, 'anime'),
  ('Магическая битва', NULL, 'manga'),
  ('Маленький принц', 'История о дружбе, ответственности и умении видеть самое важное. Легендарная повесть с рисунками автора.', 'books'),
  ('Мастер и Маргарита', NULL, 'books'),
  ('Наруто', NULL, 'anime'),
  ('Начало', NULL, 'films'),
  ('Офис', NULL, 'series'),
  ('Очень странные дела', NULL, 'series'),
  ('Пикник на обочине', NULL, 'books'),
  ('Портал 2', NULL, 'games'),
  ('Рик и Морти', NULL, 'cartoons'),
  ('Тетрадь смерти', NULL, 'manga'),
  ('Тоторо, виниловая фигурка', NULL, 'figures'),
  ('Унесённые призраками', NULL, 'cartoons'),
  ('Хоббит', NULL, 'books'),
  ('Холодное сердце', NULL, 'cartoons'),
  ('Шерлок', NULL, 'series'),
  ('Шрек', NULL, 'cartoons'),
  ('Elden Ring', NULL, 'games'),
  ('Hades', NULL, 'games'),
  ('Мику Хацунэ, фигурка', NULL, 'figures'),
  ('Ковбой Бибоп', NULL, 'anime'),
  ('Берсерк', NULL, 'manga'),
  ('Остров сокровищ', NULL, 'books'),
  ('Тёмный рыцарь', NULL, 'films'),
  ('ВАЛЛ-И', NULL, 'cartoons')
) AS v(title, description, category)
JOIN categories c ON c."NormalizedName" = v.category
WHERE NOT EXISTS (
  SELECT 1 FROM catalog_objects o WHERE o."Title" = v.title AND o."CategoryId" = c."Id"
);
