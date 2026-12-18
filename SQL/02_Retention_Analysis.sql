/*
Customer-Churn-And-Retention-Analysis
15 business questions for MySQL 8.0+ | All amounts in INR
*/


-- Use the same database as the original import script.
-- IF NOT EXISTS keeps the existing database and its tables intact.
CREATE DATABASE IF NOT EXISTS connect_sphere CHARACTER SET utf8mb4;
USE connect_sphere;

-- View 1. Keep only actions that count as product use.
-- A delivered notification alone does not make a user active.
-- DATE_FORMAT returns text. CAST turns the first day back into a date.
CREATE OR REPLACE VIEW v_meaningful_activity AS
SELECT user_id,
       event_at,
       event_name,
       CAST(DATE_FORMAT(event_at, '%Y-%m-01') AS DATE) AS month_start
FROM app_events
WHERE event_name IN ('feed_viewed', 'profile_completed', 'message_sent',
                     'group_visited', 'post_created');

-- View 2. One row per active user per month, even if they sent 50 messages.
-- Q08 also needs the time of each user's last action that month.
CREATE OR REPLACE VIEW v_active_months AS
SELECT user_id,
       month_start,
       MAX(event_at) AS last_action
FROM v_meaningful_activity
GROUP BY user_id, month_start;

-- View 3. Look for the same user exactly one calendar month later.
-- LEFT JOIN keeps people who did not come back. October has no next month
-- in the data, so September is the last starting month we can measure.
CREATE OR REPLACE VIEW v_monthly_returns AS
SELECT a.user_id,
       a.month_start,
       CASE WHEN b.user_id IS NULL THEN 0 ELSE 1 END AS returned
FROM v_active_months a
LEFT JOIN v_active_months b
       ON a.user_id = b.user_id
      AND b.month_start = DATE_ADD(a.month_start, INTERVAL 1 MONTH)
WHERE a.month_start < '2026-10-01';

-- View 4. One row per period of inactivity. A user can have several.
-- LEAD reads the next action in time order and starts over for each user.
-- GROUP BY combines actions at the same instant before LEAD runs.
-- Coming back at exactly 30 days still counts as a return in this project.
CREATE OR REPLACE VIEW v_inactive_periods AS
WITH action_dates AS (
    SELECT user_id,
           event_at AS last_at,
           DATE_ADD(event_at, INTERVAL 30 DAY) AS inactive_at,
           LEAD(event_at) OVER (PARTITION BY user_id ORDER BY event_at) AS next_at
    FROM v_meaningful_activity
    GROUP BY user_id, event_at
)
SELECT user_id, last_at, inactive_at, next_at
FROM action_dates
WHERE inactive_at < '2026-11-01'
  AND (next_at IS NULL OR next_at > inactive_at);

-- =========================== SETUP END ===========================
-- Optional check. Remove the two dashes from one line to run it.
-- SELECT * FROM v_active_months ORDER BY user_id, month_start LIMIT 10;
-- SELECT * FROM v_inactive_periods ORDER BY user_id, last_at LIMIT 10;


-- ===================== GROWTH AND RETENTION ======================

-- Q01. How many users sign up each month, and how many active users are new or returning?
-- Count signups separately so a person who never used the app still counts.
-- New means active in the signup month. Returning means signed up earlier.
WITH signup_dates AS (
    SELECT user_id,
           CAST(DATE_FORMAT(signup_at, '%Y-%m-01') AS DATE) AS signup_month
    FROM users
),
signups AS (
    SELECT signup_month, COUNT(*) AS signups
    FROM signup_dates
    GROUP BY signup_month
)
SELECT s.signup_month AS cohort_month,
       s.signups,
       COUNT(a.user_id) AS active_users,
       SUM(CASE WHEN u.signup_month = a.month_start THEN 1 ELSE 0 END) AS new_active,
       SUM(CASE WHEN u.signup_month < a.month_start THEN 1 ELSE 0 END) AS returning_active
FROM signups s
LEFT JOIN v_active_months a ON a.month_start = s.signup_month
LEFT JOIN signup_dates u ON u.user_id = a.user_id
GROUP BY s.signup_month, s.signups
ORDER BY s.signup_month;


-- Q02. What percentage of active users return the following month?
-- The date labels the starting month. Read September as September to October.
SELECT month_start,
       COUNT(*) AS active_users,
       SUM(returned) AS retained_users,
       ROUND(100 * AVG(returned), 2) AS retention_pct
FROM v_monthly_returns
GROUP BY month_start
ORDER BY month_start;


-- Q03. How many users become inactive, and how many return within the next 30 days?
-- First wait 30 days for inactivity. Then allow another 30 days for a return.
-- Count each person once per month. Only people with full follow-up enter the rate.
WITH periods AS (
    SELECT user_id,
           DATE_FORMAT(inactive_at, '%Y-%m-01') AS month_start,
           DATE_ADD(inactive_at, INTERVAL 30 DAY) AS deadline,
           next_at
    FROM v_inactive_periods
),
monthly_counts AS (
    SELECT month_start,
           COUNT(DISTINCT user_id) AS inactive_users,
           COUNT(DISTINCT CASE
               WHEN deadline <= '2026-11-01' THEN user_id
           END) AS eligible_users,
           COUNT(DISTINCT CASE
               WHEN deadline <= '2026-11-01' AND next_at < deadline THEN user_id
           END) AS returned_users
    FROM periods
    GROUP BY month_start
)
SELECT month_start, inactive_users, eligible_users, returned_users,
       ROUND(100.0 * returned_users / NULLIF(eligible_users, 0), 2) AS return_pct
FROM monthly_counts
ORDER BY month_start;


-- Q04. Which signup cohorts have the highest retention at months 1, 2 and 3?
-- For a January signup, check February, March and April. CROSS JOIN creates
-- those three checks per user. Exclude months we have not observed yet.
WITH cohorts AS (
    SELECT user_id,
           CAST(DATE_FORMAT(signup_at, '%Y-%m-01') AS DATE) AS cohort_month
    FROM users
),
ages AS (
    SELECT 1 AS age_months
    UNION ALL SELECT 2
    UNION ALL SELECT 3
),
cohort_counts AS (
    SELECT c.cohort_month,
           g.age_months,
           COUNT(*) AS cohort_users,
           COUNT(a.user_id) AS active_users
    FROM cohorts c
    CROSS JOIN ages g
    LEFT JOIN v_active_months a
           ON a.user_id = c.user_id
          AND a.month_start = DATE_ADD(c.cohort_month, INTERVAL g.age_months MONTH)
    WHERE DATE_ADD(c.cohort_month, INTERVAL g.age_months MONTH) < '2026-11-01'
    GROUP BY c.cohort_month, g.age_months
)
-- Rank within the same age. Ties share a rank. Round only for display.
SELECT cohort_month, age_months, cohort_users, active_users,
       ROUND(100.0 * active_users / cohort_users, 2) AS retention_pct,
       DENSE_RANK() OVER (
           PARTITION BY age_months
           ORDER BY 1.0 * active_users / cohort_users DESC
       ) AS retention_rank
FROM cohort_counts
ORDER BY age_months, retention_rank, cohort_month;

-- ================= ONBOARDING AND PRODUCT USE ====================

-- Q05. Where is the largest first-week onboarding drop-off?
-- We need to know whether ANY message followed the first profile completion.
-- If the latest message was later than the first profile, at least one did.
-- The time conditions stay in ON so users with no events still count.
WITH first_week AS (
    SELECT u.user_id,
           MIN(CASE WHEN e.event_name = 'profile_completed' THEN e.event_at END) AS first_profile,
           MAX(CASE WHEN e.event_name = 'message_sent' THEN e.event_at END) AS last_message
    FROM users u
    LEFT JOIN app_events e
           ON u.user_id = e.user_id
          AND e.event_at >= u.signup_at
          AND e.event_at < DATE_ADD(u.signup_at, INTERVAL 7 DAY)
    WHERE DATE_ADD(u.signup_at, INTERVAL 7 DAY) <= '2026-11-01'
    GROUP BY u.user_id
),
totals AS (
    SELECT COUNT(*) AS signups,
           COUNT(first_profile) AS profiles,
           COUNT(CASE WHEN last_message > first_profile THEN 1 END) AS messaged
    FROM first_week
),
steps AS (
    SELECT 1 AS step_no, 'Signup' AS step_name, signups AS users, NULL AS previous_users
    FROM totals
    UNION ALL
    SELECT 2, 'Profile completed', profiles, signups FROM totals
    UNION ALL
    SELECT 3, 'First message', messaged, profiles FROM totals
)
-- Each step loses a share of the people who reached the previous step.
SELECT step_name,
       users,
       previous_users - users AS users_lost,
       ROUND(100.0 * (previous_users - users) / NULLIF(previous_users, 0), 2) AS dropoff_pct
FROM steps
ORDER BY step_no;


-- Q06. Which first-week features are associated with higher next-month retention?
-- Compare users from the same signup month. Keep the first seven days
-- separate from the month in which we check whether they returned.
WITH signups AS (
    SELECT user_id, signup_at,
           CAST(DATE_FORMAT(signup_at, '%Y-%m-01') AS DATE) AS cohort_month,
           DATE_ADD(signup_at, INTERVAL 7 DAY) AS week_end
    FROM users
),
features AS (
    SELECT 'feed_viewed' AS feature
    UNION ALL SELECT 'profile_completed'
    UNION ALL SELECT 'message_sent'
    UNION ALL SELECT 'group_visited'
    UNION ALL SELECT 'post_created'
),
early_use AS (
    -- DISTINCT keeps ten uses of a feature from counting as ten users.
    SELECT DISTINCT s.user_id, e.event_name
    FROM signups s
    JOIN v_meaningful_activity e ON e.user_id = s.user_id
    WHERE e.event_at >= s.signup_at AND e.event_at < s.week_end
)
-- Pair each signup with all five features to include people who skipped one.
SELECT s.cohort_month,
       f.feature,
       CASE WHEN e.user_id IS NULL THEN 'Did not use' ELSE 'Used' END AS feature_group,
       COUNT(*) AS users,
       COUNT(a.user_id) AS retained_users,
       ROUND(100.0 * COUNT(a.user_id) / COUNT(*), 2) AS retention_pct
FROM signups s
CROSS JOIN features f
LEFT JOIN early_use e ON e.user_id = s.user_id AND e.event_name = f.feature
LEFT JOIN v_active_months a
       ON a.user_id = s.user_id
      AND a.month_start = DATE_ADD(s.cohort_month, INTERVAL 1 MONTH)
WHERE s.cohort_month < '2026-10-01'
  AND s.week_end <= DATE_ADD(s.cohort_month, INTERVAL 1 MONTH)
GROUP BY s.cohort_month, f.feature, feature_group
ORDER BY s.cohort_month, f.feature, feature_group;


-- Q07. Which platforms and acquisition channels lose the most active users?
-- A lost user did not come back next month. UNION ALL stacks two breakdowns.
-- Each person appears in both, so read one segment_type at a time.
-- Subtract the return flag from 1 to get a loss flag.
WITH segments AS (
    SELECT user_id, 'Platform' AS segment_type, platform AS segment
    FROM users
    UNION ALL
    SELECT user_id, 'Acquisition channel', acquisition_channel
    FROM users
)
SELECT a.month_start, s.segment_type, s.segment,
       COUNT(*) AS active_users,
       SUM(1 - a.returned) AS users_lost,
       ROUND(100 * AVG(1 - a.returned), 2) AS loss_pct
FROM v_monthly_returns a
JOIN segments s ON s.user_id = a.user_id
GROUP BY a.month_start, s.segment_type, s.segment
ORDER BY a.month_start, s.segment_type, users_lost DESC;


-- Q08. Do active days and messages decline before users go inactive?
-- Step 1. Use each person's last action of the month as the reference point.
-- Require 21 full calendar dates of history and a measurable 30-day outcome.
WITH monthly_users AS (
    SELECT a.user_id,
           DATE_FORMAT(a.last_action, '%Y-%m-01') AS anchor_month,
           DATE_FORMAT(u.signup_at, '%Y-%m-01') AS cohort_month,
           DATE(a.last_action) AS last_day_used,
           CASE WHEN i.user_id IS NULL THEN 'Returned'
                ELSE 'Became inactive' END AS outcome
    FROM v_active_months a
    JOIN users u ON u.user_id = a.user_id
    LEFT JOIN v_inactive_periods i
           ON i.user_id = a.user_id AND i.last_at = a.last_action
    WHERE u.signup_at <= DATE_SUB(DATE(a.last_action), INTERVAL 20 DAY)
      AND DATE_ADD(a.last_action, INTERVAL 30 DAY) < '2026-11-01'
),
-- Step 2. Write the date ranges explicitly. For a last action on 21 May,
-- week 2 is May 1-7, week 1 is May 8-14 and week 0 is May 15-21.
week_ranges AS (
    SELECT 2 AS weeks_back, 20 AS start_days_ago, 14 AS end_days_ago
    UNION ALL SELECT 1, 13, 7
    UNION ALL SELECT 0,  6, 0
),
-- Step 3. Count days and messages separately for each user and week.
-- LEFT JOIN includes weeks with zero activity in the averages.
weekly_counts AS (
    SELECT m.user_id, m.anchor_month, m.cohort_month, m.outcome, w.weeks_back,
           COUNT(DISTINCT DATE(e.event_at)) AS active_days,
           COUNT(CASE WHEN e.event_name = 'message_sent' THEN 1 END) AS messages
    FROM monthly_users m
    CROSS JOIN week_ranges w
    LEFT JOIN v_meaningful_activity e
           ON e.user_id = m.user_id
          AND DATE(e.event_at) BETWEEN DATE_SUB(m.last_day_used, INTERVAL w.start_days_ago DAY)
                                   AND DATE_SUB(m.last_day_used, INTERVAL w.end_days_ago DAY)
    GROUP BY m.user_id, m.anchor_month, m.cohort_month, m.outcome, w.weeks_back
)
-- Step 4. Compare the two outcomes within the same month and signup cohort.
SELECT anchor_month, cohort_month, outcome, weeks_back,
       COUNT(*) AS users,
       ROUND(AVG(active_days), 2) AS avg_active_days,
       ROUND(AVG(messages), 2) AS avg_messages
FROM weekly_counts
GROUP BY anchor_month, cohort_month, outcome, weeks_back
ORDER BY anchor_month, cohort_month, outcome, weeks_back DESC;

-- ================== SUBSCRIPTIONS AND REVENUE ====================

-- Q09. What percentage of signups start paying within 30 days, by cohort and channel?
-- MIN finds the first paid start even when a person has several subscriptions.
-- To inspect this step, keep the WITH block through its closing parenthesis
-- and replace the main SELECT with SELECT * FROM first_paid LIMIT 10;
WITH first_paid AS (
    SELECT user_id, MIN(started_at) AS first_start
    FROM subscriptions
    GROUP BY user_id
)
SELECT CAST(DATE_FORMAT(u.signup_at, '%Y-%m-01') AS DATE) AS cohort_month,
       u.acquisition_channel,
       COUNT(*) AS eligible_signups,
       COUNT(p.user_id) AS converted_users,
       ROUND(100.0 * COUNT(p.user_id) / COUNT(*), 2) AS conversion_pct
FROM users u
LEFT JOIN first_paid p
       ON p.user_id = u.user_id
      AND p.first_start >= u.signup_at
      AND p.first_start < DATE_ADD(u.signup_at, INTERVAL 30 DAY)
WHERE DATE_ADD(u.signup_at, INTERVAL 30 DAY) <= '2026-11-01'
GROUP BY cohort_month, u.acquisition_channel
ORDER BY cohort_month, conversion_pct DESC;


-- Q10. Which plans and billing intervals have the highest monthly paid churn?
-- There are signups in every reporting month, so we can list months from users.
-- Compare paid access at the start with access just before the next month.
-- Use the date access ended, even if cancellation was requested earlier.
WITH months AS (
    SELECT DISTINCT CAST(DATE_FORMAT(signup_at, '%Y-%m-01') AS DATE) AS month_start
    FROM users
),
opening_users AS (
    SELECT DISTINCT m.month_start, s.user_id, s.plan, s.billing_interval
    FROM months m
    JOIN subscriptions s ON s.started_at <= m.month_start
    WHERE s.access_ended_at IS NULL OR s.access_ended_at > m.month_start
),
closing_users AS (
    -- Any paid plan counts at the end. Switching plans alone is not churn.
    SELECT DISTINCT m.month_start, s.user_id
    FROM months m
    JOIN subscriptions s ON s.started_at < DATE_ADD(m.month_start, INTERVAL 1 MONTH)
    WHERE s.access_ended_at IS NULL
       OR s.access_ended_at >= DATE_ADD(m.month_start, INTERVAL 1 MONTH)
)
SELECT o.month_start, o.plan, o.billing_interval,
       COUNT(*) AS opening_subscribers,
       COUNT(*) - COUNT(c.user_id) AS churned_subscribers,
       ROUND(100.0 * (COUNT(*) - COUNT(c.user_id)) / COUNT(*), 2) AS paid_churn_pct
FROM opening_users o
LEFT JOIN closing_users c ON c.user_id = o.user_id AND c.month_start = o.month_start
GROUP BY o.month_start, o.plan, o.billing_interval
ORDER BY o.month_start, paid_churn_pct DESC;


-- Q11. Why does paid access end, and what share of losses has each reason?
-- Count ended subscriptions here. One person may have more than one.
WITH losses AS (
    SELECT DATE_FORMAT(access_ended_at, '%Y-%m-01') AS loss_month,
           CASE WHEN end_reason IS NULL OR end_reason = '' THEN 'unknown'
                ELSE end_reason END AS reason,
           COUNT(*) AS ended_subscriptions
    FROM subscriptions
    WHERE access_ended_at IS NOT NULL
    GROUP BY loss_month, reason
)
-- The window total keeps each reason visible while adding up the month.
SELECT loss_month, reason, ended_subscriptions,
       ROUND(100.0 * ended_subscriptions /
             SUM(ended_subscriptions) OVER (PARTITION BY loss_month), 2) AS share_of_losses_pct
FROM losses
ORDER BY loss_month, ended_subscriptions DESC;


-- Q12. How often do retries recover an initially failed invoice, and how much INR?
-- Allow time for the scheduled day-three retry. Group by the first attempt's
-- month, even if the payment succeeded the following month.
WITH failed_invoices AS (
    SELECT invoice_id, DATE_FORMAT(attempted_at, '%Y-%m-01') AS first_attempt_month
    FROM payment_attempts
    WHERE attempt_number = 1
      AND status = 'failed'
      AND DATE_ADD(attempted_at, INTERVAL 3 DAY) < '2026-11-01'
),
successful_retries AS (
    -- Rank successful retries only. The first one supplies the recovered amount.
    SELECT invoice_id, amount,
           ROW_NUMBER() OVER (PARTITION BY invoice_id ORDER BY attempt_number) AS retry_order
    FROM payment_attempts
    WHERE attempt_number > 1 AND status = 'succeeded'
)
SELECT f.first_attempt_month,
       COUNT(*) AS initially_failed,
       COUNT(r.invoice_id) AS recovered_invoices,
       ROUND(100.0 * COUNT(r.invoice_id) / COUNT(*), 2) AS recovery_pct,
       COALESCE(SUM(r.amount), 0) AS recovered_inr
FROM failed_invoices f
LEFT JOIN successful_retries r ON f.invoice_id = r.invoice_id AND r.retry_order = 1
GROUP BY f.first_attempt_month
ORDER BY f.first_attempt_month;


-- Q13. How much monthly recurring revenue is lost when subscriptions end?
-- Divide annual prices by 12 to put both plans on a monthly basis.
-- Add first, then round the total. This is gross MRR lost, before new sales.
SELECT DATE_FORMAT(access_ended_at, '%Y-%m-01') AS loss_month,
       plan,
       COUNT(*) AS ended_subscriptions,
       ROUND(SUM(CASE
           WHEN billing_interval = 'annual' THEN recurring_price / 12.0
           WHEN billing_interval = 'monthly' THEN recurring_price
       END), 2) AS lost_mrr_inr
FROM subscriptions
WHERE access_ended_at IS NOT NULL
GROUP BY loss_month, plan
ORDER BY loss_month, lost_mrr_inr DESC;


-- ======================== NOTIFICATIONS ==========================

-- Q14. After 30 days of inactivity, how often does a user return within seven
-- days of the first notification delivered during that inactivity period?
-- Count periods here. The same person can be eligible more than once.
WITH first_notice AS (
    SELECT i.user_id, i.last_at, i.next_at,
           MIN(n.event_at) AS notice_at
    FROM v_inactive_periods i
    JOIN app_events n ON n.user_id = i.user_id
    WHERE n.event_name = 'notification_delivered'
      AND n.event_at >= i.inactive_at
      AND (i.next_at IS NULL OR n.event_at < i.next_at)
    GROUP BY i.user_id, i.last_at, i.next_at
),
follow_up AS (
    SELECT DATE_FORMAT(notice_at, '%Y-%m-01') AS notice_month,
           CASE WHEN next_at < DATE_ADD(notice_at, INTERVAL 7 DAY)
                THEN 1 ELSE 0 END AS returned
    FROM first_notice
    WHERE DATE_ADD(notice_at, INTERVAL 7 DAY) <= '2026-11-01'
)
SELECT notice_month,
       COUNT(*) AS eligible_periods,
       SUM(returned) AS periods_with_return,
       ROUND(100.0 * SUM(returned) / COUNT(*), 2) AS return_pct
FROM follow_up
GROUP BY notice_month
ORDER BY notice_month;


-- Q15. How does next-month retention differ after zero, one, or two or more deliveries?
-- Start from active users. A missing delivery row means zero notifications.
-- A difference in return rates alone cannot show that notifications caused it.
WITH notices AS (
    SELECT user_id,
           DATE_FORMAT(event_at, '%Y-%m-01') AS month_start,
           COUNT(*) AS deliveries
    FROM app_events
    WHERE event_name = 'notification_delivered'
    GROUP BY user_id, month_start
)
SELECT a.month_start,
       CASE WHEN n.deliveries IS NULL THEN '0'
            WHEN n.deliveries = 1 THEN '1'
            ELSE '2+' END AS delivery_group,
       COUNT(*) AS active_users,
       SUM(a.returned) AS retained_users,
       ROUND(100 * AVG(a.returned), 2) AS retention_pct
FROM v_monthly_returns a
LEFT JOIN notices n ON n.user_id = a.user_id AND n.month_start = a.month_start
GROUP BY a.month_start, delivery_group
ORDER BY a.month_start, delivery_group;

