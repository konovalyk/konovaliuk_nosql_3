// Part 3: queries of increasing complexity
// Parameters: set in Neo4j Browser or :param targetUser => 1

// --- Query 1: Thriller movies with average rating > 4.0 ---
MATCH (m:Movie)-[:HAS_GENRE]->(:Genre {name: 'Thriller'})
MATCH (:User)-[r:RATED]->(m)
WITH m, avg(r.rating) AS avgRating, count(r) AS ratingCount
WHERE avgRating > 4.0
RETURN m.title AS title, m.year AS year,
       round(avgRating, 2) AS avgRating, ratingCount
ORDER BY avgRating DESC, ratingCount DESC
LIMIT 20;

// --- Query 2: Users who rated more than 50 movies with 5 stars ---
MATCH (u:User)-[r:RATED]->()
WHERE r.rating = 5
WITH u, count(r) AS fiveStarCount
WHERE fiveStarCount > 50
RETURN u.userId AS userId, u.gender AS gender, u.age AS age, fiveStarCount
ORDER BY fiveStarCount DESC
LIMIT 20;

// --- Query 3: Movies both users rated highly (>= 4) ---
// :param u1 => 1; :param u2 => 2
MATCH (u1:User {userId: $u1})-[r1:RATED]->(m:Movie)<-[r2:RATED]-(u2:User {userId: $u2})
WHERE r1.rating >= 4 AND r2.rating >= 4
RETURN m.title AS title, m.year AS year, r1.rating AS user1Rating, r2.rating AS user2Rating
ORDER BY m.title
LIMIT 20;

// --- Query 4: Genres with consistently high ratings ---
MATCH (g:Genre)<-[:HAS_GENRE]-(m:Movie)<-[r:RATED]-(:User)
WITH g.name AS genre, avg(r.rating) AS avgRating, count(r) AS ratingCount
WHERE ratingCount >= 100
RETURN genre, round(avgRating, 3) AS avgRating, ratingCount
ORDER BY avgRating DESC, ratingCount DESC
LIMIT 20;

// --- Query 5: Collaborative recommendation for target user ---
// :param targetUser => 1
MATCH (me:User {userId: $targetUser})-[my:RATED]->(seen:Movie)
WITH me, collect(seen) AS seenMovies
MATCH (me)-[my2:RATED]->(overlap:Movie)<-[their:RATED]-(similar:User)-[rec:RATED]->(candidate:Movie)
WHERE my2.rating >= 4 AND their.rating >= 4 AND rec.rating >= 4
  AND similar <> me
  AND NOT candidate IN seenMovies
WITH candidate, count(DISTINCT similar) AS similarUserCount, avg(rec.rating) AS avgRecRating
RETURN candidate.title AS title, candidate.movieId AS movieId,
       similarUserCount, round(avgRecRating, 2) AS avgRecRating
ORDER BY similarUserCount DESC, avgRecRating DESC
LIMIT 20;

// --- Query 6: Shortest connection between two users through shared movies ---
// Path length in relationships: 2 = one shared movie (u1->m<-u2)
// :param u1 => 1; :param u2 => 6040
MATCH (u1:User {userId: $u1}), (u2:User {userId: $u2})
MATCH p = shortestPath((u1)-[:RATED*..12]-(u2))
WHERE u1 <> u2
RETURN u1.userId AS user1, u2.userId AS user2,
       length(p) AS pathLengthInHops,
       [n IN nodes(p) |
         CASE WHEN n:User THEN 'User ' + toString(n.userId)
              ELSE coalesce(n.title, 'Movie ' + toString(n.movieId)) END
       ] AS pathNodes;
