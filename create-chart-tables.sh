#!/bin/bash -e
# Tables for charting in Datasette, built after the snapshot is archived

# Weekly history of Premier Consulting partners (premier.csv is built by history.yml)
uv run sqlite-utils drop-table partners.db premier --ignore
curl -sf "https://kaihendry.github.io/aws-partners-datasette/premier.csv" |
	uv run sqlite-utils insert partners.db premier - --csv

sqlite3 partners.db <<'HERE'
-- One spelling per company, the latest one (e.g. ThoughtWorks -> Thoughtworks)
UPDATE premier SET company = latest.company
FROM (SELECT lower(company) AS k, company, max(date) FROM premier GROUP BY k) AS latest
WHERE lower(premier.company) = latest.k;

-- Each partner's weekly rank and percentile among Premier Consulting partners, one row per metric
DROP TABLE IF EXISTS premier_ranks;
CREATE TABLE premier_ranks AS
WITH ranked AS (
  SELECT date, company, certifications, launches,
    count(*) OVER (PARTITION BY date) AS premier_partners,
    rank() OVER (PARTITION BY date ORDER BY certifications DESC) AS certifications_rank,
    rank() OVER (PARTITION BY date ORDER BY launches DESC) AS launches_rank,
    round(100 * percent_rank() OVER (PARTITION BY date ORDER BY certifications), 1) AS certifications_percentile,
    round(100 * percent_rank() OVER (PARTITION BY date ORDER BY launches), 1) AS launches_percentile
  FROM premier
)
SELECT date, company, 'AWS certifications' AS metric, certifications AS value,
  certifications_rank AS rank, premier_partners, certifications_percentile AS percentile
FROM ranked
UNION ALL
SELECT date, company, 'Customer launches', launches, launches_rank, premier_partners, launches_percentile
FROM ranked
ORDER BY company, date, metric;
CREATE INDEX premier_ranks_company ON premier_ranks(company);

-- Active solutions of Premier Consulting partners, themed by keywords in their title, description and tags
DROP TABLE IF EXISTS solutions;
CREATE TABLE solutions AS
SELECT company, created, title, validation_level,
  CASE WHEN ai AND security THEN 'AI + Security' WHEN ai THEN 'AI' WHEN security THEN 'Security' ELSE 'Other' END AS theme
FROM (
  SELECT *,
    t GLOB '*[^a-z]ai[^a-z]*' OR t GLOB '*[^a-z]ia[^a-z]*' OR t LIKE '%generativ%' OR t LIKE '%genai%' OR t LIKE '%agentic%' OR t LIKE '%bedrock%'
      OR t LIKE '%machine learning%' OR t LIKE '%sagemaker%' OR t LIKE '%llm%' AS ai,
    t LIKE '%security%' OR t LIKE '%threat%' OR t LIKE '%guardduty%' OR t LIKE '%zero trust%' OR t LIKE '%identity%' AS security
  FROM (
    SELECT p.literal_name AS company,
      date(json_extract(s.value, '$.created_date')) AS created,
      json_extract(s.value, '$.title') AS title,
      json_extract(s.value, '$.validation_level_detailed') AS validation_level,
      ' ' || lower(json_extract(s.value, '$.title') || ' ' || coalesce(json_extract(s.value, '$.description'), '')
        || ' ' || coalesce(json_extract(s.value, '$.refiners'), '')) || ' ' AS t
    FROM partners p, json_each(p.solutions_nested) s
    WHERE p.current_program_status = 'Premier' AND p.customer_type = 'Consulting Partner'
      AND json_extract(s.value, '$.offering_status') = 'Active'
  )
);

-- Dated customer references of Premier Consulting partners (case studies have no dates).
-- Opportunity references have no expiry, so are assumed to last a year like manual ones
DROP TABLE IF EXISTS customer_references;
CREATE TABLE customer_references AS
SELECT company, record_type, customer_name, title, approval_date,
  coalesce(expiration_date, date(approval_date, '+1 year')) AS expiration_date,
  expiration_date IS NULL AS expiry_estimated
FROM (
  SELECT p.literal_name AS company,
    json_extract(r.value, '$.record_type') AS record_type,
    json_extract(r.value, '$.customer_name') AS customer_name,
    json_extract(r.value, '$.title') AS title,
    json_extract(r.value, '$.approval_date') AS approval_date,
    json_extract(r.value, '$.expiration_date') AS expiration_date
  FROM partners p, json_each(p.references_nested) r
  WHERE p.current_program_status = 'Premier' AND p.customer_type = 'Consulting Partner'
)
WHERE approval_date IS NOT NULL;

-- AI & Security competencies, specialisations and service deliveries held by Premier Consulting partners
DROP TABLE IF EXISTS ai_security_credentials;
CREATE TABLE ai_security_credentials AS
WITH premier_partners AS (
  SELECT * FROM partners WHERE current_program_status = 'Premier' AND customer_type = 'Consulting Partner'
), held AS (
  SELECT literal_name AS company, 'Competency' AS kind, j.value AS credential
  FROM premier_partners, json_each(competency_membership) j
  WHERE (j.value LIKE 'AI %' OR j.value LIKE 'Machine Learning%' OR j.value LIKE '%Security%' OR j.value LIKE 'MSSP%')
    AND j.value NOT LIKE '%ISV%' AND j.value NOT LIKE '%Software%'
  UNION ALL
  SELECT literal_name, 'Specialisation', substr(j.value, 12)
  FROM premier_partners, json_each(refiners) j
  WHERE j.value GLOB 'Use Case : AI : *' OR j.value GLOB 'Use Case : Machine Learning : *'
    OR j.value GLOB 'Use Case : Security : *' OR j.value GLOB 'Use Case : Managed Security Services : *'
  UNION ALL
  SELECT literal_name, 'Service delivery', j.value
  FROM premier_partners, json_each(service_membership) j
  WHERE j.value LIKE '%Security%' OR j.value LIKE '%WAF%' OR j.value LIKE '%GuardDuty%'
    OR j.value LIKE '%Bedrock%' OR j.value LIKE '%SageMaker%'
)
SELECT company, kind, credential,
  CASE WHEN credential IN (SELECT credential FROM held WHERE company = 'Thoughtworks')
    THEN 'Thoughtworks holds' ELSE 'Thoughtworks lacks' END AS thoughtworks
FROM held;
HERE

echo "Premier history: $(sqlite3 partners.db 'SELECT count(DISTINCT date) || " weeks, " || count(*) || " rows" FROM premier')"
echo "Premier solutions: $(sqlite3 partners.db 'SELECT count(*) FROM solutions'), AI & Security credentials: $(sqlite3 partners.db 'SELECT count(*) FROM ai_security_credentials'), references: $(sqlite3 partners.db 'SELECT count(*) FROM customer_references')"
