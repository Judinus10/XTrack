ALTER TABLE budgets ADD COLUMN title TEXT;
ALTER TABLE budgets ADD COLUMN period TEXT NOT NULL DEFAULT 'Monthly';
ALTER TABLE budgets ADD COLUMN startDay TEXT;
ALTER TABLE budgets ADD COLUMN endDay TEXT;
ALTER TABLE budgets ADD COLUMN categoryId INTEGER REFERENCES categories(id);
ALTER TABLE budgets ADD COLUMN subcategory INTEGER REFERENCES finance_subcategories(id);
ALTER TABLE budgets ADD COLUMN archived INTEGER NOT NULL DEFAULT 0;
ALTER TABLE budgets ADD COLUMN rollover INTEGER NOT NULL DEFAULT 0;
ALTER TABLE budgets ADD COLUMN thresholds INTEGER NOT NULL DEFAULT 7;
ALTER TABLE budgets ADD COLUMN currency TEXT;
CREATE TABLE IF NOT EXISTS finance_plans(
  id INTEGER PRIMARY KEY, month TEXT NOT NULL, currency TEXT NOT NULL,
  income INTEGER NOT NULL CHECK(income>=0), expenses INTEGER NOT NULL CHECK(expenses>=0),
  savings INTEGER NOT NULL CHECK(savings>=0), UNIQUE(month,currency)
);
ALTER TABLE recurring ADD COLUMN notes TEXT NOT NULL DEFAULT '';
ALTER TABLE recurring ADD COLUMN reminderDays INTEGER NOT NULL DEFAULT 1;
ALTER TABLE recurring ADD COLUMN reminderMinute INTEGER NOT NULL DEFAULT 540;
ALTER TABLE recurring ADD COLUMN cancelled INTEGER NOT NULL DEFAULT 0;
ALTER TABLE occurrences ADD COLUMN status TEXT NOT NULL DEFAULT 'Paid' CHECK(status IN ('Paid','Skipped'));
ALTER TABLE occurrences ADD COLUMN transactionId INTEGER REFERENCES transactions(id);
CREATE UNIQUE INDEX IF NOT EXISTS finance_paid_transaction ON occurrences(transactionId);
ALTER TABLE goals ADD COLUMN savingsAccount INTEGER REFERENCES accounts(id);
ALTER TABLE goals ADD COLUMN goalNotes TEXT NOT NULL DEFAULT '';
ALTER TABLE goals ADD COLUMN emergency INTEGER NOT NULL DEFAULT 0;
ALTER TABLE goals ADD COLUMN essential INTEGER NOT NULL DEFAULT 0;
ALTER TABLE goals ADD COLUMN targetMonths INTEGER;
ALTER TABLE goals ADD COLUMN savingsReminder INTEGER NOT NULL DEFAULT 0;
CREATE TABLE IF NOT EXISTS savings_contributions(
  id INTEGER PRIMARY KEY AUTOINCREMENT, goal INTEGER NOT NULL REFERENCES goals(id),
  amount INTEGER NOT NULL CHECK(typeof(amount)='integer' AND amount<>0),
  day TEXT NOT NULL, notes TEXT NOT NULL DEFAULT '',
  transactionId INTEGER UNIQUE REFERENCES transactions(id), requestId TEXT UNIQUE
);
ALTER TABLE accounts ADD COLUMN fundingAccount INTEGER REFERENCES accounts(id);
ALTER TABLE accounts ADD COLUMN fdRate INTEGER NOT NULL DEFAULT 0;
ALTER TABLE accounts ADD COLUMN fdMethod TEXT NOT NULL DEFAULT 'Manual';
ALTER TABLE accounts ADD COLUMN fdFrequency TEXT NOT NULL DEFAULT 'At maturity';
ALTER TABLE accounts ADD COLUMN fdStatus TEXT NOT NULL DEFAULT 'Active';
ALTER TABLE accounts ADD COLUMN fdReminders INTEGER NOT NULL DEFAULT 8;
ALTER TABLE accounts ADD COLUMN creditLimit INTEGER;
ALTER TABLE accounts ADD COLUMN statementDay INTEGER;
ALTER TABLE accounts ADD COLUMN cardDue TEXT;
CREATE TABLE IF NOT EXISTS deposit_events(
  id INTEGER PRIMARY KEY AUTOINCREMENT, account INTEGER NOT NULL REFERENCES accounts(id),
  kind TEXT NOT NULL, day TEXT NOT NULL, principal INTEGER NOT NULL DEFAULT 0,
  interest INTEGER NOT NULL DEFAULT 0, tax INTEGER NOT NULL DEFAULT 0,
  fee INTEGER NOT NULL DEFAULT 0, maturity TEXT,
  movement INTEGER REFERENCES transactions(id), income INTEGER REFERENCES transactions(id),
  charge INTEGER REFERENCES transactions(id), requestId TEXT NOT NULL UNIQUE
);
ALTER TABLE loans ADD COLUMN existing INTEGER NOT NULL DEFAULT 0;
ALTER TABLE loans ADD COLUMN rate INTEGER NOT NULL DEFAULT 0;
ALTER TABLE loans ADD COLUMN schedule TEXT NOT NULL DEFAULT 'One time';
ALTER TABLE loans ADD COLUMN installment INTEGER NOT NULL DEFAULT 0;
ALTER TABLE loans ADD COLUMN notes TEXT NOT NULL DEFAULT '';
ALTER TABLE loans ADD COLUMN closed INTEGER NOT NULL DEFAULT 0;
ALTER TABLE loans ADD COLUMN reminderDays INTEGER NOT NULL DEFAULT 1;
ALTER TABLE loans ADD COLUMN requestId TEXT;
CREATE UNIQUE INDEX IF NOT EXISTS finance_loan_request ON loans(requestId);
ALTER TABLE repayments ADD COLUMN fee INTEGER NOT NULL DEFAULT 0;
ALTER TABLE repayments ADD COLUMN interestTransaction INTEGER REFERENCES transactions(id);
ALTER TABLE repayments ADD COLUMN feeTransaction INTEGER REFERENCES transactions(id);
ALTER TABLE repayments ADD COLUMN requestId TEXT;
CREATE UNIQUE INDEX IF NOT EXISTS finance_repayment_request ON repayments(requestId);
DROP VIEW IF EXISTS ledger_entries;
CREATE VIEW ledger_entries AS
SELECT id AS tx,day,account AS account_id,
  CASE WHEN kind='Income' THEN amount ELSE -amount-fee END AS delta
FROM transactions
UNION ALL
SELECT id,day,destination,amount FROM transactions WHERE kind='Transfer'
UNION ALL
SELECT NULL,day,account,CASE WHEN kind='Debt' THEN principal ELSE -principal END FROM loans WHERE existing=0
UNION ALL
SELECT NULL,r.day,r.account,CASE WHEN l.kind='Debt' THEN -r.principal ELSE r.principal END
FROM repayments r JOIN loans l ON l.id=r.loan;
