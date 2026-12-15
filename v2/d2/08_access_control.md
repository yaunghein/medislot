# D2. Access control: who can read the medical notes

**The twist:** medical notes are free text and sensitive. Who can read them? How does the design limit access?

**Our answer:** the database itself controls access. A bug in the application cannot show a note to the wrong person.

## 1. Who can read and change the notes

| Person | Read a note | Write a note | Edit a note |
|---|---|---|---|
| Doctor who treats the patient | Yes, all notes of that patient | Only on own appointments that are not cancelled | Only own notes |
| Head doctor of the clinic | Yes, all notes of appointments at own clinic | Only on own appointments | Only own notes |
| Other doctors | No | No | No |
| Patient (through the app) | Only own notes | No | No |
| Receptionist | No (permission denied) | No | No |
| Analyst | No (permission denied) | No | No |

"Treats the patient" means: the doctor has an appointment with the patient that is not cancelled. A future appointment also counts. The doctor must read the history before the visit.

## 2. Three layers of protection

| Layer | Method | Effect |
|---|---|---|
| 1. Separate table | The notes are in `medical_notes`, not in `appointments` | We can lock the notes table alone. A user who reads appointments does not see notes. |
| 2. `GRANT` for each role | Reception and analysts get no rights on `medical_notes` | They get "permission denied" (tests 43, 44). |
| 3. Row-level security (RLS) | A policy checks each row for the current user | A doctor sees only the rows of own patients (tests 32–37). |

## 3. How the database knows the doctor

1. Each doctor has a PostgreSQL role. `doctors.db_user` holds the name of the role.
2. Each doctor role is a member of `doctor_role`. `doctor_role` has the rights.
3. The function `current_doctor_id()` finds the doctor where `db_user = current_user`.
4. The RLS policies use `current_doctor_id()`.

A doctor cannot act as a different doctor. PostgreSQL sets `current_user` at login. The application cannot change it.

## 4. How the database knows the patient

1. Patients do not connect to the database. The app connects as `patient_app_role`.
2. After the patient logs in to the app, the app sets `app.patient_id` in the session.
3. The function `current_patient_id()` reads this value.
4. The RLS policies show only the rows of this patient. If the value is not set, the app sees no rows (test 77).

**Risk:** the app must set the correct `app.patient_id`. The app server must check the patient login before it sets the value.

## 5. The roles

| Role | Rights |
|---|---|
| `doctor_role` | Reads clinics, doctors, types, shifts, appointments and patients. Changes the status of own appointments. Writes and edits own notes. No rights on payments. |
| `reception_role` | Reads and changes patients. Books and cancels appointments. Records payments. No rights on notes. |
| `analyst_role` | Reads appointments and payments. Reads only `patient_id` and `registered_at` of patients. No rights on notes. |
| `patient_app_role` | Reads own patient row, own appointments, own payments and own notes. Books and cancels own appointments. |
| Owner (administrator) | All rights. Makes clinics, doctors, shifts and roles. |

No role has `DELETE` on any table.

## 6. The RLS policies on notes

| Policy | Action | Rule |
|---|---|---|
| `doctor_reads_own_patients` | SELECT | The doctor has an active appointment with the patient of the note. |
| `head_doctor_reads_clinic_notes` | SELECT | The note's appointment is at the clinic of this head doctor. |
| `doctor_writes_own_appointments` | INSERT | The appointment belongs to this doctor and is not cancelled. |
| `doctor_edits_own_notes` | UPDATE | The appointment of the note belongs to this doctor (the author). |
| `patient_app_reads_own_notes` | SELECT | The appointment of the note belongs to the app's patient. |

## 7. The edit history

1. The author edits a note.
2. The trigger `medical_notes_keep_version` copies the old text into `medical_note_versions`.
3. The database sets `changed_by` to the login of the author. Nobody can type it.
4. Doctors can add a row to the history, but they cannot read the history (test 40).
5. An RLS policy accepts a history row only if it is the current text of the note. So a doctor cannot add a fake entry (test 41).

The trigger runs with the rights of the editor, not of the owner. So `changed_by` records the real editor (test 39). D6 entry 4 explains this error in v1.

## 8. Other personal data

| Data | Protection |
|---|---|
| Patient name, phone, email, date of birth | Analysts get a column `GRANT` for only `patient_id` and `registered_at` (test 45). The app sees only its own patient row. |
| Doctor licence number and login | The app reads only `doctor_id`, `full_name` and `specialty` (test 68). |
| Who booked a slot | `free_slots()` returns only times and the clinic. It does not return patient data. |

## 9. Limits

- **The owner and superusers ignore RLS.** Nobody must use the owner account for daily work. On Supabase, the `postgres` user is the owner.
- **Readers with access to backups** can read all data. Backups need the same protection as the database.
- **A doctor who leaves** keeps the database role until the administrator removes the `LOGIN` right. The data stays, because nobody deletes data.
- **Referrals:** a new doctor cannot read the notes before the first booking with the patient. If the clinics need this, we must add a referral rule.
