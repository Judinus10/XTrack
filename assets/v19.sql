ALTER TABLE accounts ADD COLUMN currency TEXT;
ALTER TABLE accounts ADD COLUMN notes TEXT NOT NULL DEFAULT '';
ALTER TABLE accounts ADD COLUMN created TEXT;
ALTER TABLE accounts ADD COLUMN available INTEGER CHECK(available IN (0,1));
ALTER TABLE categories ADD COLUMN archived INTEGER NOT NULL DEFAULT 0 CHECK(archived IN (0,1));
CREATE TABLE IF NOT EXISTS finance_subcategories(
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  category INTEGER NOT NULL REFERENCES categories(id),
  name TEXT NOT NULL COLLATE NOCASE,
  archived INTEGER NOT NULL DEFAULT 0 CHECK(archived IN (0,1)),
  UNIQUE(category,name)
);
ALTER TABLE transactions ADD COLUMN activity TEXT CHECK(activity IN ('Withdrawal','Deposit','Savings transfer','Fixed deposit placement','Refund','Balance adjustment'));
ALTER TABLE transactions ADD COLUMN fee INTEGER NOT NULL DEFAULT 0 CHECK(typeof(fee)='integer' AND fee>=0 AND (fee=0 OR kind='Transfer'));
ALTER TABLE transactions ADD COLUMN subcategory INTEGER REFERENCES finance_subcategories(id);
ALTER TABLE transactions ADD COLUMN refundOf INTEGER REFERENCES transactions(id);
ALTER TABLE transactions ADD COLUMN paymentMethod TEXT NOT NULL DEFAULT '';
ALTER TABLE transactions ADD COLUMN reference TEXT NOT NULL DEFAULT '';
ALTER TABLE transactions ADD COLUMN receipt TEXT;
ALTER TABLE transactions ADD COLUMN tags TEXT NOT NULL DEFAULT '[]';
ALTER TABLE transactions ADD COLUMN splits TEXT NOT NULL DEFAULT '[]';
ALTER TABLE transactions ADD COLUMN reason TEXT NOT NULL DEFAULT '';
ALTER TABLE transactions ADD COLUMN requestId TEXT;
ALTER TABLE transactions ADD COLUMN actualBalance INTEGER;
ALTER TABLE transactions ADD COLUMN recordedBalance INTEGER;
CREATE UNIQUE INDEX IF NOT EXISTS finance_request_id ON transactions(requestId);
CREATE INDEX IF NOT EXISTS finance_refunds ON transactions(refundOf);
CREATE TABLE IF NOT EXISTS finance_templates(
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  name TEXT NOT NULL COLLATE NOCASE UNIQUE,
  sample TEXT NOT NULL
);
DROP VIEW IF EXISTS ledger_entries;
CREATE VIEW ledger_entries AS
SELECT id AS tx,day,account AS account_id,
  CASE WHEN kind='Income' THEN amount ELSE -amount-fee END AS delta
FROM transactions
UNION ALL
SELECT id,day,destination,amount FROM transactions WHERE kind='Transfer'
UNION ALL
SELECT NULL,day,account,CASE WHEN kind='Debt' THEN principal ELSE -principal END FROM loans
UNION ALL
SELECT NULL,r.day,r.account,CASE WHEN l.kind='Debt' THEN -r.principal ELSE r.principal END
FROM repayments r JOIN loans l ON l.id=r.loan;
