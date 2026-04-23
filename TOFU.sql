WITH
blended AS (
  SELECT
    DATE_TRUNC(first_transaction_date, MONTH) AS first_transaction_month,
    country,
    SUM(revenue_ltv)   AS blended_ltv,
    SUM(users_initial) AS blended_initial_purchases
  FROM analytics.cohort_ltv_daily_marketing
  WHERE month_index = 35
    AND first_transaction_date <= CURRENT_DATE('Asia/Seoul') - INTERVAL 4 DAY
  GROUP BY 1, 2
),

-- Paid / Affiliate / Influencer attribution metrics (Naver Brand Search Ads excluded from Paid)
attributed AS (
  SELECT
    DATE_TRUNC(attribution_date, MONTH) AS first_transaction_month,
    CASE WHEN country IN ('Germany','Italy','Turkey') THEN country
         ELSE UDFs.country_group_marketing(country) END AS country,
    bucketed_channel,
    SUM(ltv)                                  AS ltv,
    SUM(initial_purchases)                    AS initial_purchases,
    SUM(trial_converts_and_initial_purchases) AS trial_converts_and_initial_purchases,
    SUM(installs)                             AS installs,
    SUM(signups)                              AS signups,
    SUM(trial_starts)                         AS trial_starts,
    SUM(trial_converts)                       AS trial_converts
  FROM analytics.marketing_attribution_aggregate_attribution_date_cohort
  WHERE attribution_date <= CURRENT_DATE('Asia/Seoul') - INTERVAL 4 DAY
    AND bucketed_channel IN ('Paid','Affiliate','Influencer')
    AND NOT (bucketed_channel = 'Paid' AND channel = 'Naver Brand Search Ads')
  GROUP BY 1, 2, 3
),

-- Organic = leftover attribution buckets (everything not in Paid/Affiliate/Influencer,
-- plus Paid's Naver Brand Search Ads carve-out). Analogous to organic spend.
organic_attributed AS (
  SELECT
    DATE_TRUNC(attribution_date, MONTH) AS first_transaction_month,
    CASE WHEN country IN ('Germany','Italy','Turkey') THEN country
         ELSE UDFs.country_group_marketing(country) END AS country,
    SUM(trial_converts_and_initial_purchases) AS trial_converts_and_initial_purchases
  FROM analytics.marketing_attribution_aggregate_attribution_date_cohort
  WHERE attribution_date <= CURRENT_DATE('Asia/Seoul') - INTERVAL 4 DAY
    AND (
      bucketed_channel NOT IN ('Paid','Affiliate','Influencer')
      OR (bucketed_channel = 'Paid' AND channel = 'Naver Brand Search Ads')
    )
  GROUP BY 1, 2
),

spend AS (
  SELECT
    DATE_TRUNC(CAST(date_start AS DATE), MONTH) AS first_transaction_month,
    CASE WHEN country IN ('Germany','Italy','Turkey') THEN country
         ELSE UDFs.country_group_marketing(country) END AS country,
    IF(bucketed_channel IN ('Paid','Affiliate','Influencer'), bucketed_channel, 'Organic') AS bucketed_channel,
    SUM(spend)       AS spend,
    SUM(impressions) AS impressions,
    SUM(clicks)      AS clicks
  FROM analytics.marketing_spend_daily
  GROUP BY 1, 2, 3
)

-- Paid / Affiliate / Influencer
SELECT
  COALESCE(a.first_transaction_month, s.first_transaction_month) AS first_transaction_month,
  COALESCE(a.country, s.country)                                 AS country,
  COALESCE(a.bucketed_channel, s.bucketed_channel)               AS bucketed_channel,
  a.ltv,
  s.spend,
  s.impressions,
  s.clicks,
  a.initial_purchases,
  a.trial_converts_and_initial_purchases,
  a.installs,
  a.signups,
  a.trial_starts,
  a.trial_converts
FROM attributed a
FULL OUTER JOIN spend s USING (first_transaction_month, country, bucketed_channel)
WHERE COALESCE(a.bucketed_channel, s.bucketed_channel) IN ('Paid','Affiliate','Influencer')
  AND COALESCE(a.first_transaction_month, s.first_transaction_month)
      BETWEEN '2022-01-01' AND CURRENT_DATE('Asia/Seoul') - INTERVAL 4 DAY

UNION ALL

-- Organic: blended − attributed for ltv and initial_purchases;
-- TCIP and spend/impressions/clicks come from leftover buckets in their source tables
SELECT
  b.first_transaction_month,
  b.country,
  'Organic',
  b.blended_ltv               - COALESCE(a.ltv, 0),
  s.spend,
  s.impressions,
  s.clicks,
  b.blended_initial_purchases - COALESCE(a.initial_purchases, 0) - COALESCE(a.trial_converts, 0),
  b.blended_initial_purchases - COALESCE(a.trial_converts_and_initial_purchases, 0),
  NULL, NULL, NULL, NULL
FROM blended b
LEFT JOIN (
  SELECT
    first_transaction_month, country,
    SUM(ltv)                AS ltv,
    SUM(trial_converts)     AS trial_converts,
    SUM(initial_purchases)  AS initial_purchases,
    SUM(trial_converts_and_initial_purchases) AS trial_converts_and_initial_purchases
  FROM attributed
  GROUP BY 1, 2
) a USING (first_transaction_month, country)
LEFT JOIN spend s
  ON s.first_transaction_month = b.first_transaction_month
 AND s.country                 = b.country
 AND s.bucketed_channel        = 'Organic'
WHERE b.first_transaction_month >= '2022-01-01'
  AND b.first_transaction_month <= CURRENT_DATE('Asia/Seoul') - INTERVAL 4 DAY
ORDER BY 1, 2, 3
