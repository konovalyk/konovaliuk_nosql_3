#!/bin/sh
# Load MovieLens graph via cypher-shell inside the Neo4j container.
set -e
CYPHER="cypher-shell -u neo4j -p password123"
$CYPHER -f /var/lib/neo4j/import/../queries/part2_load.cypher 2>/dev/null || true
