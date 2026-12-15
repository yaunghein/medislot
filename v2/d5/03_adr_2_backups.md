# D5. ADR-2: Backups and recovery: lose ≤ 5 minutes, recover in ≤ 1 hour

## Context

How much data can we lose (RPO), and how long can we be down (RTO)? If we lose one day, we lose ~400 bookings that we cannot make again. The free slots of these bookings can then get a second booking. At the peak, we write ~1 booking each minute.

## Options considered

| Option | Pros | Cons |
|---|---|---|
| 1. Nightly `pg_dump` only | Simple. One file | RPO 24 hours: up to ~400 bookings lost |
| **2. Nightly base backup + WAL archive every 5 minutes** | RPO 5 minutes (~5 bookings). Restore to each minute of the day. A few GB of storage | Two jobs to operate. Restore takes more steps |
| 3. Hot standby, or a WAL archive every second | RPO ~1 second | A second server, or one 16 MB WAL file for each second (86,400 files each day), to protect ~5 bookings |

## Decision

**Option 2.**

- A nightly **base backup** (`pg_basebackup`). This is a physical copy, and PostgreSQL can replay WAL on it. A `pg_dump` file cannot do this. We keep 7 base backups.
- The **WAL archive** gets a new file at least every 5 minutes (`archive_timeout = 300`). We keep the WAL files since the oldest base backup.
- The backups are on separate storage, not on the database server.
- **RTO ≤ 1 hour:** the database is less than 2 GB, so a restore takes minutes.

## Consequences

- **Easier:** we can undo a wrong `UPDATE` to the minute before it (point-in-time recovery).
- **Harder:** two jobs to operate. Old days can only be restored to their nightly copy plus WAL.
- **Operate:** our team does a test restore every 3 months ("a backup that you never restored is a hope", S12). The clinics print the schedule of the next day each evening, so they can work on paper for 1 hour.
- **Note about the host:** Supabase makes daily backups. Point-in-time recovery (PITR) is often a paid add-on (S12). We must check the plan. Without PITR, the RPO is 24 hours.
- **Revisit when:** the bookings increase ~15 times, or the clinics take bookings at night. Then a hot standby is worth its cost.
