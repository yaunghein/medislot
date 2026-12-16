# D3. Query results and checks

Run: 16 Dec 2026 (Bangkok), PostgreSQL 17, seed with 182,147 appointments (`busy_knob = 2.6`), with the D3 indexes. The full output is in `05_query_results.txt`.

We checked each result in 2 ways:

1. **Check query:** a second query in `03_queries.sql` calculates the same result with a different method. All 8 checks return `ok = t`.
2. **Hand check:** we looked at the rows and compared them with the data or with the scenario counts of the seed.

We also ran all queries without the indexes. The results were the same.

## Summary

| Q | Rows | Check query | Result of the check |
|---|---|---|---|
| Q1 | 17 free slots | Same slots without the function and without `&&` | 17 = 17, 0 different rows. ok |
| Q2 | 32 rows (0 future, 32 past) | All rows = future + past + cancelled future | 32 = 0 + 32 + 0. ok |
| Q3 | 558 doctor-months | Sum of doctor-months = direct count. One doctor-month by a subquery | 148,881 completed and 14,421 no-shows in both. ok |
| Q4 | 19 rows (top 3 of each clinic) | Sum of all cells = direct count in the period | 25,583 = 25,583. ok |
| Q5 | 114 clinic-months | Total = payments only (no joins) = booked prices of paid visits | 207,737,300.00 THB in all 3. ok |
| Q6 | Top 10 doctors | Real + reschedules = all cancelled, for each doctor. Sum = direct count | 11,009 = 11,009. ok |
| Q7 | 1,315 patients | The same set with `NOT EXISTS` | 1,315 = 1,315, 0 different rows. ok |
| Q8 | 3 types + total | Average = sum / count = weighted average of the types | 6.7271 days in all 3. ok |

## Q1. Free slots: doctor 7, 18 Dec 2026, consultation

17 free slots. The doctor has 1 shift on this day: 08:00–16:00 at MediSlot Sukhumvit.

| Free slots |
|---|
| 09:00, 09:15, 09:45 … 10:45, 12:15 … 13:45, 15:00, 15:15, 15:45 |

**Hand check:** the shift has 32 possible start times (08:00 … 15:45). 32 − 17 = 15 times are not free. The data has 7 bookings on this day:

| Booking | Slots that it blocks |
|---|---|
| 08:00–08:30 check-up, 08:30–09:00 check-up | 4 |
| 09:30 consultation, 11:00 consultation, 15:30 consultation | 3 |
| 11:15–12:15 procedure | 4 |
| 14:00–15:00 procedure | 4 |

4 + 3 + 4 + 4 = 15. A procedure at 12:15–13:15 was cancelled, so the slots 12:15–13:00 are free again.

## Q2. Visits of patient 4208

| List | Start (Bangkok) | Clinic | Doctor | Type | Status | Price |
|---|---|---|---|---|---|---|
| past | 2026-12-14 14:45 | Thonburi | Dr Lalita Wongchai | consultation | completed | 800.00 |
| past | 2026-11-18 12:30 | Thonburi | Dr Arthit Pholsena | consultation | completed | 800.00 |
| past | 2026-10-22 13:15 | Sukhumvit | Dr James Whitfield | checkup | completed | 1,500.00 |
| past | … 26 more rows … | | | | | |
| past | 2026-01-08 17:30 | Thonburi | Dr Prasert Boonmee | consultation | completed | 700.00 |
| past | 2025-07-18 10:00 | Thonburi | Dr Nattaya Phromma | consultation | completed | 700.00 |
| past | 2025-07-15 09:30 | Thonburi | Dr Arthit Pholsena | consultation | completed | 700.00 |

**Hand check:** the patient has 27 completed visits, 2 no-shows and 3 past cancelled appointments. The patient has no future booking now, so the future list is empty. Visits before the price change show the old prices (700, 1,300 and 4,000 THB). The visit on 8 Jan 2026 is after the price change, but it has 700 THB. The patient booked it before the change, so it keeps the old price.

## Q3. No-show rate (first rows of the latest month)

| Doctor | Month | Completed | No-shows | Rate |
|---|---|---|---|---|
| Dr Busaba Wattana | 2026-12 | 57 | 9 | 13.6% |
| Dr Chutima Kongkaew | 2026-12 | 67 | 10 | 13.0% |
| Dr Sasithorn Boonyarat | 2026-12 | 148 | 22 | 12.9% |

**Hand check:** 9 / (57 + 9) = 0.136. Note that December 2026 has only 16 days of data, so its counts are small. The rate of all months together is 14,421 / (148,881 + 14,421) = 8.8%. This agrees with the D1 assumption of ~8% no-shows.

## Q4. Busiest hours (last 12 full weeks, top 3 of each clinic)

| Clinic | Busiest | Count | Average each week |
|---|---|---|---|
| Ari | Wed 14:00 | 130 | 10.8 |
| Bang Na | Mon 14:00 | 156 | 13.0 |
| Ratchada | Wed 08:00 | 112 | 9.3 |
| Silom | Fri 15:00 | 136 | 11.3 |
| Sukhumvit | Fri 08:00 | 128 | 10.7 |
| Thonburi | Mon 14:00 and Mon 15:00 (equal) | 170 | 14.2 |

**Hand check:** at this load the doctors are nearly full on weekdays. So most peaks are at 14:00–16:00, when the `full` shift (08:00–16:00) and the `late` shift (12:00–20:00) are both at work. Monday is still the busiest day of the week (6,588 appointments in the 12 weeks, Sunday has 373). Thonburi has 2 hours with the same rank (rank 1), and `rank()` shows both. Ratchada has 2 hours at rank 3, so the result has 19 rows, not 18. Each clinic has its own peak. A total for the network hides this.

## Q5. Revenue (November 2026)

| Clinic | Month | Paid | Refunded | Net (THB) |
|---|---|---|---|---|
| Thonburi | 2026-11 | 2,206,600.00 | 12,500.00 | 2,194,100.00 |
| Silom | 2026-11 | 2,093,200.00 | 14,000.00 | 2,079,200.00 |
| Ari | 2026-11 | 2,024,900.00 | 15,500.00 | 2,009,400.00 |
| Bang Na | 2026-11 | 1,977,300.00 | 23,000.00 | 1,954,300.00 |
| Sukhumvit | 2026-11 | 1,916,900.00 | 22,600.00 | 1,894,300.00 |
| Ratchada | 2026-11 | 1,782,600.00 | 7,700.00 | 1,774,900.00 |

(December has only 16 days. The full list is in `05_query_results.txt`.)

**Hand check:** each refund row has the price of one visit (800, 1,500, 4,500 THB, or an old price of 700, 1,300, 4,000 THB). We counted 0 refund rows with a different amount. 480 payment rows are in a different month in UTC. A query that groups by the UTC month gives wrong totals for these months.

## Q6. Most cancellations (last 12 months, top 3 of 10)

| Doctor | Real | Patient | Doctor | Other | Reschedules | All cancelled | Share |
|---|---|---|---|---|---|---|---|
| Dr Teerapat Limsakul | 286 | 233 | 22 | 31 | 110 | 396 | 9.0% |
| Dr Wanida Sombat | 281 | 223 | 17 | 41 | 122 | 403 | 9.6% |
| Dr Chalermchai Inthanon | 273 | 200 | 38 | 35 | 171 | 444 | 10.0% |

**Hand check:** 233 + 22 + 31 = 286, and 286 + 110 = 396. Dr Chalermchai Inthanon (rank 3) has more cancelled appointments in total (444) than rank 1 (396), but fewer real cancellations (273). This shows why we count the reschedules in a separate column.

## Q7. Patients with no visit in the last 12 months

1,315 patients:

- 432 patients have no completed visit at all. 293 of them never booked.
- 883 patients had their last visit more than 12 months ago.

**Hand check:** the seed scenario count "Q7: registered >12 months ago, no completed visit in 12 months" is also 1,315. The query uses `LEFT JOIN`, so it finds patients without appointments. An `INNER JOIN` loses the 293 patients who never booked.

## Q8. Waiting time (completed visits)

| Type | Visits | Average wait (days) | Median wait (days) | Walk-ins |
|---|---|---|---|---|
| checkup | 41,843 | 6.44 | 2.52 | 11.1% |
| consultation | 87,175 | 6.41 | 2.51 | 11.0% |
| procedure | 19,863 | 8.73 | 4.96 | 0.1% |
| **all types** | **148,881** | **6.73** | **2.69** | **9.6%** |

**Hand check:** procedures have a longer wait and almost no walk-ins, as the seed plans them. The average (6.73) is much higher than the median (2.69), because some bookings are weeks before the visit. So we show both values.
