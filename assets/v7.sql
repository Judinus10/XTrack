CREATE TABLE IF NOT EXISTS body_measurements(
  id INTEGER PRIMARY KEY,
  day TEXT NOT NULL UNIQUE,
  chest REAL,
  waist REAL,
  left_arm REAL,
  right_arm REAL,
  shoulder REAL,
  thigh REAL
);
INSERT OR IGNORE INTO habit_schedules(habit,day,days)
SELECT id,start,days FROM habits;
DROP VIEW IF EXISTS ledger_entries;
CREATE VIEW IF NOT EXISTS ledger_entries AS
SELECT id AS tx,day,account AS account_id,
  CASE WHEN kind='Income' THEN amount ELSE -amount END AS delta
FROM transactions
UNION ALL
SELECT id,day,destination,amount FROM transactions WHERE kind='Transfer'
UNION ALL
SELECT NULL,day,account,CASE WHEN kind='Debt' THEN principal ELSE -principal END FROM loans
UNION ALL
SELECT NULL,r.day,r.account,CASE WHEN l.kind='Debt' THEN -r.principal ELSE r.principal END
FROM repayments r JOIN loans l ON l.id=r.loan;
