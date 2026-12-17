-- MediSlot D3: the 8 questions
-- Run this file after ../d2/04_schema.sql and 02_seed.sql, as the owner (or as the role in "Who asks").
-- The definitions of the questions are in ../d1/02_question_definitions.md.
-- Each question has 2 queries:
--   Qn       the answer
--   Qn-check a second query that calculates the same result in a different way.
--            Each check returns one row with ok = true.
-- The parameters are at the start of each query (in a CTE with the name "p").
-- All days, months, weekdays and hours use Bangkok time.
-- The results of one run are in 04_query_results.md (full output: 05_query_results.txt).

SET search_path TO medislot, public;

-- =====================================================================
-- Q1. Free slots for a doctor on a day
-- Who asks: patient app, reception (through the function free_slots()).
-- Parameters: doctor 7, the day after tomorrow (Bangkok), consultation.
-- =====================================================================
SELECT to_char(slot_start AT TIME ZONE 'Asia/Bangkok', 'YYYY-MM-DD HH24:MI') AS slot_start_bangkok,
       to_char(slot_end   AT TIME ZONE 'Asia/Bangkok', 'HH24:MI')            AS slot_end_bangkok,
       clinic
FROM free_slots(7, (now() AT TIME ZONE 'Asia/Bangkok')::date + 2, 'consultation')
ORDER BY slot_start;

-- Q1-check: calculate the free slots again without the function and without the range operator (&&).
-- Two ranges overlap when a.start < b.end AND a.end > b.start.
-- The two sets must be the same (0 rows in each EXCEPT).
WITH p AS (SELECT 7 AS doctor_id, (now() AT TIME ZONE 'Asia/Bangkok')::date + 2 AS day, 15 AS dur),
grid AS (
  SELECT g AS slot_start, g + make_interval(mins => p.dur) AS slot_end
  FROM p
  JOIN shifts s ON s.doctor_id = p.doctor_id
               AND (s.starts_at AT TIME ZONE 'Asia/Bangkok')::date = p.day
  CROSS JOIN LATERAL generate_series(s.starts_at, s.ends_at - make_interval(mins => p.dur), interval '15 minutes') AS g),
check_set AS (
  SELECT slot_start FROM grid, p
  WHERE slot_start > now()
    AND NOT EXISTS (SELECT 1 FROM appointments a
                    WHERE a.doctor_id = p.doctor_id
                      AND a.status IN ('booked', 'completed', 'no_show')
                      AND a.starts_at < grid.slot_end
                      AND a.ends_at   > grid.slot_start)),
fn_set AS (
  SELECT slot_start FROM free_slots(7, (now() AT TIME ZONE 'Asia/Bangkok')::date + 2, 'consultation'))
SELECT (SELECT count(*) FROM fn_set)                                         AS function_slots,
       (SELECT count(*) FROM check_set)                                      AS check_slots,
       (SELECT count(*) FROM (SELECT * FROM fn_set EXCEPT SELECT * FROM check_set) x) AS only_in_function,
       (SELECT count(*) FROM (SELECT * FROM check_set EXCEPT SELECT * FROM fn_set) x) AS only_in_check,
       (SELECT count(*) FROM (SELECT * FROM fn_set EXCEPT SELECT * FROM check_set) x) = 0
   AND (SELECT count(*) FROM (SELECT * FROM check_set EXCEPT SELECT * FROM fn_set) x) = 0 AS ok;

-- =====================================================================
-- Q2. A patient's future and past visits
-- Who asks: patient app (own rows only), reception, doctor.
-- Parameter: patient 4208.
-- =====================================================================
WITH p AS (SELECT 4208 AS patient_id)
SELECT CASE WHEN a.status = 'booked' AND a.starts_at > now() THEN 'future' ELSE 'past' END AS list,
       to_char(a.starts_at AT TIME ZONE 'Asia/Bangkok', 'YYYY-MM-DD HH24:MI')                AS start_bangkok,
       c.name        AS clinic,
       d.full_name   AS doctor,
       t.type_code   AS type,
       a.status,
       a.price_thb
FROM p
JOIN appointments a      ON a.patient_id = p.patient_id
JOIN shifts s            ON s.shift_id = a.shift_id
JOIN clinics c           ON c.clinic_id = s.clinic_id
JOIN doctors d           ON d.doctor_id = a.doctor_id
JOIN appointment_types t ON t.appointment_type_id = a.appointment_type_id
WHERE (a.status = 'booked' AND a.starts_at > now())     -- future list
   OR a.starts_at <= now()                               -- past list
ORDER BY (a.status = 'booked' AND a.starts_at > now()) DESC,   -- 'future' first, then 'past'
         CASE WHEN a.starts_at > now() THEN a.starts_at END ASC,     -- future: nearest first
         a.starts_at DESC;                                           -- past: newest first

-- Q2-check: all appointments of the patient = future + past + cancelled future appointments.
-- (A cancelled future appointment is in neither list. D1 says this.)
WITH p AS (SELECT 4208 AS patient_id),
x AS (
  SELECT count(*)                                                          AS all_rows,
         count(*) FILTER (WHERE status = 'booked' AND starts_at > now())   AS future,
         count(*) FILTER (WHERE starts_at <= now())                        AS past,
         count(*) FILTER (WHERE status = 'cancelled' AND starts_at > now()) AS cancelled_future
  FROM appointments a, p WHERE a.patient_id = p.patient_id)
SELECT *, all_rows = future + past + cancelled_future AS ok FROM x;

-- =====================================================================
-- Q3. No-show rate for each doctor and month
-- Who asks: manager / analyst.
-- Rate = no_show / (completed + no_show). Cancelled and booked rows do not count.
-- =====================================================================
SELECT d.full_name                                                       AS doctor,
       to_char(date_trunc('month', a.starts_at AT TIME ZONE 'Asia/Bangkok'), 'YYYY-MM') AS month_bangkok,
       count(*) FILTER (WHERE a.status = 'completed')                    AS completed,
       count(*) FILTER (WHERE a.status = 'no_show')                      AS no_shows,
       round(100.0 * count(*) FILTER (WHERE a.status = 'no_show')
             / count(*), 1)                                              AS no_show_rate_pct
FROM appointments a
JOIN doctors d ON d.doctor_id = a.doctor_id
WHERE a.status IN ('completed', 'no_show')
GROUP BY d.doctor_id, d.full_name, date_trunc('month', a.starts_at AT TIME ZONE 'Asia/Bangkok')
ORDER BY month_bangkok DESC, no_show_rate_pct DESC, doctor;

-- Q3-check: the sum of all doctor-months must equal a direct count of all rows.
-- Also: one example doctor-month calculated with a correlated subquery.
WITH q3 AS (
  SELECT a.doctor_id, date_trunc('month', a.starts_at AT TIME ZONE 'Asia/Bangkok') AS m,
         count(*) FILTER (WHERE a.status = 'completed') AS completed,
         count(*) FILTER (WHERE a.status = 'no_show')   AS no_shows
  FROM appointments a WHERE a.status IN ('completed', 'no_show')
  GROUP BY 1, 2),
direct AS (
  SELECT count(*) FILTER (WHERE status = 'completed') AS completed,
         count(*) FILTER (WHERE status = 'no_show')   AS no_shows
  FROM appointments),
example AS (                  -- doctor 7, last full month
  SELECT q3.no_shows AS q3_no_shows,
         (SELECT count(*) FROM appointments a
          WHERE a.doctor_id = 7 AND a.status = 'no_show'
            AND a.starts_at >= (q3.m AT TIME ZONE 'Asia/Bangkok')
            AND a.starts_at <  ((q3.m + interval '1 month') AT TIME ZONE 'Asia/Bangkok')) AS direct_no_shows
  FROM q3
  WHERE q3.doctor_id = 7
    AND q3.m = date_trunc('month', now() AT TIME ZONE 'Asia/Bangkok') - interval '1 month')
SELECT (SELECT sum(completed) FROM q3) AS q3_completed, direct.completed,
       (SELECT sum(no_shows)  FROM q3) AS q3_no_shows,  direct.no_shows,
       example.q3_no_shows AS example_q3, example.direct_no_shows AS example_direct,
       (SELECT sum(completed) FROM q3) = direct.completed
   AND (SELECT sum(no_shows)  FROM q3) = direct.no_shows
   AND example.q3_no_shows = example.direct_no_shows AS ok
FROM direct, example;

-- =====================================================================
-- Q4. Busiest clinic hours
-- Who asks: manager / analyst.
-- Period: the last 12 full weeks (Monday to Sunday, Bangkok). Active appointments only.
-- The result shows the 3 busiest weekday-hours of each clinic.
-- =====================================================================
WITH p AS (
  SELECT (date_trunc('week', now() AT TIME ZONE 'Asia/Bangkok') - interval '12 weeks') AT TIME ZONE 'Asia/Bangkok' AS from_ts,
         date_trunc('week', now() AT TIME ZONE 'Asia/Bangkok') AT TIME ZONE 'Asia/Bangkok'                         AS to_ts),
cells AS (
  SELECT c.name                                                      AS clinic,
         extract(isodow FROM a.starts_at AT TIME ZONE 'Asia/Bangkok')::int AS dow,
         to_char(a.starts_at AT TIME ZONE 'Asia/Bangkok', 'Dy')      AS weekday,
         extract(hour   FROM a.starts_at AT TIME ZONE 'Asia/Bangkok')::int AS hour,
         count(*)                                                    AS appointments
  FROM p
  JOIN appointments a ON a.starts_at >= p.from_ts AND a.starts_at < p.to_ts
  JOIN shifts s       ON s.shift_id = a.shift_id
  JOIN clinics c      ON c.clinic_id = s.clinic_id
  WHERE a.status <> 'cancelled'
  GROUP BY 1, 2, 3, 4)
SELECT clinic, weekday, lpad(hour::text, 2, '0') || ':00' AS hour_bangkok, appointments,
       round(appointments / 12.0, 1) AS avg_per_week, rnk AS rank_in_clinic
FROM (SELECT cells.*, rank() OVER (PARTITION BY clinic ORDER BY appointments DESC) AS rnk FROM cells) r
WHERE rnk <= 3
ORDER BY clinic, rnk, dow, hour;

-- Q4-check: the sum of all cells (not only the top 3) must equal a direct count in the period.
WITH p AS (
  SELECT (date_trunc('week', now() AT TIME ZONE 'Asia/Bangkok') - interval '12 weeks') AT TIME ZONE 'Asia/Bangkok' AS from_ts,
         date_trunc('week', now() AT TIME ZONE 'Asia/Bangkok') AT TIME ZONE 'Asia/Bangkok'                         AS to_ts),
cells AS (
  SELECT s.clinic_id,
         extract(isodow FROM a.starts_at AT TIME ZONE 'Asia/Bangkok') AS dow,
         extract(hour   FROM a.starts_at AT TIME ZONE 'Asia/Bangkok') AS hour,
         count(*) AS n
  FROM p JOIN appointments a ON a.starts_at >= p.from_ts AND a.starts_at < p.to_ts
  JOIN shifts s ON s.shift_id = a.shift_id
  WHERE a.status <> 'cancelled' GROUP BY 1, 2, 3),
direct AS (
  SELECT count(*) AS n FROM appointments a, p
  WHERE a.starts_at >= p.from_ts AND a.starts_at < p.to_ts
    AND a.status IN ('booked', 'completed', 'no_show'))
SELECT (SELECT sum(n) FROM cells) AS sum_of_cells, direct.n AS direct_count,
       (SELECT sum(n) FROM cells) = direct.n AS ok
FROM direct;

-- =====================================================================
-- Q5. Revenue for each clinic in THB
-- Who asks: manager / analyst.
-- Month = Bangkok month of the payment row. Net = paid - refunded. Failed rows do not count.
-- =====================================================================
SELECT c.name                                                                AS clinic,
       to_char(date_trunc('month', pm.paid_at AT TIME ZONE 'Asia/Bangkok'), 'YYYY-MM') AS month_bangkok,
       sum(pm.amount_thb) FILTER (WHERE pm.status = 'paid')                  AS paid_thb,
       coalesce(sum(pm.amount_thb) FILTER (WHERE pm.status = 'refunded'), 0) AS refunded_thb,
       sum(CASE pm.status WHEN 'paid' THEN pm.amount_thb ELSE -pm.amount_thb END) AS net_revenue_thb
FROM payments pm
JOIN appointments a ON a.appointment_id = pm.appointment_id
JOIN shifts s       ON s.shift_id = a.shift_id
JOIN clinics c      ON c.clinic_id = s.clinic_id
WHERE pm.status IN ('paid', 'refunded')
GROUP BY c.name, date_trunc('month', pm.paid_at AT TIME ZONE 'Asia/Bangkok')
ORDER BY month_bangkok DESC, clinic;

-- Q5-check: (1) the sum of all clinic-months = all paid - all refunded, from payments only (no joins).
-- (2) The same total from the other side: paid visits x the price frozen in appointments, minus refunds.
-- (3) The number of payment rows that are in a different month in UTC (the reason for Bangkok months).
WITH q5 AS (
  SELECT sum(CASE pm.status WHEN 'paid' THEN pm.amount_thb ELSE -pm.amount_thb END) AS net
  FROM payments pm
  JOIN appointments a ON a.appointment_id = pm.appointment_id
  JOIN shifts s       ON s.shift_id = a.shift_id
  WHERE pm.status IN ('paid', 'refunded')),
direct AS (
  SELECT sum(amount_thb) FILTER (WHERE status = 'paid')
       - coalesce(sum(amount_thb) FILTER (WHERE status = 'refunded'), 0) AS net
  FROM payments),
by_price AS (
  SELECT (SELECT sum(a.price_thb) FROM appointments a
          WHERE EXISTS (SELECT 1 FROM payments p WHERE p.appointment_id = a.appointment_id AND p.status = 'paid'))
       - (SELECT coalesce(sum(a.price_thb), 0) FROM appointments a
          WHERE EXISTS (SELECT 1 FROM payments p WHERE p.appointment_id = a.appointment_id AND p.status = 'refunded')) AS net)
SELECT q5.net AS q5_total, direct.net AS direct_total, by_price.net AS by_price_total,
       (SELECT count(*) FROM payments
        WHERE date_trunc('month', paid_at AT TIME ZONE 'Asia/Bangkok')
           <> date_trunc('month', paid_at AT TIME ZONE 'UTC')) AS rows_in_other_utc_month,
       q5.net = direct.net AND direct.net = by_price.net AS ok
FROM q5, direct, by_price;

-- =====================================================================
-- Q6. Doctors with the most cancelled appointments
-- Who asks: manager / analyst.
-- Period: appointments that start in the last 12 months. Top 10 by real cancellations.
-- Real cancellation = cancelled without a replacement. A reschedule is in its own column.
-- =====================================================================
WITH p AS (SELECT now() - interval '12 months' AS from_ts, now() AS to_ts)
SELECT d.full_name AS doctor,
       count(*) FILTER (WHERE a.status = 'cancelled' AND a.rescheduled_to_id IS NULL)                                      AS real_cancellations,
       count(*) FILTER (WHERE a.status = 'cancelled' AND a.rescheduled_to_id IS NULL AND a.cancel_reason = 'patient_request')    AS by_patient,
       count(*) FILTER (WHERE a.status = 'cancelled' AND a.rescheduled_to_id IS NULL AND a.cancel_reason = 'doctor_unavailable') AS by_doctor,
       count(*) FILTER (WHERE a.status = 'cancelled' AND a.rescheduled_to_id IS NULL AND a.cancel_reason = 'other')              AS other,
       count(*) FILTER (WHERE a.status = 'cancelled' AND a.rescheduled_to_id IS NOT NULL)                                  AS reschedules,
       count(*) FILTER (WHERE a.status = 'cancelled')                                                                       AS all_cancelled,
       count(*)                                                                                                             AS all_appointments,
       round(100.0 * count(*) FILTER (WHERE a.status = 'cancelled') / count(*), 1)                                          AS cancelled_pct
FROM p
JOIN appointments a ON a.starts_at >= p.from_ts AND a.starts_at < p.to_ts
JOIN doctors d      ON d.doctor_id = a.doctor_id
GROUP BY d.doctor_id, d.full_name
ORDER BY real_cancellations DESC, all_cancelled DESC, doctor
LIMIT 10;

-- Q6-check: for all doctors, real + reschedules = all cancelled, and the 3 reasons add up to real.
-- The totals must equal a direct count without GROUP BY.
WITH p AS (SELECT now() - interval '12 months' AS from_ts, now() AS to_ts),
per_doctor AS (
  SELECT a.doctor_id,
         count(*) FILTER (WHERE a.status = 'cancelled' AND a.rescheduled_to_id IS NULL)     AS real_c,
         count(*) FILTER (WHERE a.status = 'cancelled' AND a.rescheduled_to_id IS NOT NULL) AS resched,
         count(*) FILTER (WHERE a.status = 'cancelled')                                      AS all_c,
         count(*) FILTER (WHERE a.status = 'cancelled' AND a.rescheduled_to_id IS NULL
                           AND a.cancel_reason IN ('patient_request', 'doctor_unavailable', 'other')) AS by_reasons
  FROM p JOIN appointments a ON a.starts_at >= p.from_ts AND a.starts_at < p.to_ts
  GROUP BY a.doctor_id),
direct AS (
  SELECT count(*) AS n FROM appointments a, p
  WHERE a.starts_at >= p.from_ts AND a.starts_at < p.to_ts AND a.cancelled_at IS NOT NULL)
SELECT (SELECT sum(all_c) FROM per_doctor) AS sum_all_cancelled, direct.n AS direct_cancelled,
       bool_and(pd.real_c + pd.resched = pd.all_c AND pd.by_reasons = pd.real_c) AS rows_add_up,
       bool_and(pd.real_c + pd.resched = pd.all_c AND pd.by_reasons = pd.real_c)
         AND (SELECT sum(all_c) FROM per_doctor) = direct.n AS ok
FROM per_doctor pd, direct
GROUP BY direct.n;

-- =====================================================================
-- Q7. Patients with no visit in the last 12 months
-- Who asks: reception (needs names and phones). The analyst can only count them.
-- Registered more than 12 months ago, and no completed visit that started in the last 12 months.
-- =====================================================================
WITH last_visit AS (
  SELECT patient_id, max(starts_at) AS last_visit_at
  FROM appointments WHERE status = 'completed' AND starts_at <= now()
  GROUP BY patient_id)
SELECT pt.patient_id,
       pt.full_name,
       pt.phone,
       (pt.registered_at AT TIME ZONE 'Asia/Bangkok')::date                 AS registered_on,
       (lv.last_visit_at AT TIME ZONE 'Asia/Bangkok')::date                 AS last_visit_on,     -- empty = no visit
       (now() AT TIME ZONE 'Asia/Bangkok')::date
         - (lv.last_visit_at AT TIME ZONE 'Asia/Bangkok')::date             AS days_since_visit
FROM patients pt
LEFT JOIN last_visit lv ON lv.patient_id = pt.patient_id
WHERE pt.registered_at < now() - interval '12 months'
  AND (lv.last_visit_at IS NULL OR lv.last_visit_at < now() - interval '12 months')
ORDER BY lv.last_visit_at NULLS FIRST, pt.patient_id;

-- Q7-check: the same set with NOT EXISTS (a different method). The two sets must be the same.
-- Also: the analyst version (count only) gives the same number.
WITH q7 AS (
  SELECT pt.patient_id
  FROM patients pt
  LEFT JOIN (SELECT patient_id, max(starts_at) AS last_visit_at FROM appointments
             WHERE status = 'completed' AND starts_at <= now() GROUP BY patient_id) lv
         ON lv.patient_id = pt.patient_id
  WHERE pt.registered_at < now() - interval '12 months'
    AND (lv.last_visit_at IS NULL OR lv.last_visit_at < now() - interval '12 months')),
alt AS (
  SELECT pt.patient_id FROM patients pt
  WHERE pt.registered_at < now() - interval '12 months'
    AND NOT EXISTS (SELECT 1 FROM appointments a
                    WHERE a.patient_id = pt.patient_id AND a.status = 'completed'
                      AND a.starts_at >= now() - interval '12 months'))
SELECT (SELECT count(*) FROM q7)  AS q7_patients,
       (SELECT count(*) FROM alt) AS not_exists_patients,
       (SELECT count(*) FROM (SELECT * FROM q7 EXCEPT SELECT * FROM alt) x) AS only_in_q7,
       (SELECT count(*) FROM (SELECT * FROM alt EXCEPT SELECT * FROM q7) x) AS only_in_alt,
       (SELECT count(*) FROM q7 WHERE patient_id NOT IN (SELECT patient_id FROM appointments)) AS never_booked,
       (SELECT count(*) FROM (SELECT * FROM q7 EXCEPT SELECT * FROM alt) x) = 0
   AND (SELECT count(*) FROM (SELECT * FROM alt EXCEPT SELECT * FROM q7) x) = 0 AS ok;

-- =====================================================================
-- Q8. Average waiting time between booking and visit
-- Who asks: manager / analyst.
-- Visits only (status completed). Wait = starts_at - booked_at. In total and for each type.
-- Walk-in = booked less than 30 minutes before the start.
-- =====================================================================
SELECT coalesce(t.type_code, 'ALL TYPES')                                          AS type,
       count(*)                                                                    AS visits,
       round((avg(extract(epoch FROM a.starts_at - a.booked_at)) / 86400)::numeric, 2) AS avg_wait_days,
       round((percentile_cont(0.5) WITHIN GROUP (ORDER BY extract(epoch FROM a.starts_at - a.booked_at)) / 86400)::numeric, 2) AS median_wait_days,
       round(100.0 * count(*) FILTER (WHERE a.starts_at - a.booked_at < interval '30 minutes') / count(*), 1) AS walk_in_pct
FROM appointments a
JOIN appointment_types t ON t.appointment_type_id = a.appointment_type_id
WHERE a.status = 'completed'
GROUP BY ROLLUP (t.type_code)
ORDER BY t.type_code NULLS LAST;

-- Q8-check: the overall average again, as (sum of all waits) / (number of visits), and as the
-- weighted average of the 3 type averages. All 3 numbers must be the same (to 0.0001 days).
WITH per_type AS (
  SELECT appointment_type_id, count(*) AS n, avg(extract(epoch FROM starts_at - booked_at)) AS avg_s
  FROM appointments WHERE status = 'completed' GROUP BY 1),
x AS (
  SELECT (SELECT avg(extract(epoch FROM starts_at - booked_at)) FROM appointments WHERE status = 'completed') / 86400 AS q8_avg_days,
         (SELECT sum(extract(epoch FROM starts_at - booked_at)) / count(*) FROM appointments WHERE status = 'completed') / 86400 AS sum_div_count_days,
         (SELECT sum(n * avg_s) / sum(n) FROM per_type) / 86400 AS weighted_days)
SELECT round(q8_avg_days::numeric, 4) AS q8_avg_days, round(sum_div_count_days::numeric, 4) AS sum_div_count_days,
       round(weighted_days::numeric, 4) AS weighted_days,
       abs(q8_avg_days - sum_div_count_days) < 0.0001 AND abs(q8_avg_days - weighted_days) < 0.0001 AS ok
FROM x;
