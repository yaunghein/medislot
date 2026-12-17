-- =====================================================================
-- MediSlot seed data (D3)
--
-- Run this file AFTER ../d2/04_schema.sql, as the owner of the medislot schema
-- (postgres on a local server or on Supabase). It takes about 2 minutes.
-- It is ONE transaction. If a step fails, the database keeps no data from this file.
-- It empties the tables first, so you can run it again at any time.
--
-- WHAT IT MAKES
--   6 clinics, 31 doctors (each doctor has a database role), 9,000 patients,
--   ~18 months of shifts in the past + 30 days in the future, ~180,000 appointments,
--   payments for completed visits, medical notes with edit history.
--
-- THE DATES DEPEND ON TODAY
--   The data starts 18 months before the day of the run (Bangkok time) and
--   ends 30 days after it. The status trigger lets an appointment become
--   completed / no_show only after its start, so "today" must be the real today.
--   The random values use setseed(). Two runs on the same day give the same data.
--
-- HOW THE FILE MAKES THE DATA (it obeys all rules of the schema)
--   1. It plans the appointments in a temporary table. It moves through each
--      shift in 15-minute steps, so the appointments of one doctor do not overlap.
--   2. It selects patients who are registered before the booking. It removes
--      appointments of one patient that overlap.
--   3. It inserts all rows as 'booked' (the trigger requires this). Then UPDATEs
--      change them to cancelled / completed / no_show. So all triggers and
--      constraints check the real data. Cancelled rows go in first, so a slot
--      that another patient took after a cancellation does not cause a conflict.
--   4. Reschedules are real links: the old appointment is cancelled with its cause,
--      and rescheduled_to_id goes to a newer appointment of the same patient.
--
-- SCENARIOS (the checks at the end show the number of each one)
--   Q1 free slots   : future shifts are only partly booked (more full when the day
--                     is near). Cancelled slots are free again.
--   Q2 visits       : future booked visits, past visits of all statuses
--   Q3 no-show rate : different for each clinic, doctor, lead time and type. One
--                     doctor joined 8 months ago, one left 2.5 months ago, one
--                     starts next week (no history yet)
--   Q4 busy hours   : Monday is the busiest day. The hour weights put the peak at
--                     08:00-09:00 and 17:00-19:00. But at busy_knob = 2.6 the doctors
--                     are nearly full on weekdays, so the busiest hours in the data are
--                     when 2 shifts overlap (12:00-16:00)
--   Q5 revenue      : list prices went up ~11 months ago. Older bookings keep the
--                     old price. Failed card attempts. Refunds (some in a later
--                     month). Insurance pays at night (01:00-03:00 Bangkok = the
--                     previous day in UTC, so UTC months are wrong). Some completed
--                     visits are not paid yet
--   Q6 cancellations: patient / doctor (sick days) / other. Reschedules, chains of
--                     reschedules A -> B -> C. Cancelled slots that another patient booked
--   Q7 inactive     : patients who never booked (old and new), patients who
--                     stopped their visits >12 months ago, patients who have only
--                     no-shows / cancellations in the last 12 months
--   Q8 waiting time : walk-ins (~0 wait), same day, days before, procedures
--                     planned weeks before
--   Security        : notes from many doctors for the same patients, head doctors
--                     who work at other clinics, edited notes with history,
--                     notes on no-shows, children with the phone of a parent,
--                     foreign patients, emails in mixed case
-- =====================================================================

SET search_path TO medislot, public;

BEGIN;

SELECT setseed(0.2026);

-- start with empty tables (appointment_types keeps the rows from the schema file)
TRUNCATE payments, medical_note_versions, medical_notes, appointments,
         shifts, clinics, patients, doctors RESTART IDENTITY;


-- =====================================================================
-- 0. Settings: one row. The steps below use it.
-- =====================================================================
CREATE TEMP TABLE seed_params ON COMMIT DROP AS
SELECT now()                                                     AS t_now,
       (now() AT TIME ZONE 'Asia/Bangkok')::date                 AS today,
       ((now() AT TIME ZONE 'Asia/Bangkok')::date - interval '18 months')::date AS first_day,
       (now() AT TIME ZONE 'Asia/Bangkok')::date + 30            AS last_day,
       -- list prices went up on the first day of the month, ~11 months ago
       (date_trunc('month', (now() AT TIME ZONE 'Asia/Bangkok')::date - interval '11 months')::date
          + time '00:00') AT TIME ZONE 'Asia/Bangkok'            AS price_change_at,
       2.6::float8                                               AS busy_knob;   -- ~400 appointments each weekday (D1)

-- old list prices, valid before price_change_at (the prices of today are in appointment_types)
CREATE TEMP TABLE old_prices ON COMMIT DROP AS
SELECT * FROM (VALUES ('consultation', 700.00), ('checkup', 1300.00), ('procedure', 4000.00))
  AS v(type_code, old_price_thb);


-- =====================================================================
-- 1. Doctors (31) and clinics (6)
-- =====================================================================
INSERT INTO doctors (doctor_id, full_name, specialty, license_no, db_user) VALUES
  ( 1, 'Dr Somchai Rattanakul',    'General practice', 'TMC-18342', 'dr_somchai_r'),
  ( 2, 'Dr Siriporn Chaiyaporn',   'General practice', 'TMC-21907', 'dr_siriporn_c'),
  ( 3, 'Dr Anan Wongsawat',        'General practice', 'TMC-16455', 'dr_anan_w'),
  ( 4, 'Dr Kanokwan Srisuk',       'General practice', 'TMC-24118', 'dr_kanokwan_s'),
  ( 5, 'Dr Prasert Boonmee',       'General practice', 'TMC-15230', 'dr_prasert_b'),
  ( 6, 'Dr Nattaya Phromma',       'General practice', 'TMC-26871', 'dr_nattaya_p'),
  ( 7, 'Dr Wichai Thongdee',       'General practice', 'TMC-29013', 'dr_wichai_t'),
  ( 8, 'Dr Pimchanok Saelee',      'General practice', 'TMC-38724', 'dr_pimchanok_s'),
  ( 9, 'Dr James Whitfield',       'General practice', 'TMC-33506', 'dr_james_w'),
  (10, 'Dr Chalermchai Inthanon',  'General practice', 'TMC-27648', 'dr_chalermchai_i'),
  (11, 'Dr Duangjai Kaewmanee',    'General practice', 'TMC-31182', 'dr_duangjai_k'),
  (12, 'Dr Thanawat Suksawat',     'General practice', 'TMC-35590', 'dr_thanawat_s'),
  (13, 'Dr Ratchanee Panyadee',    'General practice', 'TMC-30277', 'dr_ratchanee_p'),
  (14, 'Dr Kittipong Jaroensuk',   'General practice', 'TMC-36841', 'dr_kittipong_j'),
  (15, 'Dr Supaporn Meesuk',       'General practice', 'TMC-22963', 'dr_supaporn_m'),
  (16, 'Dr Narongrit Chanthavong', 'General practice', 'TMC-28419', 'dr_narongrit_c'),
  (17, 'Dr Wanida Sombat',         'General practice', 'TMC-39152', 'dr_wanida_s'),
  (18, 'Dr Ekkachai Prasertsri',   'General practice', 'TMC-32706', 'dr_ekkachai_p'),
  (19, 'Dr Orawan Thammasat',      'General practice', 'TMC-25384', 'dr_orawan_t'),
  (20, 'Dr Teerapat Limsakul',     'General practice', 'TMC-37065', 'dr_teerapat_l'),
  (21, 'Dr Jiraporn Nakprasit',    'General practice', 'TMC-40218', 'dr_jiraporn_n'),
  (22, 'Dr Somsak Chantarasiri',   'General practice', 'TMC-14877', 'dr_somsak_c'),   -- left ~2.5 months ago
  (23, 'Dr Busaba Wattana',        'General practice', 'TMC-34429', 'dr_busaba_w'),
  (24, 'Dr Pongsakorn Rojanasakul','General practice', 'TMC-38190', 'dr_pongsakorn_r'),
  (25, 'Dr Malee Srisawat',        'General practice', 'TMC-23651', 'dr_malee_s'),
  (26, 'Dr Chutima Kongkaew',      'General practice', 'TMC-41536', 'dr_chutima_k'),
  (27, 'Dr Arthit Pholsena',       'General practice', 'TMC-36312', 'dr_arthit_p'),
  (28, 'Dr Sasithorn Boonyarat',   'General practice', 'TMC-39874', 'dr_sasithorn_b'),
  (29, 'Dr Krit Rungrueang',       'General practice', 'TMC-43027', 'dr_krit_r'),       -- joined ~8 months ago
  (30, 'Dr Lalita Wongchai',       'General practice', 'TMC-37741', 'dr_lalita_w'),
  (31, 'Dr Panida Sukprasert',     'General practice', 'TMC-44105', 'dr_panida_s');     -- starts next week

-- the head doctor of each clinic is one of its own doctors (doctors 1-6)
INSERT INTO clinics (clinic_id, name, district, head_doctor_id) VALUES
  (1, 'MediSlot Sukhumvit', 'Khlong Toei', 1),
  (2, 'MediSlot Silom',     'Bang Rak',    2),
  (3, 'MediSlot Ari',       'Phaya Thai',  3),
  (4, 'MediSlot Ratchada',  'Huai Khwang', 4),
  (5, 'MediSlot Bang Na',   'Bang Na',     5),
  (6, 'MediSlot Thonburi',  'Thon Buri',   6);

-- the activity level of each clinic, and how frequently its patients do not come
CREATE TEMP TABLE clinic_plan ON COMMIT DROP AS
SELECT * FROM (VALUES
  (1, 1.15, 0.85, 0.21),   -- Sukhumvit: most busy, many foreign residents
  (2, 1.05, 0.90, 0.19),   -- Silom: office workers
  (3, 1.00, 0.80, 0.17),   -- Ari
  (4, 0.95, 1.10, 0.16),   -- Ratchada
  (5, 0.90, 1.25, 0.14),   -- Bang Na
  (6, 0.85, 1.45, 0.13)   -- Thonburi: least busy, most no-shows
) AS v(clinic_id, busy_f, noshow_f, patient_share);

-- each doctor: home clinic, second clinic (optional), usual work pattern, start / end date
CREATE TEMP TABLE doctor_plan ON COMMIT DROP AS
SELECT v.*, NULL::int AS off_dow, NULL::int AS split_a, NULL::int AS split_b, NULL::float8 AS noshow_f
FROM (VALUES
  ( 1, 1, NULL::int, 'full',  NULL::int, NULL::int),
  ( 2, 2, NULL,      'full',  NULL,      NULL),
  ( 3, 3, NULL,      'full',  NULL,      NULL),
  ( 4, 4, NULL,      'full',  NULL,      NULL),
  ( 5, 5, 6,         'full',  NULL,      NULL),     -- head of Bang Na, also works at Thonburi
  ( 6, 6, NULL,      'full',  NULL,      NULL),
  ( 7, 1, 2,         'full',  NULL,      NULL),
  ( 8, 1, NULL,      'lunch', NULL,      NULL),
  ( 9, 1, 4,         'late',  NULL,      NULL),
  (10, 1, 5,         'full',  NULL,      NULL),
  (11, 2, NULL,      'late',  NULL,      NULL),
  (12, 2, 3,         'full',  NULL,      NULL),
  (13, 2, NULL,      'lunch', NULL,      NULL),
  (14, 2, 6,         'full',  NULL,      NULL),
  (15, 3, NULL,      'late',  NULL,      NULL),
  (16, 3, 1,         'full',  NULL,      NULL),
  (17, 3, NULL,      'lunch', NULL,      NULL),
  (18, 3, 4,         'full',  NULL,      NULL),
  (19, 4, NULL,      'full',  NULL,      NULL),
  (20, 4, 5,         'late',  NULL,      NULL),
  (21, 4, NULL,      'lunch', NULL,      NULL),
  (22, 4, NULL,      'full',  NULL,      -75),      -- last shift 75 days ago
  (23, 5, NULL,      'full',  NULL,      NULL),
  (24, 5, 6,         'full',  NULL,      NULL),
  (25, 5, NULL,      'lunch', NULL,      NULL),
  (26, 5, NULL,      'late',  NULL,      NULL),
  (27, 6, NULL,      'full',  NULL,      NULL),
  (28, 6, 3,         'full',  NULL,      NULL),
  (29, 6, NULL,      'late',  -245,      NULL),     -- first shift 245 days ago
  (30, 6, 2,         'full',  NULL,      NULL),
  (31, 1, NULL,      'full',  7,         NULL)      -- first shift in 7 days
) AS v(doctor_id, home_clinic, second_clinic, style, joined_offset, left_offset);

UPDATE doctor_plan SET off_dow = 2 + floor(random() * 4)::int,   -- one weekday off (Tue-Fri; never Monday, the busiest day)
                       noshow_f = 0.75 + random() * 0.7;   -- the patients of some doctors miss more visits
UPDATE doctor_plan SET split_a = 1 + (off_dow % 5),   -- two weekdays at the second clinic
                       split_b = 1 + ((off_dow + 2) % 5);

-- one database role for each doctor (NOLOGIN: no passwords in our files).
-- The current user (postgres) becomes a member, so the demo and the tests can use SET ROLE.
DO $$
DECLARE d RECORD;
BEGIN
  FOR d IN SELECT db_user FROM medislot.doctors ORDER BY doctor_id LOOP
    IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = d.db_user) THEN
      EXECUTE format('CREATE ROLE %I NOLOGIN', d.db_user);
    END IF;
    EXECUTE format('GRANT doctor_role TO %I', d.db_user);
    EXECUTE format('GRANT %I TO %I', d.db_user, current_user);
  END LOOP;
  EXECUTE format('GRANT reception_role, analyst_role, patient_app_role TO %I', current_user);
END $$;


-- =====================================================================
-- 2. Shifts
--    A weekly pattern for each doctor. Clinics open 08:00-20:00, so the hour
--    08:00 has the most doctors. Some doctors work at a second clinic two
--    days each week. Saturday every two weeks. Two clinics open on Sundays.
--    Each doctor takes 3 short leaves in the 18 months.
-- =====================================================================
-- the parts of each work-day pattern (times in Bangkok)
CREATE TEMP TABLE pattern_parts ON COMMIT DROP AS
SELECT * FROM (VALUES
  ('full',  false, time '08:00', time '16:00'),
  ('late',  false, time '12:00', time '20:00'),
  ('lunch', false, time '08:00', time '12:00'),   -- lunch break = two shifts at the same clinic
  ('lunch', false, time '13:00', time '17:00'),
  ('split', false, time '08:00', time '12:00'),   -- morning at the home clinic, evening at the second clinic
  ('split', true,  time '14:00', time '20:00'),
  ('short', false, time '09:00', time '13:00')     -- Saturday / Sunday
) AS v(pattern, at_second_clinic, t_start, t_end);

CREATE TEMP TABLE leaves ON COMMIT DROP AS
SELECT d.doctor_id,
       sp.first_day + floor(random() * (sp.last_day - sp.first_day))::int AS from_day,
       NULL::date AS to_day
FROM doctor_plan d CROSS JOIN generate_series(1, 3) CROSS JOIN seed_params sp;
UPDATE leaves SET to_day = from_day + 4 + floor(random() * 9)::int;

INSERT INTO shifts (shift_id, doctor_id, clinic_id, starts_at, ends_at)
SELECT row_number() OVER (ORDER BY starts_at, doctor_id), doctor_id, clinic_id, starts_at, ends_at
FROM (
  SELECT d.doctor_id,
         CASE WHEN pp.at_second_clinic THEN d.second_clinic ELSE d.home_clinic END AS clinic_id,
         (x.day + pp.t_start) AT TIME ZONE 'Asia/Bangkok' AS starts_at,
         (x.day + pp.t_end)   AT TIME ZONE 'Asia/Bangkok' AS ends_at
  FROM (SELECT g::date AS day, extract(isodow FROM g)::int AS dow,
               ((g::date - date '2000-01-03') / 7) AS week_no
        FROM seed_params sp, generate_series(sp.first_day, sp.last_day, interval '1 day') g) x
  CROSS JOIN doctor_plan d
  CROSS JOIN seed_params sp
  JOIN pattern_parts pp ON pp.pattern =
    CASE
      WHEN d.joined_offset IS NOT NULL AND x.day < sp.today + d.joined_offset THEN NULL
      WHEN d.left_offset   IS NOT NULL AND x.day > sp.today + d.left_offset   THEN NULL
      WHEN EXISTS (SELECT 1 FROM leaves l
                   WHERE l.doctor_id = d.doctor_id AND x.day BETWEEN l.from_day AND l.to_day) THEN NULL
      WHEN x.dow = 7 THEN CASE WHEN d.home_clinic IN (1, 3) AND (x.week_no + d.doctor_id) % 3 = 0 THEN 'short' END
      WHEN x.dow = 6 THEN CASE WHEN (x.week_no + d.doctor_id) % 2 = 0 THEN 'short' END
      WHEN x.dow = d.off_dow THEN NULL
      WHEN d.second_clinic IS NOT NULL AND x.dow IN (d.split_a, d.split_b) THEN 'split'
      ELSE d.style
    END
) s;


-- =====================================================================
-- 3. Patients (9,000)
--    Profiles: active (most), lapsed (no visit for >12 months),
--    flaky (only no-shows / cancellations in the last 12 months),
--    flaky_never (no completed visit at all), never (no booking at all).
-- =====================================================================
CREATE TEMP TABLE pgen ON COMMIT DROP AS
SELECT g AS n,
       random() AS r_prof, random() AS r_reg, random() AS r_time, random() AS r_age, random() AS r_age2,
       random() AS r_nat,  random() AS r_sex, random() AS r_fn,   random() AS r_ln,  random() AS r_mail,
       random() AS r_mail2, random() AS r_dom, random() AS r_ph,  random() AS r_ph2, random() AS r_clin,
       random() AS r_chr
FROM generate_series(1, 9000) g;

ALTER TABLE pgen
  ADD profile text, ADD registered_at timestamptz, ADD age int, ADD dob date, ADD parent_n int,
  ADD nat text, ADD first_name text, ADD last_name text, ADD phone text, ADD email text,
  ADD home_clinic int, ADD chronic boolean, ADD pid int;

UPDATE pgen SET profile = CASE
    WHEN r_prof < 0.06  THEN 'never'
    WHEN r_prof < 0.14  THEN 'lapsed'
    WHEN r_prof < 0.155 THEN 'flaky'
    WHEN r_prof < 0.17  THEN 'flaky_never'
    ELSE 'active' END,
  age = CASE
    WHEN r_age < 0.02 THEN 0
    WHEN r_age < 0.13 THEN 1  + floor(r_age2 * 14)::int     -- children 1-14
    WHEN r_age < 0.21 THEN 15 + floor(r_age2 * 10)::int
    WHEN r_age < 0.76 THEN 25 + floor(r_age2 * 35)::int
    ELSE                   60 + floor(r_age2 * 31)::int END;

-- registration day: lapsed / flaky patients registered before or early in our period.
-- "never": half long ago (Q7 must find them), half in the last year (Q7 must NOT find them)
UPDATE pgen SET registered_at = least(sp.t_now - interval '1 hour',
  ((CASE
     WHEN profile IN ('lapsed', 'flaky', 'flaky_never') THEN
       CASE WHEN r_reg < 0.85 THEN date '2017-03-01' + floor(r_reg / 0.85 * (sp.first_day - date '2017-03-01'))::int
            ELSE sp.first_day + floor((r_reg - 0.85) / 0.15 * 60)::int END
     WHEN profile = 'never' THEN
       CASE WHEN r_reg < 0.5 THEN date '2017-03-01' + floor(r_reg / 0.5 * ((sp.today - 400) - date '2017-03-01'))::int
            ELSE (sp.today - 360) + floor((r_reg - 0.5) / 0.5 * 360)::int END
     ELSE
       CASE WHEN r_reg < 0.55 THEN date '2017-03-01' + floor(r_reg / 0.55 * (sp.first_day - date '2017-03-01'))::int
            ELSE sp.first_day + floor((r_reg - 0.55) / 0.45 * (sp.today - sp.first_day))::int END
   END) + time '08:00' + r_time * interval '12 hours') AT TIME ZONE 'Asia/Bangkok')
FROM seed_params sp;

UPDATE pgen SET registered_at = date_trunc('second', registered_at),
                dob = (SELECT today FROM seed_params) - (age * 365 + floor(r_age2 * 1000)::int % 365 + 1),
                nat = CASE WHEN r_nat < 0.92 THEN 'th' WHEN r_nat < 0.955 THEN 'en'
                           WHEN r_nat < 0.97 THEN 'de' WHEN r_nat < 0.985 THEN 'jp' ELSE 'cn' END,
                home_clinic = CASE WHEN r_clin < 0.21 THEN 1 WHEN r_clin < 0.40 THEN 2 WHEN r_clin < 0.57 THEN 3
                                   WHEN r_clin < 0.73 THEN 4 WHEN r_clin < 0.87 THEN 5 ELSE 6 END,
                chronic = (profile = 'active' AND age >= 45 AND r_chr < 0.18);

-- each child belongs to the nearest adult who registered before the child in the list (a parent)
UPDATE pgen k SET parent_n = p.parent_n
FROM (SELECT n, max(n) FILTER (WHERE age >= 22) OVER (ORDER BY n) AS parent_n FROM pgen) p
WHERE p.n = k.n AND k.age < 15;
UPDATE pgen k SET nat = a.nat FROM pgen a WHERE a.n = k.parent_n;

UPDATE pgen SET
  first_name = CASE nat
    WHEN 'th' THEN CASE WHEN r_sex < 0.5
      THEN (ARRAY['Somchai','Somsak','Anan','Prasert','Wichai','Kittisak','Narong','Surachai','Thanawat','Nattapong',
                  'Chaiwat','Boonsong','Pongsak','Sakda','Arthit','Krit','Panupong','Teerawat','Worawut','Jakkrit',
                  'Phongthep','Sombat','Apichat','Nopparat','Weerapong','Chatchai','Ekkachai','Supachai','Thanakorn','Phakin'])
           [1 + floor(r_fn * 30)::int]
      ELSE (ARRAY['Siriporn','Kanokwan','Nattaya','Pimchanok','Wanida','Supaporn','Ratchanee','Duangjai','Malee','Orawan',
                  'Jiraporn','Busaba','Chutima','Sasithorn','Lalita','Panida','Kannika','Ploy','Nichapa','Arunee',
                  'Kanya','Somying','Pranee','Warunee','Thida','Sunisa','Waraporn','Achara','Benjawan','Chanida'])
           [1 + floor(r_fn * 30)::int] END
    WHEN 'en' THEN (ARRAY['James','Emma','Oliver','Sophie','Jack','Charlotte','Daniel','Olivia','Thomas','Chloe','Michael','Sarah'])[1 + floor(r_fn * 12)::int]
    WHEN 'de' THEN (ARRAY['Lukas','Anna','Felix','Laura','Jonas','Lea'])[1 + floor(r_fn * 6)::int]
    WHEN 'jp' THEN (ARRAY['Hiroshi','Yuki','Kenji','Aiko','Takumi','Haruka'])[1 + floor(r_fn * 6)::int]
    ELSE           (ARRAY['Wei','Li Na','Jun','Xiu Ying','Hao','Mei'])[1 + floor(r_fn * 6)::int]
  END,
  last_name = CASE nat
    WHEN 'th' THEN (ARRAY['Saetang','Srisuk','Wongsawat','Chaiyaporn','Boonmee','Rattanakul','Thongdee','Kaewmanee','Suksawat','Panyadee',
                          'Jaroensuk','Meesuk','Sombat','Prasertsri','Thammasat','Limsakul','Nakprasit','Chantarasiri','Wattana','Rojanasakul',
                          'Srisawat','Kongkaew','Pholsena','Boonyarat','Rungrueang','Wongchai','Sukprasert','Phromma','Inthanon','Saelee',
                          'Jaidee','Sae-Lim','Charoenrat','Kittikhun','Pattanapong','Siriwat','Tangsiri','Ruangrit','Sangthong','Phanthong',
                          'Somboon','Chokchai','Intharasuk','Thepsuwan','Wiriyakul','Sutthiwong','Hongsakul','Chotiwat','Bunyasiri','Kaewkla'])
                   [1 + floor(r_ln * 50)::int]
    WHEN 'en' THEN (ARRAY['Smith','Brown','Wilson','Taylor','Johnson','Walker','Harris','Clarke','Evans','Murphy'])[1 + floor(r_ln * 10)::int]
    WHEN 'de' THEN (ARRAY['Müller','Schneider','Fischer','Weber','Becker'])[1 + floor(r_ln * 5)::int]
    WHEN 'jp' THEN (ARRAY['Tanaka','Sato','Suzuki','Takahashi','Watanabe'])[1 + floor(r_ln * 5)::int]
    ELSE           (ARRAY['Wang','Chen','Zhang','Liu','Huang'])[1 + floor(r_ln * 5)::int]
  END,
  -- phone in E.164: Thai mobile numbers (+66 6/8/9 + 8 digits), some Bangkok landlines, foreign numbers
  phone = CASE nat
    WHEN 'th' THEN CASE WHEN r_ph < 0.05
      THEN '+662' || lpad(floor(r_ph2 * 1e7)::bigint::text, 7, '0')
      ELSE '+66' || (ARRAY['6','8','9'])[1 + floor(r_ph * 3)::int] || lpad(floor(r_ph2 * 1e8)::bigint::text, 8, '0') END
    WHEN 'en' THEN CASE WHEN r_ph < 0.5
      THEN '+447' || lpad(floor(r_ph2 * 1e9)::bigint::text, 9, '0')
      ELSE '+1' || (2 + floor(r_ph * 8))::int::text || lpad(floor(r_ph2 * 1e9)::bigint::text, 9, '0') END
    WHEN 'de' THEN '+4915' || lpad(floor(r_ph2 * 1e9)::bigint::text, 9, '0')
    WHEN 'jp' THEN '+8190'  || lpad(floor(r_ph2 * 1e8)::bigint::text, 8, '0')
    ELSE           '+8613'  || lpad(floor(r_ph2 * 1e9)::bigint::text, 9, '0')
  END;

-- children: the surname and the phone of the parent (a family shares one number)
UPDATE pgen k SET last_name = a.last_name, phone = a.phone FROM pgen a WHERE a.n = k.parent_n;

-- email: optional. Most children have none. A few are in mixed case or have +tags
UPDATE pgen SET email = CASE
    WHEN age < 15 AND r_mail < 0.9 THEN NULL
    WHEN r_mail < 0.27 THEN NULL
    ELSE x.local_part || '@' || x.domain END
FROM (SELECT n,
        CASE WHEN r_mail2 < 0.06
             THEN initcap(replace(first_name, ' ', '')) || '.' || upper(left(translate(last_name, 'ü-', 'u'), 3)) || n
             WHEN r_mail2 < 0.09
             THEN lower(replace(first_name, ' ', '')) || n || '+clinic'
             ELSE lower(replace(first_name, ' ', '')) || '.' || lower(left(translate(last_name, 'ü-', 'u'), 3)) || n END AS local_part,
        CASE WHEN r_mail2 < 0.06 THEN 'Gmail.com'
             ELSE (ARRAY['gmail.com','gmail.com','gmail.com','gmail.com','hotmail.com','hotmail.com','yahoo.com',
                         'outlook.com','icloud.com','proton.me'])[1 + floor(r_dom * 10)::int] END AS domain
      FROM pgen) x
WHERE x.n = pgen.n;

-- patient_id follows the order of registration, as a real identity column does
UPDATE pgen SET pid = x.rn
FROM (SELECT n, row_number() OVER (ORDER BY registered_at, n) AS rn FROM pgen) x WHERE x.n = pgen.n;

INSERT INTO patients (patient_id, full_name, phone, email, date_of_birth, registered_at)
SELECT pid, first_name || ' ' || last_name, phone, email, dob, registered_at
FROM pgen ORDER BY pid;

CREATE INDEX ON pgen (pid);


-- =====================================================================
-- 4. Plan the appointments (temporary table, no inserts yet)
-- =====================================================================
CREATE TEMP TABLE plan (
  plan_id       serial PRIMARY KEY,
  shift_id      int, doctor_id int, clinic_id int, type_id int, dur int,
  starts_at     timestamptz, ends_at timestamptz,
  booked_at     timestamptz,
  era           text,                  -- 'old' = more than 13 months ago, else 'new'
  pool_key      text,
  patient_id    int,
  profile       text,
  status        text,
  cancelled_at  timestamptz,
  cancel_reason text,
  want_resched  boolean NOT NULL DEFAULT false,
  resched_to    int,   -- plan_id of the replacement
  is_target     boolean NOT NULL DEFAULT false,   -- is the replacement of a different appointment
  is_rebook     boolean NOT NULL DEFAULT false,   -- took a slot that a different patient cancelled
  sick          boolean NOT NULL DEFAULT false,   -- the doctor was sick that day
  sick_at       timestamptz,   -- the time when the doctor reported sick
  r1 float8, r2 float8, r3 float8, r4 float8, r5 float8, r6 float8, r7 float8, r8 float8, r9 float8,
  appt_id       int,
  price_thb     numeric(10,2)
) ON COMMIT DROP;

-- 4a. move through each shift in 15-minute steps. At each free step, an
--     appointment starts with a probability. The probability depends on the hour, the
--     weekday, the clinic, the season and the growth of the network.
DO $$
DECLARE
  s RECORD;
  t timestamptz;
  h int;
  r float8;
  dur int;
  -- hour of the day (Bangkok) -> probability of a booking; index = hour + 1
  hw float8[] := ARRAY[0,0,0,0,0,0,0,0,
                       .80,.62,.55,.50,.38,.30,.36,.42,.50,.68,.62,.45,
                       .30,0,0,0];
  v_consult int := (SELECT appointment_type_id FROM medislot.appointment_types WHERE type_code = 'consultation');
  v_checkup int := (SELECT appointment_type_id FROM medislot.appointment_types WHERE type_code = 'checkup');
  v_proc    int := (SELECT appointment_type_id FROM medislot.appointment_types WHERE type_code = 'procedure');
BEGIN
  FOR s IN
    SELECT sh.shift_id, sh.doctor_id, sh.clinic_id, sh.starts_at, sh.ends_at,
           sp.busy_knob * c.busy_f
           * CASE extract(isodow FROM sh.starts_at AT TIME ZONE 'Asia/Bangkok')
               WHEN 1 THEN 1.25 WHEN 2 THEN 1.0 WHEN 3 THEN 0.95 WHEN 4 THEN 0.95
               WHEN 5 THEN 0.9  WHEN 6 THEN 1.1 ELSE 0.8 END                       -- Monday is busiest
           * CASE WHEN extract(month FROM sh.starts_at AT TIME ZONE 'Asia/Bangkok') IN (7, 8, 9, 10) THEN 1.12  -- rainy season
                  WHEN extract(month FROM sh.starts_at AT TIME ZONE 'Asia/Bangkok') = 4 THEN 0.8               -- Songkran
                  WHEN extract(month FROM sh.starts_at AT TIME ZONE 'Asia/Bangkok') IN (12, 1) THEN 0.92
                  ELSE 1 END
           * least(1.0, 0.75 + 0.25 * ((sh.starts_at AT TIME ZONE 'Asia/Bangkok')::date - sp.first_day)
                                   / (sp.today - sp.first_day)::float8)   -- the network grows
           AS f
    FROM medislot.shifts sh
    JOIN clinic_plan c ON c.clinic_id = sh.clinic_id
    CROSS JOIN seed_params sp
    ORDER BY sh.shift_id
  LOOP
    t := s.starts_at;
    WHILE t < s.ends_at LOOP
      h := extract(hour FROM t AT TIME ZONE 'Asia/Bangkok')::int;
      IF random() < least(0.95, hw[h + 1] * s.f) THEN
        r := random();
        dur := CASE WHEN r < 0.55 THEN 15 WHEN r < 0.85 THEN 30 ELSE 60 END;
        IF t + make_interval(mins => dur) > s.ends_at THEN dur := 15; END IF;   -- end of the shift: a short appointment fits
        INSERT INTO plan (shift_id, doctor_id, clinic_id, type_id, dur, starts_at, ends_at)
        VALUES (s.shift_id, s.doctor_id, s.clinic_id,
                CASE dur WHEN 15 THEN v_consult WHEN 30 THEN v_checkup ELSE v_proc END,
                dur, t, t + make_interval(mins => dur));
        t := t + make_interval(mins => dur);
      ELSE
        t := t + interval '15 minutes';
      END IF;
    END LOOP;
  END LOOP;
END $$;

UPDATE plan SET r1 = random(), r2 = random(), r3 = random(), r4 = random(), r5 = random(),
                r6 = random(), r7 = random(), r8 = random(), r9 = random();

-- 4b. the booking time: walk-in / same day / days before / weeks before
UPDATE plan SET booked_at = date_trunc('second', starts_at - CASE
    WHEN dur < 60 AND r1 < 0.10 THEN r2 * interval '20 minutes'                  -- walk-in
    WHEN r1 < 0.22 THEN interval '1 hour' + r2 * interval '7 hours'               -- same day
    WHEN r1 < 0.55 THEN (interval '1 day'   + r2 * interval '2 days')  * CASE WHEN dur = 60 THEN 2 ELSE 1 END
    WHEN r1 < 0.88 THEN (interval '3 days'  + r2 * interval '11 days') * CASE WHEN dur = 60 THEN 1.6 ELSE 1 END
    ELSE                 interval '14 days' + r2 * interval '31 days'              -- planned well ahead
  END);

-- if the booking time of a future slot is still in the future, the slot is not booked yet
-- (so the next days are more full than the days a month later: realistic for Q1)
DELETE FROM plan USING seed_params sp WHERE plan.booked_at > sp.t_now;

UPDATE plan SET era = CASE WHEN starts_at < sp.t_now - interval '13 months' THEN 'old' ELSE 'new' END
FROM seed_params sp;


-- =====================================================================
-- 5. Who books? Select patients who are registered at the booking time.
--    Pools: the home clinic of a patient (most visits), all clinics, and a small
--    group of chronic patients who come frequently. Lapsed patients are only
--    in the 'old' period. 'never' patients are in no pool.
-- =====================================================================
CREATE TEMP TABLE pool ON COMMIT DROP AS
SELECT key, row_number() OVER (PARTITION BY key ORDER BY registered_at, patient_id) AS rn, patient_id, registered_at
FROM (
  SELECT 'old:' || home_clinic AS key, pid AS patient_id, registered_at FROM pgen WHERE profile <> 'never'
  UNION ALL SELECT 'old:0', pid, registered_at FROM pgen WHERE profile <> 'never'
  UNION ALL SELECT 'new:' || home_clinic, pid, registered_at FROM pgen WHERE profile IN ('active', 'flaky', 'flaky_never')
  UNION ALL SELECT 'new:0', pid, registered_at FROM pgen WHERE profile IN ('active', 'flaky', 'flaky_never')
  UNION ALL SELECT 'chronic', pid, registered_at FROM pgen WHERE chronic
) x;
CREATE INDEX ON pool (key, registered_at, rn);
CREATE INDEX ON pool (key, rn);
CREATE INDEX ON plan (patient_id);
CREATE INDEX ON plan (doctor_id, starts_at);
CREATE INDEX ON plan (clinic_id, starts_at);

UPDATE plan SET pool_key = CASE WHEN r3 < 0.12 THEN 'chronic'
                                WHEN r3 < 0.30 THEN era || ':0'
                                ELSE era || ':' || clinic_id END;

CREATE TEMP TABLE pick ON COMMIT DROP AS
SELECT p.plan_id, p.pool_key, p.r4,
       (SELECT pl.rn FROM pool pl
        WHERE pl.key = p.pool_key AND pl.registered_at <= p.booked_at
        ORDER BY pl.registered_at DESC, pl.rn DESC LIMIT 1) AS n_avail
FROM plan p WHERE p.patient_id IS NULL;

UPDATE plan p SET patient_id = pl.patient_id
FROM pick k JOIN pool pl ON pl.key = k.pool_key AND pl.rn = 1 + floor(k.r4 * k.n_avail)::int
WHERE p.plan_id = k.plan_id;

DELETE FROM plan WHERE patient_id IS NULL;   -- nobody in that pool is registered yet

-- a patient is never in two appointments at the same time: remove the later one
DELETE FROM plan a USING plan b
WHERE a.patient_id = b.patient_id AND a.plan_id > b.plan_id
  AND a.starts_at < b.ends_at AND b.starts_at < a.ends_at;

UPDATE plan p SET profile = g.profile FROM pgen g WHERE g.pid = p.patient_id;


-- =====================================================================
-- 6. The result of each appointment
-- =====================================================================
-- 6a. sick days: on about 1 of 120 past work days, a doctor reports sick at
--     ~06:30. All appointments of that day are cancelled with 'doctor_unavailable'
CREATE TEMP TABLE sick_days ON COMMIT DROP AS
SELECT doctor_id, day,
       date_trunc('second', (day + time '06:30') AT TIME ZONE 'Asia/Bangkok' - random() * interval '12 hours') AS called_at
FROM (SELECT DISTINCT sh.doctor_id, (sh.starts_at AT TIME ZONE 'Asia/Bangkok')::date AS day
      FROM shifts sh, seed_params sp
      WHERE (sh.starts_at AT TIME ZONE 'Asia/Bangkok')::date < sp.today
      ORDER BY 1, 2) d
WHERE random() < 0.0085;

UPDATE plan p SET sick = true, sick_at = s.called_at
FROM sick_days s
WHERE s.doctor_id = p.doctor_id AND s.day = (p.starts_at AT TIME ZONE 'Asia/Bangkok')::date;

DELETE FROM plan WHERE sick AND booked_at > sick_at;   -- nobody books a doctor who is sick

-- 6b. status. Rules: a cancellation is more probable when the booking is far before the visit.
--     For future visits, only some cancellations occurred before now. No-shows
--     depend on clinic, doctor, lead time and type (patients rarely miss procedures).
--     Staff possibly did not mark the visits of the last few hours yet.
UPDATE plan p SET status = CASE
    WHEN NOT p.is_rebook AND p.sick THEN 'cancelled'
    WHEN NOT p.is_rebook AND p.starts_at - p.booked_at >= interval '1 hour' AND (
           (p.profile = 'flaky_never' OR (p.profile = 'flaky' AND p.era = 'new'))
             AND p.starts_at <= sp.t_now AND p.r5 < 0.35
        OR NOT (p.profile = 'flaky_never' OR (p.profile = 'flaky' AND p.era = 'new'))
             AND p.r5 < (0.07 + CASE WHEN p.starts_at - p.booked_at > interval '14 days' THEN 0.05
                                     WHEN p.starts_at - p.booked_at > interval '3 days'  THEN 0.02 ELSE 0 END)
                      * least(1.0, extract(epoch FROM sp.t_now - p.booked_at)
                                   / extract(epoch FROM p.starts_at - p.booked_at)))
      THEN 'cancelled'
    WHEN p.ends_at > sp.t_now THEN 'booked'   -- in the future or now
    WHEN p.starts_at > sp.t_now - interval '3 hours' AND p.r6 < 0.6  THEN 'booked'   -- not marked yet
    WHEN p.starts_at > sp.t_now - interval '2 days'  AND p.r6 < 0.05 THEN 'booked'
    WHEN p.profile = 'flaky_never' OR (p.profile = 'flaky' AND p.era = 'new') THEN 'no_show'
    WHEN p.starts_at - p.booked_at >= interval '1 hour'
         AND p.r7 < 0.055 * c.noshow_f * d.noshow_f
                   * CASE WHEN p.starts_at - p.booked_at > interval '14 days' THEN 1.7
                          WHEN p.starts_at - p.booked_at > interval '3 days'  THEN 1.25 ELSE 1 END
                   * CASE WHEN p.dur = 60 THEN 0.5 ELSE 1 END
      THEN 'no_show'
    ELSE 'completed' END
FROM seed_params sp, clinic_plan c, doctor_plan d
WHERE c.clinic_id = p.clinic_id AND d.doctor_id = p.doctor_id AND p.status IS NULL;

-- 6c. when and why the cancellation occurred (most cancellations are late, near the visit)
UPDATE plan p SET
  cancelled_at = CASE WHEN p.sick THEN p.sick_at
                      ELSE date_trunc('second', p.booked_at + sqrt(p.r8) * (least(p.starts_at, sp.t_now) - p.booked_at)) END,
  cancel_reason = CASE WHEN p.sick THEN 'doctor_unavailable'
                       WHEN p.profile LIKE 'flaky%' THEN 'patient_request'
                       WHEN p.r9 < 0.80 THEN 'patient_request'
                       WHEN p.r9 < 0.88 THEN 'doctor_unavailable'
                       ELSE 'other' END
FROM seed_params sp
WHERE p.status = 'cancelled';

-- who wants a new time? (only regular patients; never 'other')
UPDATE plan SET want_resched = profile = 'active' AND (
      (sick AND r2 < 0.60)
   OR (NOT sick AND cancel_reason = 'patient_request'    AND r2 < 0.40)
   OR (NOT sick AND cancel_reason = 'doctor_unavailable' AND r2 < 0.70))
WHERE status = 'cancelled';

-- 6d. reschedules, oldest first. The replacement is the first later slot (1-21
--     days after) of the same doctor. For 'doctor_unavailable', it is a slot of a doctor
--     at the same clinic. The plan removes the original booking of that slot and
--     puts this patient in it, booked at the time of the cancellation.
--     reschedule_appointment() does the same. A replacement can also be
--     cancelled and rescheduled again: chains A -> B -> C.
DO $$
DECLARE
  c RECORD;
  v_target int;
  v_now timestamptz := (SELECT t_now FROM seed_params);
BEGIN
  FOR c IN SELECT plan_id FROM plan WHERE status = 'cancelled' AND want_resched ORDER BY starts_at, plan_id LOOP
    SELECT * INTO c FROM plan WHERE plan_id = c.plan_id;   -- read again: it can now be a replacement

    SELECT t.plan_id INTO v_target
    FROM plan t
    WHERE t.starts_at >= c.starts_at + interval '1 day'
      AND t.starts_at <  c.starts_at + interval '21 days'
      AND (t.doctor_id = c.doctor_id
           OR (c.cancel_reason = 'doctor_unavailable' AND t.clinic_id = c.clinic_id))
      AND NOT t.is_target AND NOT t.sick
      AND t.profile = 'active'
      AND t.patient_id <> c.patient_id
      AND NOT EXISTS (SELECT 1 FROM plan o
                      WHERE o.patient_id = c.patient_id AND o.plan_id <> t.plan_id
                        AND o.starts_at < t.ends_at AND t.starts_at < o.ends_at)
    ORDER BY t.starts_at, t.plan_id
    LIMIT 1;

    CONTINUE WHEN v_target IS NULL;

    UPDATE plan SET
      patient_id = c.patient_id,
      profile    = 'active',
      booked_at  = c.cancelled_at,
      is_target  = true,
      cancelled_at = CASE WHEN status = 'cancelled' AND cancelled_at < c.cancelled_at
                          THEN date_trunc('second', c.cancelled_at + r8 * (least(starts_at, v_now) - c.cancelled_at))
                          ELSE cancelled_at END
    WHERE plan_id = v_target;

    UPDATE plan SET resched_to = v_target WHERE plan_id = c.plan_id;
  END LOOP;
END $$;

-- 6e. another patient frequently takes a slot that was cancelled 2 hours or more before
--     (cancelled rows do not block the time, so the schema permits this)
INSERT INTO plan (shift_id, doctor_id, clinic_id, type_id, dur, starts_at, ends_at, booked_at, era, is_rebook,
                  r1, r2, r3, r4, r5, r6, r7, r8, r9)
SELECT c.shift_id, c.doctor_id, c.clinic_id, c.type_id, c.dur, c.starts_at, c.ends_at,
       date_trunc('second', c.cancelled_at + random() * (least(c.starts_at, sp.t_now) - c.cancelled_at)),
       c.era, true,
       random(), random(), random(), random(), random(), random(), random(), random(), random()
FROM plan c, seed_params sp
WHERE c.status = 'cancelled' AND NOT c.sick
  AND c.starts_at - c.cancelled_at > interval '2 hours'
  AND c.r6 < 0.35
ORDER BY c.plan_id;

UPDATE plan SET pool_key = CASE WHEN r3 < 0.30 THEN era || ':0' ELSE era || ':' || clinic_id END
WHERE is_rebook;

TRUNCATE pick;
INSERT INTO pick
SELECT p.plan_id, p.pool_key, p.r4,
       (SELECT pl.rn FROM pool pl
        WHERE pl.key = p.pool_key AND pl.registered_at <= p.booked_at
        ORDER BY pl.registered_at DESC, pl.rn DESC LIMIT 1)
FROM plan p WHERE p.patient_id IS NULL;

UPDATE plan p SET patient_id = pl.patient_id
FROM pick k JOIN pool pl ON pl.key = k.pool_key AND pl.rn = 1 + floor(k.r4 * k.n_avail)::int
WHERE p.plan_id = k.plan_id;

DELETE FROM plan r WHERE r.is_rebook AND (r.patient_id IS NULL OR EXISTS (
  SELECT 1 FROM plan o
  WHERE o.patient_id = r.patient_id AND o.plan_id <> r.plan_id
    AND o.starts_at < r.ends_at AND r.starts_at < o.ends_at));

UPDATE plan p SET profile = g.profile FROM pgen g WHERE g.pid = p.patient_id AND p.is_rebook;

-- the same status rules for the slots that another patient booked again (never cancelled again)
UPDATE plan p SET status = CASE
    WHEN p.ends_at > sp.t_now THEN 'booked'
    WHEN p.starts_at > sp.t_now - interval '3 hours' AND p.r6 < 0.6  THEN 'booked'
    WHEN p.profile = 'flaky_never' OR (p.profile = 'flaky' AND p.era = 'new') THEN 'no_show'
    WHEN p.starts_at - p.booked_at >= interval '1 hour' AND p.r7 < 0.055 * c.noshow_f * d.noshow_f THEN 'no_show'
    ELSE 'completed' END
FROM seed_params sp, clinic_plan c, doctor_plan d
WHERE c.clinic_id = p.clinic_id AND d.doctor_id = p.doctor_id AND p.status IS NULL;

-- 6f. price at the time of the booking. IDs in booking order (as a real identity column),
--     so a replacement always has a higher ID than the appointment that it replaces
UPDATE plan p SET price_thb = CASE WHEN p.booked_at < sp.price_change_at THEN o.old_price_thb ELSE t.price_thb END
FROM seed_params sp, appointment_types t JOIN old_prices o ON o.type_code = t.type_code
WHERE t.appointment_type_id = p.type_id;

UPDATE plan p SET appt_id = x.rn
FROM (SELECT plan_id, row_number() OVER (ORDER BY booked_at, starts_at, plan_id) AS rn FROM plan) x
WHERE x.plan_id = p.plan_id;


-- =====================================================================
-- 7. Insert the appointments. All triggers and constraints check them
-- =====================================================================
-- 7a. appointments that become cancelled: insert as booked, then cancel
INSERT INTO appointments (appointment_id, patient_id, shift_id, doctor_id, appointment_type_id,
                          starts_at, price_thb, booked_at)
SELECT appt_id, patient_id, shift_id, doctor_id, type_id, starts_at, price_thb, booked_at
FROM plan WHERE status = 'cancelled' ORDER BY appt_id;

UPDATE appointments a SET status = 'cancelled', cancelled_at = p.cancelled_at, cancel_reason = p.cancel_reason
FROM plan p WHERE p.appt_id = a.appointment_id AND p.status = 'cancelled';

-- 7b. all other appointments (they can use a time that a cancellation above made free)
INSERT INTO appointments (appointment_id, patient_id, shift_id, doctor_id, appointment_type_id,
                          starts_at, price_thb, booked_at)
SELECT appt_id, patient_id, shift_id, doctor_id, type_id, starts_at, price_thb, booked_at
FROM plan WHERE status <> 'cancelled' ORDER BY appt_id;

-- 7c. reschedule links (the trigger checks: same patient, booked at or after the cancellation)
UPDATE appointments a SET rescheduled_to_id = t.appt_id
FROM plan p JOIN plan t ON t.plan_id = p.resched_to
WHERE p.appt_id = a.appointment_id;

-- 7d. visits that occurred: completed or no-show (the trigger checks that they started)
UPDATE appointments a SET status = p.status
FROM plan p
WHERE p.appt_id = a.appointment_id AND p.status IN ('completed', 'no_show');


-- =====================================================================
-- 8. Payments (completed visits only; the trigger sets all amounts)
--    Card / QR / cash at the desk 3-25 minutes after the visit. Insurance
--    pays 1-10 days later in a batch at night (01:00-03:00 Bangkok).
--    Some card attempts fail first. ~1.2% are refunded 1-20 days later.
--    Some visits stay unpaid (Q5 must not count them).
-- =====================================================================
CREATE TEMP TABLE pay_plan ON COMMIT DROP AS
SELECT p.appt_id, p.dur, p.ends_at,
       random() AS r1, random() AS r2, random() AS r3, random() AS r4,
       random() AS r5, random() AS r6, random() AS r7, random() AS r8
FROM plan p WHERE p.status = 'completed' ORDER BY p.appt_id;

ALTER TABLE pay_plan ADD method text, ADD outcome text, ADD fail_first boolean,
                     ADD paid_method text, ADD paid_at timestamptz, ADD refund_at timestamptz;

UPDATE pay_plan SET
  method = CASE WHEN dur = 60
                THEN CASE WHEN r1 < 0.30 THEN 'insurance' WHEN r1 < 0.65 THEN 'card' WHEN r1 < 0.85 THEN 'qr' ELSE 'cash' END
                ELSE CASE WHEN r1 < 0.08 THEN 'insurance' WHEN r1 < 0.40 THEN 'card' WHEN r1 < 0.72 THEN 'qr' ELSE 'cash' END END,
  outcome = CASE WHEN r2 < 0.006 THEN 'unpaid' WHEN r2 < 0.009 THEN 'failed_only' ELSE 'paid' END;

UPDATE pay_plan SET
  fail_first  = outcome = 'paid' AND ((method = 'card' AND r3 < 0.06) OR (method = 'qr' AND r3 < 0.02)),
  method      = CASE WHEN outcome = 'failed_only' THEN 'card' ELSE method END,
  paid_at     = date_trunc('second', CASE WHEN method = 'insurance'
                  THEN ((ends_at AT TIME ZONE 'Asia/Bangkok')::date + 1 + floor(r5 * 10)::int + time '01:00')
                         AT TIME ZONE 'Asia/Bangkok' + r6 * interval '2 hours'
                  ELSE ends_at + interval '3 minutes' + r6 * interval '22 minutes' END);

UPDATE pay_plan SET
  paid_method = CASE WHEN fail_first AND r4 < 0.5 THEN (ARRAY['cash','qr'])[1 + floor(r7 * 2)::int] ELSE method END,
  refund_at   = CASE WHEN outcome = 'paid' AND method <> 'insurance' AND r8 < 0.012
                     THEN date_trunc('second',
                          ((paid_at AT TIME ZONE 'Asia/Bangkok')::date + 1 + floor(r5 * 20)::int + time '10:00')
                            AT TIME ZONE 'Asia/Bangkok' + r7 * interval '8 hours') END;

CREATE TEMP TABLE pay_rows ON COMMIT DROP AS
SELECT appt_id, method, 'failed' AS status, paid_at - interval '3 minutes' AS paid_at
  FROM pay_plan WHERE fail_first OR outcome = 'failed_only'
UNION ALL
SELECT appt_id, paid_method, 'paid', paid_at FROM pay_plan WHERE outcome = 'paid'
UNION ALL
SELECT appt_id, paid_method, 'refunded', refund_at FROM pay_plan WHERE refund_at IS NOT NULL;

DELETE FROM pay_rows USING seed_params sp WHERE pay_rows.paid_at > sp.t_now;   -- did not occur yet

ALTER TABLE pay_rows ADD payment_id int;
UPDATE pay_rows r SET payment_id = x.rn
FROM (SELECT ctid AS row_ref, row_number() OVER (ORDER BY paid_at, appt_id, status) AS rn FROM pay_rows) x
WHERE x.row_ref = r.ctid;

-- amount_thb is not in the list on purpose: the trigger sets it from the booked price
INSERT INTO payments (payment_id, appointment_id, method, status, paid_at)
SELECT payment_id, appt_id, method, status, paid_at FROM pay_rows WHERE status <> 'refunded' ORDER BY payment_id;
INSERT INTO payments (payment_id, appointment_id, method, status, paid_at)   -- a refund needs the payment first
SELECT payment_id, appt_id, method, status, paid_at FROM pay_rows WHERE status = 'refunded' ORDER BY payment_id;


-- =====================================================================
-- 9. Medical notes and their edit history
--    ~92% of completed visits get a note from the doctor of the appointment,
--    usually just after the visit, sometimes in the evening. ~10% of no-shows
--    get a short note. ~4% of notes have a later edit (an addendum), a few
--    have two. The old text is in medical_note_versions with the login of the doctor.
-- =====================================================================
CREATE TEMP TABLE note_plan ON COMMIT DROP AS
SELECT p.appt_id, p.status, p.dur, p.ends_at, d.db_user, g.age,
       random() AS r1, random() AS r2, random() AS r3, random() AS r4, random() AS r5,
       random() AS r6, random() AS r7, random() AS r8, random() AS r9
FROM plan p
JOIN doctors d ON d.doctor_id = p.doctor_id
JOIN pgen g    ON g.pid = p.patient_id
WHERE p.status IN ('completed', 'no_show')
ORDER BY p.appt_id;

ALTER TABLE note_plan ADD written_at timestamptz, ADD base_body text, ADD add1 text, ADD add2 text,
                      ADD t1 timestamptz, ADD t2 timestamptz;

DELETE FROM note_plan WHERE (status = 'completed' AND r1 >= 0.92) OR (status = 'no_show' AND r1 >= 0.10);

UPDATE note_plan SET written_at = date_trunc('second', ends_at + CASE
    WHEN status = 'no_show' THEN interval '5 minutes' + r2 * interval '55 minutes'
    WHEN r2 < 0.8 THEN interval '1 minute' + r2 * interval '36 minutes'
    ELSE interval '3 hours' + r2 * interval '17 hours' END);

DELETE FROM note_plan USING seed_params sp WHERE note_plan.written_at > sp.t_now;

-- note text: a template for the visit type and the age, with realistic numbers
-- (%1$s BP systolic, %2$s diastolic, %3$s temperature, %4$s pulse, %5$s days, %6$s weight kg)
UPDATE note_plan SET base_body = format(
  CASE
    WHEN status = 'no_show' THEN (ARRAY[
      'Patient did not attend. Reception phoned the number on file, no answer.',
      'Did not attend. Patient called back later: forgot the appointment, will rebook.',
      'No-show. Message left asking the patient to book a new time.'])[1 + floor(r3 * 3)::int]
    WHEN age < 15 THEN (ARRAY[
      'Child with fever and cough for %5$s days. T %3$s C, ears and throat mildly red, chest clear. Viral illness. Paracetamol by weight, fluids, return if breathing fast or not drinking.',
      'Child with vomiting and loose stools for %5$s days, alert and drinking. No more than mild dehydration. ORS in small sips, zinc for 10 days, return if drowsy.',
      'Hand, foot and mouth disease: mouth ulcers and rash on palms and soles, T %3$s C. Supportive care, stay home from school for 7 days.',
      'Well-child visit. Growth and development normal for age, vaccines up to date per the Thai schedule. Next visit in 6 months.',
      'School health check: vision and hearing normal, growth on track, vaccines up to date. Fit for school sports.',
      'Fall from bicycle: 2 cm cut on the left knee, cleaned and closed with skin glue. Tetanus up to date. Keep dry for 5 days.'])
      [1 + floor(r3 * 6)::int]
    WHEN dur = 15 THEN (ARRAY[
      'Sore throat and runny nose for %5$s days. T %3$s C, pulse %4$s. Throat mildly red, no exudate, lungs clear. Viral URTI. Paracetamol 500 mg as needed, fluids, rest.',
      'Fever and body aches for %5$s days. T %3$s C, BP %1$s/%2$s. Tourniquet test negative. Dengue NS1 ordered. Paracetamol only (no NSAIDs), fluids, come back at once if bleeding or abdominal pain.',
      'Watery diarrhoea for %5$s days after street food, no blood. T %3$s C, mucosa slightly dry. Acute gastroenteritis. ORS, light diet. Review if not better in 48 h.',
      'Itchy rash on both forearms for %5$s days, new washing powder. Eczematous patches, no infection. Contact dermatitis. Hydrocortisone 1%% cream twice daily, stop the new detergent.',
      'Burning on urination for %5$s days. T %3$s C, no flank pain. Dipstick: leukocytes and nitrite positive. Uncomplicated UTI. Nitrofurantoin 100 mg twice daily for 5 days.',
      'Lower back pain after lifting boxes %5$s days ago. No leg weakness or numbness, SLR negative. Mechanical back pain. Ibuprofen 400 mg with food for 5 days, keep active.',
      'Afternoon headaches for %5$s days. BP %1$s/%2$s, neuro exam normal. Tension-type headache, long screen time. Paracetamol as needed, regular breaks.',
      'Dry cough for %5$s days, no shortness of breath. T %3$s C, SpO2 98%%, chest clear. Post-viral cough. Warm fluids, honey; review in 2 weeks if still coughing.',
      'Blood pressure follow-up. BP %1$s/%2$s, pulse %4$s, weight %6$s kg. On amlodipine 5 mg daily, no side effects. Continue, less salt, home BP log, recheck in 3 months.',
      'Red, sticky left eye since yesterday. Vision normal. Bacterial conjunctivitis. Chloramphenicol eye drops 4 times daily for 5 days, wash hands often.',
      'Right ear pain for %5$s days after swimming. Canal swollen and tender, drum normal. Otitis externa. Ciprofloxacin ear drops twice daily for 7 days, keep the ear dry.',
      'Medical certificate after %5$s days of flu-like illness, now recovering. T %3$s C, exam normal. Fit to return to work tomorrow.',
      'Heartburn after meals for %5$s weeks. Mild epigastric tenderness, otherwise normal. GERD. Omeprazole 20 mg before breakfast for 4 weeks, avoid late heavy meals.',
      'Twisted right ankle playing football %5$s days ago. Mild swelling, can bear weight, Ottawa rules negative. Sprain. Rest, ice, compression, elevation.'])
      [1 + floor(r3 * 14)::int]
    WHEN dur = 30 THEN (ARRAY[
      'Annual check-up. BP %1$s/%2$s, pulse %4$s, weight %6$s kg. Heart and lungs normal. Fasting glucose, lipid profile and CBC ordered. Advised 150 minutes of exercise per week.',
      'Pre-employment check-up. BP %1$s/%2$s, vision 6/6 both eyes, chest X-ray normal. No contagious disease found. Fit to work, certificate issued.',
      'Diabetes review. BP %1$s/%2$s, weight %6$s kg, HbA1c 7.4%%. Feet: sensation normal, no ulcers. Metformin up to 1000 mg twice daily. Recheck HbA1c in 3 months.',
      'Health check before travel. BP %1$s/%2$s. Hepatitis A and typhoid vaccines given. Advice on malaria and insect repellent for the trip.',
      'Thyroid follow-up. Pulse %4$s, weight %6$s kg, no tremor. TSH ordered. Continue levothyroxine 50 mcg, review with results.',
      'Hypertension and cholesterol review. BP %1$s/%2$s, weight %6$s kg. Lipids improved on atorvastatin 20 mg. Continue, recheck in 6 months.',
      'Asthma review. Peak flow 85%% of predicted, using reliever twice a week. Inhaler technique checked. Continue budesonide, asthma action plan updated.'])
      [1 + floor(r3 * 7)::int]
    ELSE (ARRAY[
      'Excision of a 1 cm sebaceous cyst, left shoulder, under lidocaine 1%%. Sent for histology. No complications. Sutures out in 10 days.',
      'Ingrown toenail, right big toe: partial nail avulsion with phenol under digital block. Dressing applied. Keep dry for 48 h, review in 1 week.',
      'Laceration 3 cm on the left forearm from a kitchen knife. Cleaned, 5 nylon sutures. Tetanus booster given. Sutures out in 10 days.',
      'Abscess 3 cm on the right thigh. Incision and drainage under local anaesthetic, packed. Cloxacillin 500 mg four times daily for 5 days. Repack in 2 days.',
      'Ear wax removal, both ears, by irrigation. Drums intact and normal afterwards. Hearing improved.',
      'Cryotherapy of 2 warts on the left hand with liquid nitrogen. Blister expected. Repeat in 3 weeks if needed.',
      'Shave excision of a mole on the back, sent for histology. Haemostasis good. Results in 1 week.',
      'IV fluids, 1 L normal saline over 1 h, for dehydration after gastroenteritis. BP %1$s/%2$s after fluids, pulse %4$s. Drinking well, sent home with ORS.'])
      [1 + floor(r3 * 8)::int]
  END,
  (105 + floor(r4 * 60))::int, (65 + floor(r5 * 35))::int, round((36.5 + r6 * 2.7)::numeric, 1),
  (60 + floor(r7 * 45))::int, (1 + floor(r8 * 7))::int, (45 + floor(r9 * 50))::int);

-- edits: an addendum 1-5 days later, sometimes a second one
UPDATE note_plan SET
  add1 = (ARRAY[
    'Addendum: lab results normal, discussed with the patient by phone.',
    'Addendum: patient phoned, symptoms improving, no change to the plan.',
    'Addendum: results reviewed, no further action needed.',
    'Addendum: referred to hospital for further tests, letter given.',
    'Correction: patient reported a penicillin allergy after the visit; record updated.'])[1 + floor(r5 * 5)::int],
  t1 = date_trunc('second', written_at + interval '1 day' + r6 * interval '4 days')
WHERE status = 'completed' AND r2 < 0.04;

UPDATE note_plan SET
  add2 = 'Addendum: follow-up call done, patient well.',
  t2   = date_trunc('second', t1 + interval '1 day' + r7 * interval '2 days')
WHERE add1 IS NOT NULL AND r4 < 0.15;

UPDATE note_plan SET add2 = NULL, t2 = NULL FROM seed_params sp WHERE t2 > sp.t_now;
UPDATE note_plan SET add1 = NULL, t1 = NULL FROM seed_params sp WHERE t1 > sp.t_now;

INSERT INTO medical_notes (note_id, appointment_id, body, written_at, updated_at)
SELECT row_number() OVER (ORDER BY written_at, appt_id), appt_id,
       concat_ws(' ', base_body, add1, add2), written_at, coalesce(t2, t1)
FROM note_plan ORDER BY written_at, appt_id;

-- the data that the edit trigger saves: the text before each edit, by the author
INSERT INTO medical_note_versions (version_id, note_id, old_body, changed_at, changed_by)
SELECT row_number() OVER (ORDER BY v.changed_at, v.note_id), v.note_id, v.old_body, v.changed_at, v.db_user
FROM (
  SELECT n.note_id, np.base_body AS old_body, np.t1 AS changed_at, np.db_user
  FROM note_plan np JOIN medical_notes n ON n.appointment_id = np.appt_id WHERE np.t1 IS NOT NULL
  UNION ALL
  SELECT n.note_id, np.base_body || ' ' || np.add1, np.t2, np.db_user
  FROM note_plan np JOIN medical_notes n ON n.appointment_id = np.appt_id WHERE np.t2 IS NOT NULL
) v;


-- =====================================================================
-- 10. The identity counters continue after the seed IDs
-- =====================================================================
SELECT setval(pg_get_serial_sequence('medislot.doctors',               'doctor_id'),      (SELECT max(doctor_id)      FROM doctors));
SELECT setval(pg_get_serial_sequence('medislot.clinics',               'clinic_id'),      (SELECT max(clinic_id)      FROM clinics));
SELECT setval(pg_get_serial_sequence('medislot.patients',              'patient_id'),     (SELECT max(patient_id)     FROM patients));
SELECT setval(pg_get_serial_sequence('medislot.shifts',                'shift_id'),       (SELECT max(shift_id)       FROM shifts));
SELECT setval(pg_get_serial_sequence('medislot.appointments',          'appointment_id'), (SELECT max(appointment_id) FROM appointments));
SELECT setval(pg_get_serial_sequence('medislot.payments',              'payment_id'),     (SELECT max(payment_id)     FROM payments));
SELECT setval(pg_get_serial_sequence('medislot.medical_notes',         'note_id'),        (SELECT max(note_id)        FROM medical_notes));
SELECT setval(pg_get_serial_sequence('medislot.medical_note_versions', 'version_id'),     (SELECT max(version_id)     FROM medical_note_versions));

COMMIT;

ANALYZE medislot.doctors, medislot.clinics, medislot.patients, medislot.shifts, medislot.appointments,
        medislot.payments, medislot.medical_notes, medislot.medical_note_versions;


-- =====================================================================
-- 11. The loaded data: each scenario that the questions and the demo need
--     (each count must be much more than 0)
-- =====================================================================
SELECT scenario, n FROM (VALUES
  ( 1, 'clinics',                                  (SELECT count(*) FROM clinics)),
  ( 2, 'doctors (each with a db role)',            (SELECT count(*) FROM doctors d JOIN pg_roles r ON r.rolname = d.db_user)),
  ( 3, 'patients',                                 (SELECT count(*) FROM patients)),
  ( 4, 'shifts',                                   (SELECT count(*) FROM shifts)),
  ( 5, 'shifts in the next 30 days',               (SELECT count(*) FROM shifts WHERE starts_at > now())),
  ( 6, 'appointments',                             (SELECT count(*) FROM appointments)),
  ( 7, '  completed',                              (SELECT count(*) FROM appointments WHERE status = 'completed')),
  ( 8, '  no_show',                                (SELECT count(*) FROM appointments WHERE status = 'no_show')),
  ( 9, '  cancelled',                              (SELECT count(*) FROM appointments WHERE status = 'cancelled')),
  (10, '  booked, upcoming',                       (SELECT count(*) FROM appointments WHERE status = 'booked' AND starts_at > now())),
  (11, '  booked, started but not marked yet',     (SELECT count(*) FROM appointments WHERE status = 'booked' AND starts_at <= now())),
  (12, 'cancelled: patient_request',               (SELECT count(*) FROM appointments WHERE cancel_reason = 'patient_request')),
  (13, 'cancelled: doctor_unavailable',            (SELECT count(*) FROM appointments WHERE cancel_reason = 'doctor_unavailable')),
  (14, 'cancelled: other',                         (SELECT count(*) FROM appointments WHERE cancel_reason = 'other')),
  (15, 'rescheduled (has rescheduled_to_id)',      (SELECT count(*) FROM appointments WHERE rescheduled_to_id IS NOT NULL)),
  (16, 'reschedule chains A -> B -> C',            (SELECT count(*) FROM appointments a JOIN appointments b ON b.appointment_id = a.rescheduled_to_id
                                                     WHERE b.rescheduled_to_id IS NOT NULL)),
  (17, 'cancelled slots re-booked by someone else',(SELECT count(*) FROM appointments c JOIN appointments o
                                                     ON o.doctor_id = c.doctor_id AND o.starts_at = c.starts_at AND o.status <> 'cancelled'
                                                     WHERE c.status = 'cancelled')),
  (18, 'walk-ins (booked < 30 min before)',        (SELECT count(*) FROM appointments WHERE starts_at - booked_at < interval '30 minutes')),
  (19, 'booked at the old (lower) price',          (SELECT count(*) FROM appointments a JOIN appointment_types t USING (appointment_type_id)
                                                     WHERE a.price_thb < t.price_thb)),
  (20, 'payments: paid',                           (SELECT count(*) FROM payments WHERE status = 'paid')),
  (21, 'payments: failed attempts',                (SELECT count(*) FROM payments WHERE status = 'failed')),
  (22, 'payments: refunded',                       (SELECT count(*) FROM payments WHERE status = 'refunded')),
  (23, 'refunds in a later month than the payment',(SELECT count(*) FROM payments r JOIN payments p
                                                     ON p.appointment_id = r.appointment_id AND p.status = 'paid'
                                                     WHERE r.status = 'refunded'
                                                       AND date_trunc('month', r.paid_at AT TIME ZONE 'Asia/Bangkok')
                                                        <> date_trunc('month', p.paid_at AT TIME ZONE 'Asia/Bangkok'))),
  (24, 'payments whose Bangkok month <> UTC month',(SELECT count(*) FROM payments
                                                     WHERE date_trunc('month', paid_at AT TIME ZONE 'Asia/Bangkok')
                                                        <> date_trunc('month', paid_at AT TIME ZONE 'UTC'))),
  (25, 'completed visits with no paid row',        (SELECT count(*) FROM appointments a WHERE a.status = 'completed'
                                                     AND NOT EXISTS (SELECT 1 FROM payments p WHERE p.appointment_id = a.appointment_id AND p.status = 'paid'))),
  (26, 'medical notes',                            (SELECT count(*) FROM medical_notes)),
  (27, 'notes on no-shows',                        (SELECT count(*) FROM medical_notes n JOIN appointments a USING (appointment_id) WHERE a.status = 'no_show')),
  (28, 'edited notes (have versions)',             (SELECT count(DISTINCT note_id) FROM medical_note_versions)),
  (29, 'notes edited twice',                       (SELECT count(*) FROM (SELECT note_id FROM medical_note_versions GROUP BY note_id HAVING count(*) > 1) x)),
  (30, 'patients seen by 2+ doctors',              (SELECT count(*) FROM (SELECT patient_id FROM appointments WHERE status = 'completed'
                                                     GROUP BY patient_id HAVING count(DISTINCT doctor_id) > 1) x)),
  (31, 'head doctors'' appointments at other clinics',(SELECT count(*) FROM appointments a JOIN shifts s USING (shift_id)
                                                     JOIN clinics hc ON hc.head_doctor_id = a.doctor_id WHERE s.clinic_id <> hc.clinic_id)),
  (32, 'patients who never booked',                (SELECT count(*) FROM patients p WHERE NOT EXISTS (SELECT 1 FROM appointments a WHERE a.patient_id = p.patient_id))),
  (33, 'Q7: registered >12 months ago, no completed visit in 12 months',
                                                   (SELECT count(*) FROM patients p WHERE p.registered_at < now() - interval '12 months'
                                                     AND NOT EXISTS (SELECT 1 FROM appointments a WHERE a.patient_id = p.patient_id
                                                       AND a.status = 'completed' AND a.starts_at >= now() - interval '12 months'))),
  (34, '  of them: never booked at all',           (SELECT count(*) FROM patients p WHERE p.registered_at < now() - interval '12 months'
                                                     AND NOT EXISTS (SELECT 1 FROM appointments a WHERE a.patient_id = p.patient_id))),
  (35, '  of them: recent no-show/cancel only',    (SELECT count(*) FROM patients p WHERE p.registered_at < now() - interval '12 months'
                                                     AND EXISTS (SELECT 1 FROM appointments a WHERE a.patient_id = p.patient_id
                                                       AND a.status IN ('no_show', 'cancelled') AND a.starts_at >= now() - interval '12 months')
                                                     AND NOT EXISTS (SELECT 1 FROM appointments a WHERE a.patient_id = p.patient_id
                                                       AND a.status = 'completed' AND a.starts_at >= now() - interval '12 months'))),
  (36, 'patients without email',                   (SELECT count(*) FROM patients WHERE email IS NULL)),
  (37, 'patients sharing a phone number',          (SELECT count(*) FROM patients p WHERE EXISTS (SELECT 1 FROM patients q WHERE q.phone = p.phone AND q.patient_id <> p.patient_id))),
  (38, 'foreign phone numbers (not +66)',          (SELECT count(*) FROM patients WHERE phone NOT LIKE '+66%'))
) AS v(ord, scenario, n)
ORDER BY ord;
