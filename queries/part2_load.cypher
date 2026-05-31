// Part 2: indexes, nodes, genres, ratings (batched)
// Run sections in order in Neo4j Browser (http://localhost:7474)
// Login: neo4j / password123

// --- Constraints (before relationship load) ---
CREATE CONSTRAINT user_id IF NOT EXISTS
FOR (u:User) REQUIRE u.userId IS UNIQUE;

CREATE CONSTRAINT movie_id IF NOT EXISTS
FOR (m:Movie) REQUIRE m.movieId IS UNIQUE;

CREATE CONSTRAINT genre_name IF NOT EXISTS
FOR (g:Genre) REQUIRE g.name IS UNIQUE;

CREATE INDEX rated_rating IF NOT EXISTS
FOR ()-[r:RATED]-() ON (r.rating);

// --- Users ---
LOAD CSV WITH HEADERS FROM 'file:///users.csv' AS row
MERGE (u:User {userId: toInteger(row.userId)})
SET u.gender = row.gender,
    u.age = toInteger(row.age),
    u.occupation = toInteger(row.occupation);

// --- Movies ---
LOAD CSV WITH HEADERS FROM 'file:///movies.csv' AS row
MERGE (m:Movie {movieId: toInteger(row.movieId)})
SET m.title = row.title,
    m.year = CASE WHEN row.year = '' THEN null ELSE toInteger(row.year) END;

// --- Genres and HAS_GENRE ---
LOAD CSV WITH HEADERS FROM 'file:///movies.csv' AS row
MATCH (m:Movie {movieId: toInteger(row.movieId)})
WITH m, split(row.genres, '|') AS genreList
UNWIND genreList AS genreName
WITH m, genreName WHERE genreName <> ''
MERGE (g:Genre {name: genreName})
MERGE (m)-[:HAS_GENRE]->(g);

// --- Ratings (batched via APOC) ---
CALL apoc.periodic.iterate(
  "LOAD CSV WITH HEADERS FROM 'file:///ratings.csv' AS row RETURN row",
  "MATCH (u:User {userId: toInteger(row.userId)})
   MATCH (m:Movie {movieId: toInteger(row.movieId)})
   MERGE (u)-[r:RATED]->(m)
   SET r.rating = toInteger(row.rating),
       r.timestamp = toInteger(row.timestamp)",
  {batchSize: 10000, parallel: false}
);

// --- Verification (single result table) ---
MATCH (u:User)
WITH count(u) AS users
MATCH (m:Movie)
WITH users, count(m) AS movies
MATCH ()-[r:RATED]->()
WITH users, movies, count(r) AS ratings
MATCH (g:Genre)
RETURN users, movies, ratings, count(g) AS genres;
