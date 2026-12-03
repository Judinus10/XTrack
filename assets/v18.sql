ALTER TABLE exercise_catalog ADD COLUMN training_location TEXT CHECK(training_location IN ('gym','home','both'));
ALTER TABLE exercise_catalog ADD COLUMN movement_pattern TEXT;
ALTER TABLE workout_templates ADD COLUMN training_location TEXT NOT NULL DEFAULT 'gym' CHECK(training_location IN ('gym','home','both'));
ALTER TABLE workout_schedule ADD COLUMN home_template INTEGER REFERENCES workout_templates(id) ON DELETE SET NULL;
ALTER TABLE workout_schedule ADD COLUMN home_rest INTEGER NOT NULL DEFAULT 0 CHECK(home_rest IN (0,1));
ALTER TABLE workout_sessions ADD COLUMN training_location TEXT CHECK(training_location IN ('gym','home'));
ALTER TABLE workout_sessions ADD COLUMN replaces_gym_template INTEGER;
ALTER TABLE workout_session_exercises ADD COLUMN replaced_by INTEGER;
CREATE TABLE IF NOT EXISTS exercise_alternatives(
  exercise INTEGER NOT NULL REFERENCES exercise_catalog(id) ON DELETE CASCADE,
  alternative INTEGER NOT NULL REFERENCES exercise_catalog(id) ON DELETE CASCADE,
  PRIMARY KEY(exercise,alternative),
  CHECK(exercise <> alternative)
);
