# MovieLens 1M — граф рекомендацій у Neo4j

Локальний запуск: Docker (`neo4j:5.18-community` + APOC + GDS).

| Параметр | Значення |
|----------|----------|
| Browser | http://localhost:7474 |
| Bolt | `localhost:7687` |
| Логін | `neo4j` |
| Пароль | `password123` |

## Швидкий старт

```powershell
Expand-Archive -Path ml-1m.zip -DestinationPath data -Force
python convert.py
docker compose up -d
```

У Neo4j Browser виконуйте файли з `queries/` по черзі: `part2_load.cypher` → `part3.cypher` → `part4_supernodes.cypher` → `part5_gds.cypher` (секція за секцією).

Скриншоти: [docs/screenshots/](docs/screenshots/)

---

## Частина 1 — схема графа

### ASCII-схема (базова модель)

```
                    HAS_GENRE
(User)----RATED---->(Movie)------------>(Genre)
        rating,
        timestamp
```


### Скриншоти схеми

**Візуальна схема (вузли + ребра):**

![Схема графа](docs/screenshots/00_schema_graph.png)

Запит: `CALL db.schema.visualization()` 

**Індекси та constraints:**

![Індекси](docs/screenshots/00_schema_indexes.png)


### Вузли та ребра

| Лейбл | Властивості | Ребра |
|-------|-------------|-------|
| `User` | `userId`, `gender`, `age`, `occupation` | `(User)-[:RATED {rating, timestamp}]->(Movie)` |
| `Movie` | `movieId`, `title`, `year` | `(Movie)-[:HAS_GENRE]->(Genre)` |
| `Genre` | `name` | — |

### Відповіді на питання

**1. Що стало вузлами, а що ребрами?**

Вузлами: `User`, `Movie`, `Genre` — стабільні сутності з власним ID. Оцінка — не окрема сутність у датасеті, а **подія «користувач оцінив фільм»**, тому логічно моделюється зв’язком `RATED`.

**2. `RATED` як ребро чи вузол `Rating`?**

Обрано **ребро `RATED`** з властивостями `rating` і `timestamp`.

- Плюси: ~1M оцінок = ~1M ребер (компактно); прості обходи `User → Movie`; природно для collaborative filtering.
- Мінуси вузла `Rating`: подвоєння обсягу, зайвий hop у запитах, складніший MERGE при імпорті.

**3. Чому `Genre` — окремий вузол?**

Жанри спільні для тисяч фільмів; окремий вузол дає запити на кшталт «усі Thriller» без розбору рядка `Action|Comedy|...`. Trade-off: жанри стають **супервузлами** (див. частину 4).

---

## Частина 2 — завантаження

Файл: [queries/part2_load.cypher](queries/part2_load.cypher)

### Пояснення блоків

**Constraints (UNIQUE)** — створюються **до** завантаження ребер. Neo4j автоматично будує індекси на `userId`, `movieId`, `Genre.name`, тому `MATCH` під час `MERGE` мільйона `RATED` працює за O(1) lookup, а не full scan.

**Завантаження User / Movie** — `LOAD CSV` + `MERGE` + `SET`. `MERGE` замість `CREATE`: повторний запуск скрипта не дублює вузли. Рік фільму парситься з title `(1995)`.

**Genres + HAS_GENRE** — `UNWIND split(genres, '|')` розбиває pipe-separated жанри; кожен жанр — окремий вузол через `MERGE (g:Genre {name: ...})`.

**Ratings (батчами)** — `apoc.periodic.iterate` ділить 1 000 209 рядків на транзакції по 10 000. `parallel: false` — один потік, без гонок при `MERGE` ребер.

**Index на `RATED.rating`** — допомагає фільтрам `WHERE r.rating >= 4` у запитах і GDS.

### Перевірка

![Лічильники після load](docs/screenshots/part2_counts.png)


```cypher
MATCH (u:User)
WITH count(u) AS users
MATCH (m:Movie)
WITH users, count(m) AS movies
MATCH ()-[r:RATED]->()
WITH users, movies, count(r) AS ratings
MATCH (g:Genre)
RETURN users, movies, ratings, count(g) AS genres;
```

Очікувані значення: **6040** users, **3883** movies, **1000209** ratings, **18** genres.

---

## Налаштування під ноут (~16 GB RAM)

У [docker-compose.yml](docker-compose.yml) обмежено пам’ять Neo4j:

- heap max: **2 GB**, page cache: **512 MB**, transaction max: **1 GB**

У [queries/part5_gds.cypher](queries/part5_gds.cypher) відхилення від шаблону TASK (через OOM на ноуті):

| Алгоритм | У TASK | У реалізації |
|----------|--------|--------------|
| PageRank | `CO_RATED`, LIMIT 50000 | `CO_RATED`, **LIMIT 15000** |
| Louvain | `MERGE SIMILAR` (усі пари) | **`gds.nodeSimilarity`** (`topK: 25`) |
| Dijkstra | граф `SIMILAR` з weight = count(m) | граф `SIMILAR`, **cost = 1/score** |

Семантика та сама: користувачі/фільми з’єднуються через спільні високі оцінки; змінено лише спосіб побудови графа схожості.

---

## Частина 3 — запити

Файл: [queries/part3.cypher](queries/part3.cypher)

### Пояснення запитів

**Запит 1.** Traversal `Movie → Genre (Thriller) ← RATED ← User`, потім `avg(r.rating) > 4.0`. Жанр через вузол `Genre` — без `CONTAINS`; агрегація після звуження множини фільмів.

**Запит 2.** `WHERE r.rating = 5` + `WITH u, count(r)` — фільтр на ребрі, потім групування; `count > 50` відсікає рідкісні випадки.

**Запит 3.** Один `Movie` з двома вхідними `RATED` від `$u1` і `$u2` — природний join у графі; параметри дозволяють міняти пару без редагування запиту.

**Запит 4.** Roll-up `Genre → Movie → RATED`; `ratingCount >= 100` — стабільність середнього; без цього рідкісний жанр Film-Noir міг би «виграти» з 5 оцінок.

**Запит 5.** Pattern «я → overlap ← similar → candidate»; `NOT candidate IN seenMovies` — виключення вже переглянутого; сортування за `count(DISTINCT similar)` — класичний user-based CF.

**Запит 6.** `shortestPath` на bipartite `User–Movie–User`; обмеження `*..12` — захист від повного обходу; довжина в **ребрах** `RATED`.

### Скриншоти результатів (перші 10 рядків)

| # | Скриншот |
|---|----------|
| 1 | ![Q1 Thriller](docs/screenshots/part3_q1_thriller.png) |
| 2 | ![Q2 five stars](docs/screenshots/part3_q2_five_stars.png) |
| 3 | ![Q3 common movies](docs/screenshots/part3_q3_common_movies.png) |
| 4 | ![Q4 genres](docs/screenshots/part3_q4_genres.png) |
| 5 | ![Q5 recommendations](docs/screenshots/part3_q5_recommendations.png) |
| 6 | ![Q6 shortest path](docs/screenshots/part3_q6_shortest_path.png) |

Перед запитами 3, 5, 6 у Browser:

```cypher
:param u1 => 1;
:param u2 => 2;
:param targetUser => 1;
```

(для запиту 6 можна `:param u2 => 6040`)

### Довжина шляху (запит 6)

- **2 ребра** `RATED`: `User₁ → Movie ← User₂` — **один спільний фільм**.
- **4 ребра**: два фільми та один проміжний користувач у ланцюжку спільних переглядів.
- **6 ребер**: три фільми / два посередники.

Приклад: `userId` 1 і 6040 — `pathLengthInHops = 2` (один спільний фільм у bipartite-моделі).

---

## Частина 4 — супервузли

Файл: [queries/part4_supernodes.cypher](queries/part4_supernodes.cypher)

### Скриншоти (окремо на кожен запит у файлі)

| Запит у файлі | Скриншот |
|---------------|----------|
| Топ degree (усі типи ребер) | ![Highest degree](docs/screenshots/part4_supernodes_highest_degree.png) |
| Inbound `RATED` на Movie | ![Popularity hubs](docs/screenshots/part4_supernodes_popularity_hubs.png) |
| `HAS_GENRE` на Genre | ![Genre supernodes](docs/screenshots/part4_supernodes_genre.png) |
| Outbound `RATED` від User | ![Most ratings given](docs/screenshots/part4_supernodes_users_most_ratings_given.png) |

### Пояснення запитів

1. **Загальний degree** — всі типи ребер; показує "найз’єднаніші" вузли будь-якого типу.
2. **Inbound RATED на Movie** — хаби популярності (блокбастери).
3. **HAS_GENRE на Genre** — супервузли жанрів (Drama, Comedy, …).
4. **Outbound RATED від User** — найактивніші оцінювачі (не супервузли в тому ж сенсі, degree < 3000).

### Відповіді на питання

**1. Які вузли — супервузли? Скільки зв’язків?**

- **Movie** (популярні): напр. movieId **2858** — ~**3430** вхідних `RATED`; інші топи: 260, 1196 (~2995).
- **Genre**: Drama — **1603** `HAS_GENRE`; Comedy — **1200**; Action — **503**.
- **User** — максимум ~кілька сотень ребер, не порівнюється з Movie/Genre.

**2. Чому запит по супервузлу повільніший?**

Індекс знаходить **стартовий** вузол швидко, але traversal **розширює всіх сусідів**. У Genre з degree 1603 планувальник матеріалізує тисячі шляхів; I/O і CPU ростуть лінійно/гірше від fan-out. Той самий pattern від «звичайного» Movie з 50 оцінками — на порядки менший.

**3. Стратегія для цього датасету**

Жанрові та популярні фільмові вузли не варто «лікувати» видаленням — вони потрібні для запитів по жанру та рекомендацій. Замість цього варто **обмежувати fan-out у pattern**: фільтрувати `Genre` на початку (`MATCH (g:Genre {name: 'Thriller'})`), не включати жанр у довгі multi-hop обходи, ставити `LIMIT` і глибину `*..N`. Для важкої аналітики (PageRank, Louvain) краще **GDS-проєкція** або попередньо пораховані агрегати (`Movie.avgRating`), ніж ad-hoc traversal через супервузол Drama з 1603 ребрами `HAS_GENRE`.

---

## Частина 5 — GDS

Файл: [queries/part5_gds.cypher](queries/part5_gds.cypher)

Виконувати **секціями** (5.1 → 5.2 → 5.3), не весь файл одразу. GDS спочатку будує **in-memory проєкцію** — без неї алгоритми не запускаються.

### Пояснення блоків у `part5_gds.cypher`

**5.1 — PageRank**

1. `DELETE CO_RATED` — прибрати залишки попереднього прогону.
2. `MATCH (m1)<-[r1]-(u)-[r2]->(m2)` — знайти пари фільмів, які той самий користувач оцінив ≥4; `weight` = кількість таких користувачів; `id(m1) < id(m2)` — без дублікатів A–B / B–A; фільтр `> 20` оцінок відсікає рідкісні фільми; `LIMIT 15000` — обмеження для ноута.
3. `MERGE CO_RATED` — тимчасово матеріалізуємо ребра для проєкції (видаляються в cleanup).
4. `gds.graph.project('movieGraph', …)` — завантажує Movie + CO_RATED у пам’ять GDS.
5. `gds.pageRank.write` — рахує PR з урахуванням `weight`; результат у `m.pagerank`.
6. `RETURN … LIMIT 20` — топ для аналізу та скріншота.
7. Cleanup — `drop` проєкції, `DELETE CO_RATED`, `REMOVE pagerank`.

**5.2 — Louvain**

1. Cleanup `SIMILAR` / `community` / старих проєкцій.
2. `gds.graph.project('userMovie', ['User','Movie'], RATED)` — bipartite-граф оцінок.
3. `gds.nodeSimilarity.write` — для кожного User знаходить до **25** найсхожіших за спільними фільмами (`score`); пише `SIMILAR` у БД. Замість повного `MERGE` усіх пар user×user з TASK — економія RAM.
4. `drop userMovie` → `project userSimilarity` на `SIMILAR`.
5. `gds.louvain.write` — кластери в `u.community`; метрика **modularity** у виводі процедури.
6. Два аналітичні `MATCH`: розміри топ-10 community; топ-3 жанри для топ-3 community (перевірка «смакових» груп).

**5.3 — Dijkstra**

1. `SET cost = 1/score` — інверсія схожості: Dijkstra **мінімізує** суму, тому «ближчі» користувачі мають менший `totalCost`.
2. Перестворення проєкції `userSimilarity` уже з властивістю `cost`.
3. Три `gds.shortestPath.dijkstra.stream` для пар (1,6040), (42,100), (500,1500) — різні відстані в ID-просторі.
4. Cleanup — drop проєкції, `DELETE SIMILAR`, `REMOVE community`.

### 5.1 PageRank

![PageRank таблиця](docs/screenshots/part5_pagerank_table.png)

![PageRank graph](docs/screenshots/part5_pagerank_graph.png)

> **Примітка (ноут):** для побудови `CO_RATED` використано обмежений набір популярних фільмів / зменшений `LIMIT` (див. розділ «Налаштування під ноут» вище) — PageRank коректний для побудованого підграфа co-rating.

**Що означає високий PageRank?** Це **не просто «популярний фільм»** (багато оцінок). PageRank високий у фільмів, які часто **співоцінюються високо** з іншими фільмами в мережі `CO_RATED` — тобто в «ядрі» смакових кластерів. Блокбастер може мати багато оцінок, але нижчий PR, якщо його рідко co-rate разом з іншими hits.

Приклад топу: *American Beauty*, *Star Wars IV*, *Matrix*.

### 5.2 Louvain

![Розміри спільнот](docs/screenshots/part5_louvain_sizes.png)

![Жанри по community](docs/screenshots/part5_louvain_genres.png)

![Louvain graph](docs/screenshots/part5_louvain_graph.png)

> **Примітка (ноут):** граф `SIMILAR` побудовано через `gds.nodeSimilarity` (`topK: 25`), а не повний `MERGE` усіх пар user×user з TASK — через обмеження RAM. Louvain і семантика «схожі смаки» збережені.

**1. Чи відповідають кластери інтуїтивним групам?**

Частково **так**. Спільноти будуються за перетином оцінених фільмів; у великих кластерів часто домінують **Drama**, **Comedy**, **Action** — це відповідає «масовому» та «жанровому» поділу смаків, хоча чітких міток «тільки бойовики» / «тільки арт-хаус» немає: MovieLens — загальнопопулярні фільми, межі розмиті.

**2. Як перевірили?**

Запит топ-3 жанрів для топ-3 `community` (фільми з `rating >= 4` у користувачів кластера). Якщо в одній спільноті переважають Action/Adventure/Sci-Fi, а в іншій — Drama/Romance — кластери мають смислове навантаження. Додатково: **modularity ≈ 0.65** — структура не випадкова.

### 5.3 Dijkstra

Результати для **трьох пар** користувачів:

| Пара | Скриншот |
|------|----------|
| 1 → 6040 | ![Dijkstra 1–6040](docs/screenshots/part5_dijkstra_users_1_6040.png) |
| 42 → 100 | ![Dijkstra 42–100](docs/screenshots/part5_dijkstra_users_42_100.png) |
| 500 → 1500 | ![Dijkstra 500–1500](docs/screenshots/part5_dijkstra_users_500_1500.png) |

**Візуалізація шляху** (Graph, пара 1→6040, ребра `PATH_0` / `SIMILAR`):

![Dijkstra graph](docs/screenshots/part5_dijkstra_graph.png)

> **Примітка:** у графі Dijkstra кожен hop — проміжний **User** у мережі `SIMILAR` (не фільм). Вага `cost = 1/score`; менший `totalCost` — «ближчий» шлях у sense схожості сусідів.

**1. Наскільки «тісний світ»?**

На графі `SIMILAR` (top-25 сусідів на користувача) пари з різних кінців ID-діапазону (1↔6040, 42↔100, 500↔1500) з’єднуються **короткими** шляхами (типово **2–6 hops** між користувачами в projected graph). Це «тісніший» світ, ніж випадкова мережа, бо зв’язки будуються через спільні фільми.

**2. Середня довжина шляху і «шість рукостискань»?**

На **повному** bipartite-графі через усі `RATED` гіпотеза Milgram часто **тримається** (користувачі з’єднані через 1–2 спільні фільми). На **обрізаному** графі `SIMILAR` (topK) середня довжина **трохи більша**, але залишається **набагато меншою за 6** для активних користувачів. Повна «шість рукостискань» тут радше **2–4 «рукостискання»** (через спільні фільми / схожих користувачів), тобто гіпотеза **підтверджується з запасом** для цього датасету.

---

## Частина 6 — аналіз

### 1. Граф vs SQL

Запити з **багатокроковим обходом** і **shortestPath** у SQL неприродні: реляційна модель добре працює з таблицями та JOIN, але не з довільною глибиною traversal. **Запит 5** (рекомендації) у SQL вимагав би self-join `ratings r1 JOIN ratings r2 ON r1.movie_id = r2.movie_id` з подальшими JOIN для «фільмів схожих користувачів» — запит стає нечитабельним і повільним без materialized views. **Запит 6** (найкоротший ланцюжок) у чистому SQL — `WITH RECURSIVE` по штучній таблиці ребер або окремий graph engine; у Cypher — один `shortestPath`. Граф виграє там, де **шлях і сусідство** — first-class операція.

Еквівалент фрагмента запиту 5 у SQL (спрощено):

```sql
SELECT m2.title, COUNT(DISTINCT u2.user_id) AS cnt
FROM ratings r_me
JOIN ratings r_other ON r_me.movie_id = r_other.movie_id
JOIN ratings r_rec ON r_other.user_id = r_rec.user_id
JOIN movies m2 ON r_rec.movie_id = m2.movie_id
WHERE r_me.user_id = 1 AND r_me.rating >= 4 AND r_other.rating >= 4 AND r_rec.rating >= 4
  AND r_rec.movie_id NOT IN (SELECT movie_id FROM ratings WHERE user_id = 1)
GROUP BY m2.title ORDER BY cnt DESC LIMIT 20;
```

У Cypher той самий intent — один `MATCH` з pattern по графу.

### 2. Де граф програє

Для **звітів і агрегацій по всій таблиці** (середній рейтинг по платформі, histogram оцінок, export у CSV) реляційна БД проста: `SELECT AVG(rating), COUNT(*) FROM ratings`. У Neo4j такі scan по 1M ребер можливі, але не оптimal. **Фільтри по демографії** (`users WHERE age = 25`) — один indexed SELECT у SQL; у графі потрібен label scan або окремий індекс на `User.age`. **Bulk ETL** і star-schema analytics — сильна сторона SQL/BQ, не property graph.

### 3. Покращення схеми

Для **запиту 1** (Thriller + середній рейтинг) кожен запуск заново рахує `avg()` по всіх `RATED` фільму — це дорого при тисячах оцінок на блокбастер. Варто періодично (batch-джобом або `apoc.periodic.iterate`) оновлювати на `Movie` властивості `avgRating` і `ratingCount`; тоді фільтр по жанру лишається через `HAS_GENRE`, а поріг `> 4.0` — просте порівняння поля. Додатково вже є індекс на `RATED.rating` для фільтрації високих оцінок у проміжних кроках.

Для **запиту 5** (collaborative filtering) online-pattern на чотири hop-и через `RATED` важкий у prod. Offline-варіант: `gds.nodeSimilarity` (topK) або materialized `SIMILAR` лише для активних користувачів; online-запит скорочується до `MATCH (me)-[:SIMILAR]->(similar)-[:RATED]->(candidate)` з `LIMIT`, або кеш рекомендацій у Redis/BQ на добу. Це той самий підхід, що в частині 5.2, але винесений у регулярний pipeline.

---

## Структура репозиторію

```
├── docker-compose.yml
├── convert.py
├── data/ml-1m/          # .dat (не в git)
├── import/*.csv         # для LOAD CSV (не в git)
├── docs/screenshots/    # скриншоти для README
├── queries/
│   ├── part2_load.cypher
│   ├── part3.cypher
│   ├── part4_supernodes.cypher
│   └── part5_gds.cypher
├── README_DATASET.md
└── README.md
```

