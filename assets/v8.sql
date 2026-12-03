ALTER TABLE workout_templates ADD COLUMN description TEXT NOT NULL DEFAULT '';
ALTER TABLE workout_templates ADD COLUMN muscle_groups TEXT NOT NULL DEFAULT '';
ALTER TABLE workout_templates ADD COLUMN estimated_minutes INTEGER NOT NULL DEFAULT 0;
CREATE TABLE IF NOT EXISTS workout_schedule(
  weekday INTEGER NOT NULL CHECK(weekday BETWEEN 1 AND 7),
  template INTEGER,
  rest INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY(weekday),
  FOREIGN KEY(template) REFERENCES workout_templates(id) ON DELETE SET NULL
);
INSERT OR IGNORE INTO workout_schedule(weekday,template,rest)
SELECT weekday,id,0 FROM workout_templates;
