/*
ConnectSphere | Customer churn and retention | MySQL 8.0+

Business problem
Where do users stop engaging, why does paid access end, and which retention
opportunity should the product team investigate first?

First run 01_Create_and_Load_Data.sql and verify all four counts match.
Run the SETUP section below once, then select any complete numbered query.
01-04  User growth, retention and cohorts
05-08  Onboarding, feature usage and early warning signs
09-13  Paid conversion, subscriber churn and revenue
14-15  Notification delivery and subsequent activity

Observation window: 2025-11-01 inclusive through 2026-11-01 exclusive.
Activity: feed view, profile completion, message, group visit, or post.
All monthly dates denote the first day of the calendar month.
*/

USE connect_sphere;

-- INDEXES | Run these checks if you want to inspect the indexes in Workbench.
-- SHOW INDEX FROM app_events;
-- SHOW INDEX FROM payment_attempts;
-- The import script creates these indexes. Only run the matching statement if
-- its index is missing. The first supports looking up a user's activity over
-- time, the second supports event-type lookups, and the third identifies retries.
-- CREATE INDEX idx_event_user_time ON app_events (user_id, event_at);
-- CREATE INDEX idx_event_name_user_time ON app_events (event_name, user_id, event_at);
-- CREATE UNIQUE INDEX uq_invoice_attempt ON payment_attempts (invoice_id, attempt_number);

-- SETUP | Shared calendar, activity and inactivity periods

CREATE OR REPLACE VIEW cs_months AS
-- Each reporting month in this dataset has signups.
SELECT DISTINCT CAST(DATE_FORMAT(signup_at, '%Y-%m-01') AS DATE) AS month_start
FROM users;

CREATE OR REPLACE VIEW cs_features AS
SELECT 'feed_viewed' AS feature
UNION ALL SELECT 'profile_completed'
UNION ALL SELECT 'message_sent'
UNION ALL SELECT 'group_visited'
UNION ALL SELECT 'post_created';

CREATE OR REPLACE VIEW cs_activity AS
SELECT e.user_id, e.event_at, e.event_name
FROM app_events AS e
JOIN cs_features AS f ON f.feature = e.event_name;

CREATE OR REPLACE VIEW cs_active_months AS
SELECT DISTINCT user_id, CAST(DATE_FORMAT(event_at, '%Y-%m-01') AS DATE) AS month_start
FROM cs_activity;

CREATE OR REPLACE VIEW cs_user_months AS
SELECT u.*, CAST(DATE_FORMAT(signup_at, '%Y-%m-01') AS DATE) AS cohort_month
FROM users AS u;

-- LEAD finds the next meaningful action for the same user.
CREATE OR REPLACE VIEW cs_activity_gaps AS
SELECT user_id, event_at AS last_at,
       LEAD(event_at) OVER (PARTITION BY user_id ORDER BY event_at) AS next_at
FROM (SELECT DISTINCT user_id, event_at FROM cs_activity) AS activity_times;

CREATE OR REPLACE VIEW cs_inactivity AS
SELECT user_id, last_at, TIMESTAMPADD(DAY, 30, last_at) AS inactive_at, next_at
FROM cs_activity_gaps
WHERE TIMESTAMPADD(DAY, 30, last_at) < '2026-11-01'
  AND (next_at IS NULL OR next_at > TIMESTAMPADD(DAY, 30, last_at));

-- One row per active user per month, with a 1 if they returned next month.
-- October 2026 is excluded because November activity is unavailable.
CREATE OR REPLACE VIEW cs_monthly_returns AS
SELECT a.month_start, a.user_id,
       CASE WHEN b.user_id IS NULL THEN 0 ELSE 1 END AS returned
FROM cs_active_months AS a
LEFT JOIN cs_active_months AS b ON b.user_id = a.user_id
 AND b.month_start = TIMESTAMPADD(MONTH, 1, a.month_start)
WHERE a.month_start < '2026-10-01';

-- ============================================================
-- GROWTH AND RETENTION
-- ============================================================

-- 01 | How many users sign up each month, and how many active users are new or returning?
-- Signups count everyone who registered. Active users performed a meaningful action.
WITH signups AS (
    SELECT cohort_month, COUNT(*) AS signups
    FROM cs_user_months GROUP BY cohort_month
)
SELECT s.cohort_month, s.signups, COUNT(a.user_id) AS active_users,
       COUNT(CASE WHEN u.cohort_month = s.cohort_month THEN 1 END) AS new_active,
       COUNT(CASE WHEN u.cohort_month < s.cohort_month THEN 1 END) AS returning_active
FROM signups AS s
LEFT JOIN cs_active_months AS a ON a.month_start = s.cohort_month
LEFT JOIN cs_user_months AS u ON u.user_id = a.user_id
GROUP BY s.cohort_month, s.signups
ORDER BY s.cohort_month;

-- 02 | What percentage of active users return the following month?
-- The average of a 0/1 return flag is the fraction who returned.
SELECT month_start, COUNT(*) AS active_users, SUM(returned) AS retained_users,
       ROUND(100 * AVG(returned), 2) AS retention_pct
FROM cs_monthly_returns
GROUP BY month_start
ORDER BY month_start;

-- 03 | How many users become inactive, and how many return within the next 30 days?
WITH periods AS (
    SELECT user_id, DATE_FORMAT(inactive_at, '%Y-%m-01') AS month_start,
           TIMESTAMPADD(DAY, 30, inactive_at) AS followup_end, next_at
    FROM cs_inactivity
),
users_by_month AS (
    SELECT month_start, user_id,
           MAX(CASE WHEN followup_end <= '2026-11-01' THEN 1 ELSE 0 END) AS eligible,
           MAX(CASE WHEN followup_end <= '2026-11-01' AND next_at < followup_end
                    THEN 1 ELSE 0 END) AS returned
    FROM periods GROUP BY month_start, user_id
)
SELECT month_start, COUNT(*) AS inactive_users, SUM(eligible) AS eligible_users,
       SUM(returned) AS returned_users,
       ROUND(100.0 * SUM(returned) / NULLIF(SUM(eligible), 0), 2) AS return_pct
FROM users_by_month GROUP BY month_start ORDER BY month_start;

-- 04 | Which signup cohorts have the highest retention at months 1, 2 and 3?
-- Denominator includes every signup. Unobserved cohort ages are omitted.
WITH ages AS (SELECT 1 AS age_months UNION ALL SELECT 2 UNION ALL SELECT 3),
cohort_counts AS (
    SELECT u.cohort_month, g.age_months, COUNT(*) AS cohort_users,
           COUNT(a.user_id) AS active_users,
           ROUND(100.0 * COUNT(a.user_id) / COUNT(*), 2) AS retention_pct
    FROM cs_user_months AS u CROSS JOIN ages AS g
    LEFT JOIN cs_active_months AS a ON a.user_id = u.user_id
     AND a.month_start = TIMESTAMPADD(MONTH, g.age_months, u.cohort_month)
    WHERE TIMESTAMPADD(MONTH, g.age_months, u.cohort_month) < '2026-11-01'
    GROUP BY u.cohort_month, g.age_months
)
-- Compare cohorts at the same age. Rank 1 has the highest retention.
SELECT cohort_counts.*,
       DENSE_RANK() OVER (
           PARTITION BY age_months ORDER BY 1.0 * active_users / cohort_users DESC
       ) AS retention_rank
FROM cohort_counts
ORDER BY age_months, retention_rank, cohort_month;

-- ============================================================
-- ONBOARDING AND PRODUCT BEHAVIOUR
-- ============================================================

-- 05 | Where is the largest first-week onboarding drop-off?
-- Only count messages sent after the first profile completion.
WITH profiles AS (
    SELECT u.user_id, u.signup_at, MIN(e.event_at) AS profile_at
    FROM users AS u
    LEFT JOIN cs_activity AS e ON e.user_id = u.user_id AND e.event_name = 'profile_completed'
     AND e.event_at >= u.signup_at AND e.event_at < TIMESTAMPADD(DAY, 7, u.signup_at)
    WHERE TIMESTAMPADD(DAY, 7, u.signup_at) <= '2026-11-01'
    GROUP BY u.user_id, u.signup_at
),
funnel AS (
    SELECT p.user_id, p.profile_at, MIN(e.event_at) AS message_at
    FROM profiles AS p
    LEFT JOIN cs_activity AS e ON e.user_id = p.user_id AND e.event_name = 'message_sent'
     AND e.event_at > p.profile_at AND e.event_at < TIMESTAMPADD(DAY, 7, p.signup_at)
    GROUP BY p.user_id, p.profile_at
),
steps AS (
    SELECT 1 AS seq, 'Signup' AS step_name, COUNT(*) AS users FROM funnel
    UNION ALL SELECT 2, 'Profile completed', COUNT(profile_at) FROM funnel
    UNION ALL SELECT 3, 'First message', COUNT(message_at) FROM funnel
),
-- LAG gives each funnel step its preceding step count.
compared AS (
    SELECT steps.*, LAG(users) OVER (ORDER BY seq) AS previous_users FROM steps
)
SELECT step_name, users, previous_users - users AS users_lost,
       ROUND(100.0 * (previous_users - users) / NULLIF(previous_users, 0), 2) AS dropoff_pct
FROM compared ORDER BY seq;

-- 06 | Which first-week features are associated with higher next-month retention?
-- Compare users within signup cohorts. Require the seven-day feature window
-- to end before the outcome month begins so activity cannot count in both windows.
WITH early_use AS (
    SELECT DISTINCT u.user_id, e.event_name
    FROM users AS u JOIN cs_activity AS e ON e.user_id = u.user_id
     AND e.event_at >= u.signup_at AND e.event_at < TIMESTAMPADD(DAY, 7, u.signup_at)
)
SELECT u.cohort_month, f.feature,
       CASE WHEN e.user_id IS NULL THEN 'Did not use' ELSE 'Used' END AS feature_group,
       COUNT(*) AS users, COUNT(a.user_id) AS retained_users,
       ROUND(100.0 * COUNT(a.user_id) / COUNT(*), 2) AS retention_pct
FROM cs_user_months AS u CROSS JOIN cs_features AS f
LEFT JOIN early_use AS e ON e.user_id = u.user_id AND e.event_name = f.feature
LEFT JOIN cs_active_months AS a ON a.user_id = u.user_id
 AND a.month_start = TIMESTAMPADD(MONTH, 1, u.cohort_month)
WHERE u.cohort_month < '2026-10-01'
  AND TIMESTAMPADD(DAY, 7, u.signup_at) <= TIMESTAMPADD(MONTH, 1, u.cohort_month)
GROUP BY u.cohort_month, f.feature, feature_group
ORDER BY u.cohort_month, f.feature, feature_group;

-- 07 | Which platforms and acquisition channels lose the most active users?
-- Loss here means no activity in the next calendar month.
WITH segments AS (
    SELECT user_id, 'Platform' AS segment_type, platform AS segment FROM users
    UNION ALL
    SELECT user_id, 'Acquisition channel', acquisition_channel FROM users
)
SELECT a.month_start, s.segment_type, s.segment, COUNT(*) AS active_users,
       SUM(1 - a.returned) AS users_lost, ROUND(100 * AVG(1 - a.returned), 2) AS loss_pct
FROM cs_monthly_returns AS a
JOIN segments AS s ON s.user_id = a.user_id
GROUP BY a.month_start, s.segment_type, s.segment
ORDER BY a.month_start, s.segment_type, users_lost DESC;

-- 08 | Do active days and messages decline before users go inactive?
-- Anchor on each user's last action of the month. Compare three seven-day
-- windows ending on that day for users who do / do not return within 30 days.
-- Match calendar month and signup cohort; require full history and follow-up.
WITH anchors AS (
    SELECT user_id, DATE_FORMAT(last_at, '%Y-%m-01') AS anchor_month, MAX(last_at) AS anchor_at
    FROM cs_activity_gaps GROUP BY user_id, anchor_month
),
weeks AS (SELECT 0 AS weeks_back UNION ALL SELECT 1 UNION ALL SELECT 2),
per_user AS (
    SELECT a.user_id, a.anchor_month, u.cohort_month, w.weeks_back,
           CASE WHEN g.next_at IS NULL OR g.next_at > TIMESTAMPADD(DAY, 30, a.anchor_at)
                THEN 'Became inactive' ELSE 'Returned' END AS outcome,
           COUNT(DISTINCT DATE(e.event_at)) AS active_days,
           COUNT(CASE WHEN e.event_name = 'message_sent' THEN 1 END) AS messages
    FROM anchors AS a
    JOIN cs_activity_gaps AS g ON g.user_id = a.user_id AND g.last_at = a.anchor_at
    JOIN cs_user_months AS u ON u.user_id = a.user_id
    CROSS JOIN weeks AS w
    LEFT JOIN cs_activity AS e ON e.user_id = a.user_id
     AND e.event_at >= TIMESTAMPADD(DAY, -6 - 7 * w.weeks_back, DATE(a.anchor_at))
     AND e.event_at < TIMESTAMPADD(DAY, 1 - 7 * w.weeks_back, DATE(a.anchor_at))
    WHERE u.signup_at <= TIMESTAMPADD(DAY, -20, DATE(a.anchor_at))
      AND TIMESTAMPADD(DAY, 30, a.anchor_at) < '2026-11-01'
    GROUP BY a.user_id, a.anchor_month, u.cohort_month, w.weeks_back, outcome
)
SELECT anchor_month, cohort_month, outcome, weeks_back, COUNT(*) AS users,
       ROUND(AVG(active_days), 2) AS avg_active_days, ROUND(AVG(messages), 2) AS avg_messages
FROM per_user GROUP BY anchor_month, cohort_month, outcome, weeks_back
ORDER BY anchor_month, cohort_month, outcome, weeks_back DESC;

-- ============================================================
-- SUBSCRIPTIONS AND REVENUE
-- ============================================================

-- 09 | What percentage of signups start paying within 30 days, by cohort and channel?
WITH first_paid AS (
    SELECT user_id, MIN(started_at) AS first_start FROM subscriptions GROUP BY user_id
)
SELECT u.cohort_month, u.acquisition_channel, COUNT(*) AS eligible_signups,
       COUNT(p.user_id) AS converted_users,
       ROUND(100.0 * COUNT(p.user_id) / COUNT(*), 2) AS conversion_pct
FROM cs_user_months AS u LEFT JOIN first_paid AS p ON p.user_id = u.user_id
 AND p.first_start >= u.signup_at AND p.first_start < TIMESTAMPADD(DAY, 30, u.signup_at)
WHERE TIMESTAMPADD(DAY, 30, u.signup_at) <= '2026-11-01'
GROUP BY u.cohort_month, u.acquisition_channel ORDER BY u.cohort_month, conversion_pct DESC;

-- 10 | Which plans and billing intervals have the highest monthly paid churn?
-- Count users with access at month start. A cancellation request alone does
-- not end access. Check whether the user still has ANY paid access at month-end.
WITH opening AS (
    SELECT DISTINCT m.month_start, s.plan, s.billing_interval, s.user_id
    FROM cs_months AS m JOIN subscriptions AS s
      ON s.started_at <= m.month_start
     AND (s.access_ended_at IS NULL OR s.access_ended_at > m.month_start)
),
closing AS (
    SELECT DISTINCT m.month_start, s.user_id
    FROM cs_months AS m JOIN subscriptions AS s
      ON s.started_at < TIMESTAMPADD(MONTH, 1, m.month_start)
     AND (s.access_ended_at IS NULL OR s.access_ended_at >= TIMESTAMPADD(MONTH, 1, m.month_start))
)
SELECT o.month_start, o.plan, o.billing_interval, COUNT(*) AS opening_subscribers,
       COUNT(*) - COUNT(c.user_id) AS churned_subscribers,
       ROUND(100.0 * (COUNT(*) - COUNT(c.user_id)) / COUNT(*), 2) AS paid_churn_pct
FROM opening AS o LEFT JOIN closing AS c ON c.month_start = o.month_start AND c.user_id = o.user_id
GROUP BY o.month_start, o.plan, o.billing_interval ORDER BY o.month_start, paid_churn_pct DESC;

-- 11 | Why does paid access end, and what share of losses has each reason?
WITH losses AS (
    SELECT DATE_FORMAT(access_ended_at, '%Y-%m-01') AS loss_month,
           COALESCE(NULLIF(end_reason, ''), 'unknown') AS reason,
           COUNT(*) AS ended_subscriptions
    FROM subscriptions WHERE access_ended_at IS NOT NULL
    GROUP BY loss_month, reason
)
-- The window sum gives the total losses for the same month across reasons.
SELECT losses.*, ROUND(100.0 * ended_subscriptions /
       SUM(ended_subscriptions) OVER (PARTITION BY loss_month), 2) AS share_of_losses_pct
FROM losses ORDER BY loss_month, ended_subscriptions DESC;

-- 12 | How often do retries recover an initially failed invoice, and how much INR?
-- The retry schedule runs through day 3. Exclude initial attempts too recent
-- for that retry; use the first successful retry amount once per invoice.
WITH successful_retries AS (
    SELECT invoice_id, MIN(attempt_number) AS first_success
    FROM payment_attempts WHERE attempt_number > 1 AND status = 'succeeded' GROUP BY invoice_id
)
SELECT DATE_FORMAT(p.attempted_at, '%Y-%m-01') AS first_attempt_month,
       COUNT(*) AS initially_failed, COUNT(r.invoice_id) AS recovered_invoices,
       ROUND(100.0 * COUNT(r.invoice_id) / COUNT(*), 2) AS recovery_pct,
       COALESCE(SUM(paid.amount), 0) AS recovered_inr
FROM payment_attempts AS p LEFT JOIN successful_retries AS r
  ON r.invoice_id = p.invoice_id
LEFT JOIN payment_attempts AS paid ON paid.invoice_id = r.invoice_id
 AND paid.attempt_number = r.first_success
WHERE p.attempt_number = 1 AND p.status = 'failed'
  AND TIMESTAMPADD(DAY, 3, p.attempted_at) < '2026-11-01'
GROUP BY first_attempt_month ORDER BY first_attempt_month;

-- 13 | How much monthly recurring revenue is lost when subscriptions end?
-- Gross monthly-equivalent value of ended subscriptions, in INR.
SELECT DATE_FORMAT(access_ended_at, '%Y-%m-01') AS loss_month, plan,
       COUNT(*) AS ended_subscriptions,
       ROUND(SUM(CASE billing_interval WHEN 'annual' THEN recurring_price / 12.0
                                       WHEN 'monthly' THEN recurring_price END), 2) AS lost_mrr_inr
FROM subscriptions WHERE access_ended_at IS NOT NULL
GROUP BY loss_month, plan ORDER BY loss_month, lost_mrr_inr DESC;

-- ============================================================
-- NOTIFICATIONS
-- ============================================================

-- 14 | After 30 days of inactivity, how often does a user return within seven
-- days of the first notification delivered during that inactivity period?
-- Unit = inactivity period. Use only the first delivery before the next
-- meaningful action. Require seven full days after delivery.
WITH first_notice AS (
    SELECT i.user_id, i.last_at, i.next_at, MIN(n.event_at) AS notice_at
    FROM cs_inactivity AS i JOIN app_events AS n ON n.user_id = i.user_id
     AND n.event_name = 'notification_delivered' AND n.event_at >= i.inactive_at
     AND (i.next_at IS NULL OR n.event_at < i.next_at)
    GROUP BY i.user_id, i.last_at, i.next_at
)
SELECT DATE_FORMAT(notice_at, '%Y-%m-01') AS notice_month, COUNT(*) AS eligible_periods,
       COUNT(CASE WHEN next_at < TIMESTAMPADD(DAY, 7, notice_at) THEN 1 END) AS periods_with_return,
       ROUND(100.0 * COUNT(CASE WHEN next_at < TIMESTAMPADD(DAY, 7, notice_at) THEN 1 END)
             / COUNT(*), 2) AS return_pct
FROM first_notice WHERE TIMESTAMPADD(DAY, 7, notice_at) <= '2026-11-01'
GROUP BY notice_month ORDER BY notice_month;

-- 15 | How does next-month retention differ after zero, one, or two or more deliveries?
-- Start with all active users so the zero-delivery group is included.
-- The comparison describes an association; it cannot establish a causal effect.
WITH notices AS (
    SELECT user_id, DATE_FORMAT(event_at, '%Y-%m-01') AS month_start, COUNT(*) AS deliveries
    FROM app_events WHERE event_name = 'notification_delivered'
    GROUP BY user_id, month_start
)
SELECT a.month_start, CASE COALESCE(n.deliveries, 0) WHEN 0 THEN '0' WHEN 1 THEN '1'
                      ELSE '2+' END AS delivery_group,
       COUNT(*) AS active_users, SUM(a.returned) AS retained_users,
       ROUND(100 * AVG(a.returned), 2) AS retention_pct
FROM cs_monthly_returns AS a
LEFT JOIN notices AS n ON n.user_id = a.user_id AND n.month_start = a.month_start
GROUP BY a.month_start, delivery_group ORDER BY a.month_start, delivery_group;
