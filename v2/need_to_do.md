# MediSlot: what we must do, and what we must know

Team: **Yan** and **Minnie**.
Submit: **Thu 17 Dec 2026, 17:00**. Defence: **Fri 18 Dec 2026**.

## 1. Status

| Deliverable | Status |
|---|---|
| D1 Requirements | Complete |
| D2 Schema | Complete. 79 of 79 tests pass |
| D3 Data and queries | Complete. All 8 checks are true |
| D4 Critical write | Complete. 20 sessions book one slot: 1 succeeds, 19 fail |
| D5 ADR | Complete |
| D6 AI log | Complete (17 entries). Entry 9 needs a check (task 1) |
| D7 Slides | Draft script only. We make the slides together |

We ran all files in order on a new, empty PostgreSQL 17 database. All steps passed.

## 2. Tasks

| # | Task | Who | Done |
|---|---|---|---|
| 1 | Check D6 entry 9 (`d6/01_ai_log.md`). The prompt and the "46 s" lock time come from the comments in the v1 migration file. Correct them if they are wrong. Then remove the note in italics. | Yan + Minnie | [ ] |
| 2 | Test on Supabase. Run the files in the order of `README.md`. Enable `btree_gist` first (Database → Extensions). | Yan | [ ] |
| 3 | Approve the changes from v1 (refer to section 4). | Yan + Minnie | [ ] |
| 4 | Read the AI log. Each member must be able to explain each entry. | Yan + Minnie | [ ] |
| 5 | Practise the answers in `d7/02_defence_questions.md` aloud. | Yan + Minnie | [ ] |
| 6 | Make the slides from `d7/01_slide_script.md` (maximum 12 slides). | Yan + Minnie | [ ] |
| 7 | Practise the live demo two times: the queries (slide 7) and the two sessions (slide 10). | Yan + Minnie | [ ] |
| 8 | Submit the folder before Thu 17 Dec, 17:00. | Yan | [ ] |
| 9 | On the morning of the defence, run the schema, the seed and the indexes again (section 5). | Yan | [ ] |

## 3. Speaker plan for 2 members (proposal)

The brief says that each member speaks. The draft script has "Speaker 1–4". With 2 members, we can use this plan:

| Part | Slides | Speaker | Time |
|---|---|---|---|
| Case, requirements, numbers | 1–3 | Yan | 2:00 |
| Schema, rules, 3NF, tests | 4–6 | Minnie | 4:00 |
| Live query demo, indexes | 7–8 | Yan | 3:00 |
| Critical write, live two-session demo | 9–10 | Minnie | 3:00 |
| Twist (notes access) | 11 | Minnie | 1:30 |
| ADR and AI use | 12 | Yan | 1:30 |
| **Total** | 12 | | **15:00** |

Each member speaks for about 7–8 minutes. In the individual questions, each member can get a question about **any** part. So each member must also know the parts of the other member.

## 4. Changes from v1 (we must both agree)

| Change | Where | Reason |
|---|---|---|
| `free_slots()` shows only times in the future | D2 schema | D1 Q1 says "in the future". The v1 function gave 30 free slots for yesterday |
| A doctor cannot write a note on a cancelled appointment | D2 schema | A cancelled appointment has no visit |
| The trigger functions have a fixed `search_path` | D2 schema | Without it, a real application cannot book (D6 entry 13) |
| Q4 groups by weekday and hour | D1, D3 | Without the weekday, the query cannot show the Monday peak |
| Q8 counts only completed visits | D1, D3 | D1 defines a visit as a completed appointment |
| Size estimate ~0.25 GB each year (v1: 60 MB) | D1, D5 | v1 did not include the medical notes. ~400 appointments each weekday, ~80 each weekend day (~115,000 each year) |
| ~30 shifts each day (v1: ~60) | D1 | The seed makes ~25 each day |
| New numbers: response time targets, 5-year retention, PDPA | D1 | These are our assumptions. We must agree with them |

## 5. What we must know

### The seed data depends on the date

- `d3/02_seed.sql` makes dates relative to the day of the run. So the numbers change from day to day.
- The numbers in our documents are from **16 Dec 2026** (`busy_knob = 2.6`, 182,147 appointments). On a different day, the results are similar, but not equal.
- **On the morning of the defence:** run `d2/04_schema.sql`, `d3/02_seed.sql`, `d3/06_indexes.sql`. The seed now takes ~2 minutes (longer on the Supabase free plan). On Supabase, run `SET statement_timeout = 0;` first in the same session. Then run `d2/09_schema_tests.sql` (must show 79 passed, 0 failed) and `d3/03_queries.sql` (all 8 checks must be `ok = t`).

### The live demo of the critical write

- DBeaver needs 2 SQL editors on **separate connections**, both in **manual commit** mode.
- Follow `d4/03_two_session_live_demo.sql`. Find a free slot first (block 0).
- If the demo fails, show the backup slide with the output of `d4/05_test_output.txt`.

### The 3 facts to remember

1. **Critical write:** one `EXCLUDE` constraint. The second session waits, then gets error `23P01`. No lock in the application.
2. **Twist:** separate table + `GRANT` + row-level security + one database role for each doctor. The owner ignores RLS, so nobody uses the owner account for daily work.
3. **ADR-1:** PostgreSQL alone. Our numbers are small (0.02 writes each second). A second store holds copies outside our rules.

### The best AI examples for the defence

- **Entry 13:** our D4 concurrency test found that the AI-written triggers worked only with `SET search_path`.
- **Entry 16:** we removed the double-booking constraint, and 5 tests failed. This shows that our tests really test the rules.

### Grading risks (from the brief)

| Risk | Deduction | Our status |
|---|---|---|
| `schema.sql` does not run on an empty database | −10 | It runs on PostgreSQL 17. Test on Supabase (task 2) |
| A wrong or missing result for one of the 8 questions | −5 each | All 8 have a result and a check |
| Late submission | −5 for each 12 hours | Submit before Thu 17:00 (task 8) |
| A member cannot explain the work | −15 (individual) | Tasks 4, 5, 7 |

**Note:** the brief says "teams of 3–4". Our team has 2 members. If the instructor asks, say that this is our assigned team.
