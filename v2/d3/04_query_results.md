# D3. Query results and checks

Run: 15 Dec 2026 (Bangkok), PostgreSQL 17, seed with 44,732 appointments, with the D3 indexes. The full output is in `05_query_results.txt`.

We checked each result in 2 ways:

1. **Check query:** a second query in `03_queries.sql` calculates the same result with a different method. All 8 checks return `ok = t`.
2. **Hand check:** we looked at the rows and compared them with the data or with the scenario counts of the seed.

We also ran all queries without the indexes. The results were the same.

## Summary

| Q | Rows | Check query | Result of the check |
|---|---|---|---|
| Q1 | 35 free slots | Same slots without the function and without `&&` | 35 = 35, 0 different rows. ok |
| Q2 | 10 rows (1 future, 9 past) | All rows = future + past + cancelled future | 11 = 1 + 9 + 1. ok |
| Q3 | 558 doctor-months | Sum of doctor-months = direct count. One doctor-month by a subquery | 36,784 completed and 3,533 no-shows in both. ok |
| Q4 | 20 rows (top 3 of each clinic) | Sum of all cells = direct count in the period | 6,906 = 6,906. ok |
| Q5 | 114 clinic-months | Total = payments only (no joins) = booked prices of paid visits | 51,659,900.00 THB in all 3. ok |
| Q6 | Top 10 doctors | Real + reschedules = all cancelled, for each doctor. Sum = direct count | 2,673 = 2,673. ok |
| Q7 | 1,468 patients | The same set with `NOT EXISTS` | 1,468 = 1,468, 0 different rows. ok |
| Q8 | 3 types + total | Average = sum / count = weighted average of the types | 6.7569 days in all 3. ok |

## Q1. Free slots: doctor 7, 17 Dec 2026, consultation

35 free slots. The doctor has 2 shifts on this day, at 2 clinics:

| Shift | Free slots |
|---|---|
| 08:00–12:00, MediSlot Sukhumvit | 08:00 … 09:00, 09:30 … 11:45 (15 slots; 09:15 is booked) |
| 14:00–20:00, MediSlot Silom | 14:00 … 17:45, 18:30, 18:45, 19:15, 19:45 (20 slots) |

**Hand check:** the 2 shifts have 16 + 24 = 40 possible start times. 40 − 35 = 5 times are not free: 09:15 in the morning, and 18:00, 18:15, 19:00, 19:30 in the evening. The data has 1 booking in the morning shift and 3 bookings in the evening shift. One of the evening bookings is a 30-minute check-up (18:00–18:30), so it blocks 2 slots. 1 + 2 + 1 + 1 = 5. A procedure at 17:00–18:00 was cancelled, so the slots 17:00–17:45 are free again.

## Q2. Visits of patient 4208

| List | Start (Bangkok) | Clinic | Doctor | Type | Status | Price |
|---|---|---|---|---|---|---|
| future | 2026-12-21 13:15 | Silom | Dr Duangjai Kaewmanee | consultation | booked | 800.00 |
| past | 2026-10-23 14:45 | Silom | Dr Ratchanee Panyadee | procedure | completed | 4,500.00 |
| past | 2026-07-10 14:15 | Silom | Dr Siriporn Chaiyaporn | consultation | completed | 800.00 |
| past | … 5 more completed visits … | | | | | |
| past | 2025-08-04 09:45 | Silom | Dr Siriporn Chaiyaporn | checkup | completed | 1,300.00 |
| past | 2025-06-27 09:00 | Silom | Dr Ratchanee Panyadee | checkup | cancelled | 1,300.00 |

**Hand check:** visits before the price change show the old prices (700 and 1,300 THB). The patient has 1 cancelled future appointment. It is in neither list, as D1 says.

## Q3. No-show rate (first rows of the latest month)

| Doctor | Month | Completed | No-shows | Rate |
|---|---|---|---|---|
| Dr Nattaya Phromma | 2026-12 | 25 | 8 | 24.2% |
| Dr Chutima Kongkaew | 2026-12 | 16 | 5 | 23.8% |
| Dr Lalita Wongchai | 2026-12 | 45 | 12 | 21.1% |

**Hand check:** 8 / (25 + 8) = 0.242. Note that December 2026 has only 15 days of data, so its counts are small. The rate of all months together is 3,533 / (36,784 + 3,533) = 8.8%. This agrees with the D1 assumption of ~8% no-shows.

## Q4. Busiest hours (last 12 full weeks, top 3 of each clinic)

| Clinic | Busiest | Count | Average each week |
|---|---|---|---|
| Ari | Mon 08:00 | 53 | 4.4 |
| Bang Na | Mon 08:00 | 52 | 4.3 |
| Ratchada | Mon 08:00 | 52 | 4.3 |
| Silom | Mon 08:00 | 58 | 4.8 |
| Sukhumvit | **Fri 08:00** | 60 | 5.0 |
| Thonburi | Mon 09:00 and Mon 14:00 (equal) | 43 | 3.6 |

**Hand check:** Monday 08:00 is the peak at 4 of 6 clinics, as D1 says. Sukhumvit has its peak on Friday. Thonburi has 2 hours with the same rank (rank 1), and `rank()` shows both. So each clinic has its own peak. A total for the network hides this.

## Q5. Revenue (latest 2 months)

| Clinic | Month | Paid | Refunded | Net (THB) |
|---|---|---|---|---|
| Sukhumvit | 2026-11 | 583,700.00 | 3,200.00 | 580,500.00 |
| Silom | 2026-11 | 592,600.00 | 9,200.00 | 583,400.00 |
| Ari | 2026-11 | 530,400.00 | 1,600.00 | 528,800.00 |
| Thonburi | 2026-11 | 515,700.00 | 3,200.00 | 512,500.00 |
| Bang Na | 2026-11 | 497,900.00 | 3,900.00 | 494,000.00 |
| Ratchada | 2026-11 | 437,600.00 | 3,900.00 | 433,700.00 |

(December has only 15 days. The full list is in `05_query_results.txt`.)

**Hand check:** each refund row has the price of one visit (800, 1,500, 4,500 THB, or an old price of 700, 1,300, 4,000 THB). We counted 0 refund rows with a different amount. 139 payment rows are in a different month in UTC. A query that groups by the UTC month gives wrong totals for these months.

## Q6. Most cancellations (last 12 months, top 3 of 10)

| Doctor | Real | Patient | Doctor | Other | Reschedules | All cancelled | Share |
|---|---|---|---|---|---|---|---|
| Dr Chalermchai Inthanon | 82 | 66 | 3 | 13 | 33 | 115 | 8.9% |
| Dr Wichai Thongdee | 77 | 65 | 1 | 11 | 39 | 116 | 9.2% |
| Dr James Whitfield | 77 | 58 | 8 | 11 | 38 | 115 | 8.8% |

**Hand check:** 66 + 3 + 13 = 82, and 82 + 33 = 115. Dr Kittipong Jaroensuk (rank 5) has more cancelled appointments in total (116) but fewer real cancellations (72). This shows why we count the reschedules in a separate column.

## Q7. Patients with no visit in the last 12 months

1,468 patients:

- 636 patients have no completed visit at all. 439 of them never booked.
- 832 patients had their last visit more than 12 months ago.

**Hand check:** the seed scenario count "Q7: registered >12 months ago, no completed visit in 12 months" is also 1,468. The query uses `LEFT JOIN`, so it finds patients without appointments. An `INNER JOIN` loses the 439 patients who never booked.

## Q8. Waiting time (completed visits)

| Type | Visits | Average wait (days) | Median wait (days) | Walk-ins |
|---|---|---|---|---|
| checkup | 10,596 | 6.33 | 2.57 | 11.1% |
| consultation | 21,259 | 6.50 | 2.51 | 11.2% |
| procedure | 4,929 | 8.79 | 4.94 | 0.1% |
| **all types** | **36,784** | **6.76** | **2.70** | **9.7%** |

**Hand check:** procedures have a longer wait and almost no walk-ins, as the seed plans them. The average (6.76) is much higher than the median (2.70), because some bookings are weeks before the visit. So we show both values.
