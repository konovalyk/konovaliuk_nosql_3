// Part 4: supernode detection

// Step 1: nodes with highest degree (all relationship types)
MATCH (n)
OPTIONAL MATCH (n)-[r]-()
WITH n, labels(n) AS nodeLabels, count(r) AS degree
WHERE degree > 0
RETURN nodeLabels AS labels,
       CASE
         WHEN n:User THEN n.userId
         WHEN n:Movie THEN n.movieId
         WHEN n:Genre THEN n.name
         ELSE id(n)
       END AS nodeKey,
       degree
ORDER BY degree DESC
LIMIT 25;

// Inbound RATED only (movies as popularity hubs)
MATCH (m:Movie)<-[r:RATED]-(:User)
WITH m, count(r) AS ratedCount
ORDER BY ratedCount DESC
LIMIT 15
RETURN m.movieId AS movieId, m.title AS title, ratedCount;

// Genre nodes (expected supernodes via HAS_GENRE)
MATCH (g:Genre)<-[r:HAS_GENRE]-(:Movie)
WITH g, count(r) AS movieCount
RETURN g.name AS genre, movieCount
ORDER BY movieCount DESC;

// Users with most ratings given
MATCH (u:User)-[r:RATED]->(:Movie)
WITH u, count(r) AS ratingsGiven
ORDER BY ratingsGiven DESC
LIMIT 10
RETURN u.userId AS userId, ratingsGiven;
