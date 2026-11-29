#!/bin/bash -e
# Weekly history of Premier Consulting partners (premier.csv is built by history.yml), for charting in Datasette

uv run sqlite-utils drop-table partners.db premier --ignore
curl -sf "https://kaihendry.github.io/aws-partners-datasette/premier.csv" |
	uv run sqlite-utils insert partners.db premier - --csv

# One spelling per company, the latest one (e.g. ThoughtWorks -> Thoughtworks)
sqlite3 partners.db <<HERE
UPDATE premier SET company = latest.company
FROM (SELECT lower(company) AS k, company, max(date) FROM premier GROUP BY k) AS latest
WHERE lower(premier.company) = latest.k;
HERE

echo "Premier history: $(sqlite3 partners.db 'SELECT count(DISTINCT date) || " weeks, " || count(*) || " rows" FROM premier')"
