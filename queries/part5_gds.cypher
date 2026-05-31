// Part 5: GDS — tuned for ~16 GB RAM 
// Run each subsection separately in Neo4j Browser.
//
// 5.1  CO_RATED + PageRank (limited edges)
// 5.2  nodeSimilarity → Louvain (no full user×user cartesian product)
// 5.3  Dijkstra on the same SIMILAR graph

// ========== 5.1 PageRank (movies) ==========

MATCH ()-[co:CO_RATED]-() DELETE co;

MATCH (m1:Movie)<-[r1:RATED]-(u:User)-[r2:RATED]->(m2:Movie)
WHERE r1.rating >= 4 AND r2.rating >= 4 AND id(m1) < id(m2)
WITH m1, m2, count(u) AS weight
WHERE count { (:User)-[:RATED]->(m1) } > 20
  AND count { (:User)-[:RATED]->(m2) } > 20
WITH m1, m2, weight
ORDER BY weight DESC
LIMIT 15000
MERGE (m1)-[co:CO_RATED]-(m2)
SET co.weight = weight;

CALL gds.graph.drop('movieGraph', false);

CALL gds.graph.project(
  'movieGraph',
  'Movie',
  { CO_RATED: { orientation: 'UNDIRECTED', properties: 'weight' } }
)
YIELD nodeCount, relationshipCount;

CALL gds.pageRank.write('movieGraph', {
  relationshipWeightProperty: 'weight',
  writeProperty: 'pagerank'
})
YIELD ranIterations, didConverge;

MATCH (m:Movie)
WHERE m.pagerank IS NOT NULL
RETURN m.title AS title, m.year AS year, round(m.pagerank, 6) AS pagerank
ORDER BY pagerank DESC
LIMIT 20;

CALL gds.graph.drop('movieGraph');
MATCH ()-[co:CO_RATED]-() DELETE co;
MATCH (m:Movie) REMOVE m.pagerank;

// ========== 5.2 Louvain (users via nodeSimilarity) ==========

MATCH ()-[s:SIMILAR]-() DELETE s;
MATCH (u:User) REMOVE u.community;

CALL gds.graph.drop('userMovie', false);
CALL gds.graph.drop('userSimilarity', false);

// Bipartite projection: users linked by shared rated movies
CALL gds.graph.project(
  'userMovie',
  ['User', 'Movie'],
  { RATED: { type: 'RATED', orientation: 'NATURAL', properties: ['rating'] } }
)
YIELD nodeCount, relationshipCount;

// topK neighbors per user — avoids OOM vs full pairwise MERGE
CALL gds.nodeSimilarity.write('userMovie', {
  writeRelationshipType: 'SIMILAR',
  writeProperty: 'score',
  topK: 25,
  similarityCutoff: 0.15,
  degreeCutoff: 20
})
YIELD nodesCompared, relationshipsWritten;

CALL gds.graph.drop('userMovie');

CALL gds.graph.project(
  'userSimilarity',
  'User',
  { SIMILAR: { orientation: 'UNDIRECTED', properties: 'score' } }
)
YIELD nodeCount, relationshipCount;

CALL gds.louvain.write('userSimilarity', {
  relationshipWeightProperty: 'score',
  writeProperty: 'community'
})
YIELD communityCount, modularity;

MATCH (u:User)
WHERE u.community IS NOT NULL
WITH u.community AS community, count(*) AS size
RETURN community, size
ORDER BY size DESC
LIMIT 10;

MATCH (u:User)
WHERE u.community IS NOT NULL
WITH u.community AS community, count(*) AS size
ORDER BY size DESC
LIMIT 3
WITH collect({community: community, size: size}) AS topCommunities
UNWIND topCommunities AS tc
MATCH (u:User {community: tc.community})-[r:RATED]->(m:Movie)-[:HAS_GENRE]->(g:Genre)
WHERE r.rating >= 4
WITH tc.community AS community, tc.size AS communitySize, g.name AS genre, count(*) AS genreScore
ORDER BY community, genreScore DESC
WITH community, communitySize, collect({genre: genre, score: genreScore})[..3] AS topGenres
RETURN community, communitySize, topGenres;

// ========== 5.3 Dijkstra (reuse userSimilarity projection) ==========

// cost = 1/score so Dijkstra minimizes distance through weaker links
MATCH ()-[s:SIMILAR]-() SET s.cost = 1.0 / s.score;

CALL gds.graph.drop('userSimilarity');
CALL gds.graph.project(
  'userSimilarity',
  'User',
  { SIMILAR: { orientation: 'UNDIRECTED', properties: 'cost' } }
)
YIELD nodeCount, relationshipCount;

MATCH (source:User {userId: 1})
MATCH (target:User {userId: 6040})
CALL gds.shortestPath.dijkstra.stream('userSimilarity', {
  sourceNode: source,
  targetNode: target,
  relationshipWeightProperty: 'cost'
})
YIELD totalCost, nodeIds
RETURN 1 AS sourceUserId, 6040 AS targetUserId, round(totalCost, 4) AS totalCost,
       size(nodeIds) - 1 AS hops;

MATCH (source:User {userId: 42})
MATCH (target:User {userId: 100})
CALL gds.shortestPath.dijkstra.stream('userSimilarity', {
  sourceNode: source,
  targetNode: target,
  relationshipWeightProperty: 'cost'
})
YIELD totalCost, nodeIds
RETURN 42 AS sourceUserId, 100 AS targetUserId, round(totalCost, 4) AS totalCost,
       size(nodeIds) - 1 AS hops;

MATCH (source:User {userId: 500})
MATCH (target:User {userId: 1500})
CALL gds.shortestPath.dijkstra.stream('userSimilarity', {
  sourceNode: source,
  targetNode: target,
  relationshipWeightProperty: 'cost'
})
YIELD totalCost, nodeIds
RETURN 500 AS sourceUserId, 1500 AS targetUserId, round(totalCost, 4) AS totalCost,
       size(nodeIds) - 1 AS hops;

// Cleanup
CALL gds.graph.drop('userSimilarity');
MATCH ()-[s:SIMILAR]-() DELETE s;
MATCH (u:User) REMOVE u.community;
