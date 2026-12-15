# Data (D3)

`seed.sql` fills the `medislot` schema with realistic test data. Run it **after** `schema/schema.sql`, as the
schema owner (postgres locally or on Supabase). It runs as one transaction in about 20 seconds, empties the
tables first, and can be re-run.

## What it creates

| Table | Rows (approx.) | Notes |
|---|---|---|
| clinics | 6 | Sukhumvit, Silom, Ari, Ratchada, Bang Na, Thonburi; each head doctor is one of the clinic's own doctors |
| doctors | 31 | one database role each (`dr_somchai_r`, ...), member of `doctor_role`; the current user is granted every role so `SET ROLE` works |
| patients | 9,000 | Thai and foreign names, E.164 phones (Thai mobile, Bangkok landline, +44 / +1 / +49 / +81 / +86), children share a parent's phone, ~35% without email, some mixed-case emails |
| shifts | ~14,000 | 18 months back to 30 days ahead; weekly pattern per doctor, second clinic two days a week, lunch break = two shifts, Saturdays, Sundays at 2 clinics, leave |
| appointments | ~45,000 | inserted as `booked`, then cancelled / completed / no_show by `UPDATE` (the status trigger requires it) |
| payments | ~36,000 | paid, failed attempts, refunds; the trigger sets every amount |
| medical_notes | ~33,000 | written by the appointment's doctor; ~1,300 edited, with the old text in `medical_note_versions` |

## Dates are relative to today

Everything is placed around the day the script runs (Bangkok time), because the status trigger only lets an
appointment become `completed` / `no_show` after it starts. `setseed()` makes two runs on the same day identical.

## Scenarios built in (for the 8 questions and the demo)

- **Q1 free slots:** the next days are partly booked (fuller the closer they are), cancelled slots count as free.
- **Q2 visits:** upcoming booked appointments and past visits of every status.
- **Q3 no-show rate:** differs by clinic (Thonburi highest), doctor, lead time and type; a doctor who joined
  8 months ago, one who left 2.5 months ago, one who starts next week.
- **Q4 busiest hours:** Monday 08:00-09:00 is the peak (as in D1), quiet early afternoon, small Sunday.
- **Q5 revenue:** list prices rose ~11 months ago and older bookings keep the old price (700 / 1,300 / 4,000 THB);
  failed card attempts; refunds, some in a later month; insurance settled overnight (01:00-03:00 Bangkok, so the
  UTC month is wrong for payments on the 1st); a few completed visits not paid yet.
- **Q6 cancellations:** patient request / doctor unavailable (sick days cancel a doctor's whole day) / other;
  ~1,300 reschedules linked with `rescheduled_to_id`, including chains A -> B -> C; cancelled slots re-booked by
  another patient.
- **Q7 inactive patients:** patients who never booked (registered long ago, and recently, which must *not* count),
  patients who stopped coming over 12 months ago, patients whose recent appointments are only no-shows or cancellations.
- **Q8 waiting time:** walk-ins (about 0), same-day, days ahead; procedures planned further ahead.
- **Security:** patients seen by several doctors (shared notes), head doctors working shifts at other clinics,
  notes on no-shows, edited notes with history, a new doctor who already sees the notes of patients booked with them.

The last query of `seed.sql` prints a count for each scenario.

Scale: about 80 appointments a day. D1 sizes the real system at about 400 a day; to get more rows, raise
`busy_knob` in section 0 of `seed.sql`.
