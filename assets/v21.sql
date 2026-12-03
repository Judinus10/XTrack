CREATE TABLE IF NOT EXISTS finance_snapshots(
  day TEXT NOT NULL,
  currency TEXT NOT NULL,
  assets INTEGER NOT NULL CHECK(typeof(assets)='integer' AND assets>=0),
  liabilities INTEGER NOT NULL CHECK(typeof(liabilities)='integer' AND liabilities>=0),
  PRIMARY KEY(day,currency)
);
