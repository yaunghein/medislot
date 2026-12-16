# D2. Normal form

The schema is in third normal form (3NF). We copy 3 columns on purpose. Each copy has a reason. Each copy also has a control that keeps it correct.

## 1. The 3 rules of 3NF

1. **1NF:** each column holds one value. A column does not hold a list.
2. **2NF:** each non-key column depends on the full key. All our keys have one column, so 2NF is always true.
3. **3NF:** a non-key column does not depend on a different non-key column. This type of dependency has the name "transitive dependency".

## 2. Functional dependencies

| Table | Dependencies |
|---|---|
| `clinics` | `clinic_id → name, district, head_doctor_id` |
| `doctors` | `doctor_id → full_name, specialty, license_no, db_user` |
| `patients` | `patient_id → full_name, phone, email, date_of_birth, registered_at` |
| `appointment_types` | `appointment_type_id → type_code, duration_min, price_thb` |
| `shifts` | `shift_id → doctor_id, clinic_id, starts_at, ends_at` |
| `appointments` | `appointment_id → patient_id, shift_id, doctor_id, appointment_type_id, starts_at, ends_at, price_thb, booked_at, status, cancelled_at, cancel_reason, rescheduled_to_id` |
| `medical_notes` | `note_id → appointment_id, body, written_at, updated_at` |
| `medical_note_versions` | `version_id → note_id, old_body, changed_at, changed_by` |
| `payments` | `payment_id → appointment_id, method, amount_thb, status, paid_at` |

Some columns are also keys: `license_no`, `db_user`, `lower(email)`, `type_code` and the clinic `name`. A dependency on a key does not break 3NF.

## 3. Data that is not in `appointments`

| Data | Source | Reason |
|---|---|---|
| Clinic | `shift_id → clinic_id` | The chain `appointment_id → shift_id → clinic_id` is transitive. A copy of the clinic can be different from the shift. |
| Patient name and phone | `patients` | The same name in many rows needs many updates for one change. |
| Duration | `appointment_types` | Each type has one duration. |
| Amount paid | `payments` | One appointment can have many money events. |

## 4. Columns that we copy on purpose (3 columns)

| Column | Source | Reason | Control |
|---|---|---|---|
| `appointments.doctor_id` | `shifts.doctor_id` | The `EXCLUDE` constraint can use only columns in the same row. It must have the doctor. | The composite FK `(shift_id, doctor_id)` stops a wrong doctor (test 7). |
| `appointments.ends_at` | `starts_at` + type duration | The `EXCLUDE` constraint must have the full time range in the same row. | The trigger calculates the value for each insert and update. No role can send it. |
| `appointments.price_thb` | Not a copy. It is the price at the time of the booking. | List prices change. Old bookings keep their old price. S03 uses the same method for `unit_price`. | The trigger sets the value at insert. No role can send it or change it. |

`payments.amount_thb` has the same reason as `price_thb`. It is the amount of one money event. The trigger sets it, so it agrees with the booking (test 53).

## 5. Data that we do not store

- **Opening hours.** The shifts show when a clinic works. Refer to `../d1/04_assumptions.md`.
- **Totals** (revenue, no-show rate, counts). The D3 queries calculate them. The data is small (~400 new rows each weekday), so the calculation is fast.
- **A separate table for visits.** A visit is an appointment with the status `completed`.
