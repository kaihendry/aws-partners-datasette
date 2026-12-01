#!/bin/bash
set -eo pipefail

# 10 per request: 30 passed the API's response size limit (HTTP 500) in Nov 2026
size=10
from=0
page=$(mktemp)
pages=$(mktemp)

# One page of partners. Past ~400 requests in 5 minutes the API blocks (HTTP 310, empty body),
# so on failure wait for the block to lift
fetch() {
	for attempt in 1 2 3 4 5 6; do
		curl -fsS --retry 5 --retry-all-errors "https://api.finder.partners.aws.a2z.com/search?locale=en&size=$size&from=$from" |
			jq -e '.message.results | map(del(._source) + ._source)' > $page && return
		echo "Fetching from $from failed (attempt $attempt), waiting a minute" >&2
		sleep 60
	done
	return 1
}

# Exits on failure, so a partial scrape is never archived
while true
do
	fetch
	count=$(jq 'length' $page)
	echo Fetched $count records from $from
	test $count -eq 0 && break
	cat $page >> $pages
	from=$(($from + $size))
	sleep 1 # stay under the rate limit
done

jq -s 'add' < $pages > $page
jq 'length' $page
mv $page partners.json
