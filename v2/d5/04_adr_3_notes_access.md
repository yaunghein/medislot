# D5. ADR-3: Access to medical notes: separate table + GRANT + RLS + one role for each doctor

## Context

The twist: medical notes are free text and sensitive (Thai PDPA: health data is sensitive personal data). Doctors who treat the patient and the head doctor of the clinic read the notes. Only the author edits a note. The patient reads own notes. Reception and analysts never read notes.

## Options considered

| Option | Pros | Cons |
|---|---|---|
| 1. Note column in `appointments` | Simple | Each user who reads appointments also reads the notes |
| 2. Separate table + `GRANT` for each role | Stops reception and analysts | Each doctor reads all notes of all patients |
| **3. Separate table + `GRANT` + RLS + one database role for each doctor** | Each doctor sees only the notes of own patients. PostgreSQL knows the real login, so a doctor cannot act as a different doctor | One database role for each doctor. More policies to test |
| 4. Checks only in the application | Simple database | One bug in the application shows all notes. Reports and SQL tools ignore the check |

## Decision

**Option 3.** Only this option enforces "treating doctor only" inside the database. The edit history (`medical_note_versions`) keeps each old text, and no role can delete. D2 tests 28–44, 73, 74 and 79 show each rule.

## Consequences

- **Easier:** the rules hold also if the application has a bug, or if somebody uses a SQL tool.
- **Harder:** the administrator makes a database role for each new doctor, and removes `LOGIN` when a doctor leaves. The patient app must set `app.patient_id` correctly after the login.
- **Operate:** nobody uses the owner account for daily work, because the owner ignores RLS. The backups contain all notes, so they need the same protection as the database.
- **Revisit when:** the clinics need referrals (a new doctor reads the notes before the first booking). Or a patient wants to share notes with a different clinic.
