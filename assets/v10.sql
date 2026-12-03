CREATE TEMP TABLE xtrack_workout_templates_backup AS SELECT * FROM workout_templates;
CREATE TEMP TABLE xtrack_template_exercises_backup AS SELECT * FROM template_exercises;
CREATE TEMP TABLE xtrack_workout_sessions_backup AS SELECT * FROM workout_sessions;
CREATE TEMP TABLE xtrack_workout_session_exercises_backup AS SELECT * FROM workout_session_exercises;
CREATE TEMP TABLE xtrack_workout_sets_backup AS SELECT * FROM workout_sets;
CREATE TEMP TABLE xtrack_workout_schedule_backup AS SELECT * FROM workout_schedule;
DROP TABLE workout_sets;
DROP TABLE workout_session_exercises;
DROP TABLE workout_sessions;
DROP TABLE template_exercises;
DROP TABLE workout_schedule;
DROP TABLE workout_templates;
CREATE TABLE workout_templates(
  id INTEGER PRIMARY KEY,
  name TEXT NOT NULL,
  weekday INTEGER,
  banner_asset TEXT NOT NULL DEFAULT '',
  created INTEGER NOT NULL,
  description TEXT NOT NULL DEFAULT '',
  muscle_groups TEXT NOT NULL DEFAULT '',
  estimated_minutes INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE template_exercises(
  id INTEGER PRIMARY KEY,
  template INTEGER NOT NULL REFERENCES workout_templates(id) ON DELETE CASCADE,
  exercise INTEGER NOT NULL REFERENCES exercise_catalog(id),
  position INTEGER NOT NULL DEFAULT 0,
  target_sets INTEGER NOT NULL DEFAULT 3 CHECK(target_sets BETWEEN 1 AND 20),
  target_reps INTEGER NOT NULL DEFAULT 10 CHECK(target_reps BETWEEN 1 AND 100),
  target_load INTEGER NOT NULL DEFAULT 0 CHECK(target_load>=0),
  UNIQUE(template,exercise)
);
CREATE TABLE workout_sessions(
  id INTEGER PRIMARY KEY,
  template INTEGER REFERENCES workout_templates(id) ON DELETE SET NULL,
  name TEXT NOT NULL,
  weekday INTEGER NOT NULL,
  day TEXT NOT NULL,
  banner_asset TEXT NOT NULL DEFAULT '',
  started INTEGER NOT NULL,
  ended INTEGER,
  active_exercise INTEGER,
  notes TEXT NOT NULL DEFAULT ''
);
CREATE TABLE workout_session_exercises(
  id INTEGER PRIMARY KEY,
  session INTEGER NOT NULL REFERENCES workout_sessions(id) ON DELETE CASCADE,
  exercise INTEGER NOT NULL REFERENCES exercise_catalog(id),
  position INTEGER NOT NULL DEFAULT 0,
  UNIQUE(session,exercise)
);
CREATE TABLE workout_sets(
  id INTEGER PRIMARY KEY,
  session INTEGER NOT NULL REFERENCES workout_sessions(id) ON DELETE CASCADE,
  exercise INTEGER NOT NULL REFERENCES exercise_catalog(id),
  set_no INTEGER NOT NULL,
  reps INTEGER NOT NULL CHECK(reps>0),
  load INTEGER NOT NULL DEFAULT 0 CHECK(load>=0),
  elapsed_seconds INTEGER NOT NULL DEFAULT 0 CHECK(elapsed_seconds>=0),
  started_at INTEGER,
  completed_at INTEGER,
  UNIQUE(session,exercise,set_no)
);
CREATE TABLE workout_schedule(
  weekday INTEGER NOT NULL CHECK(weekday BETWEEN 1 AND 7),
  template INTEGER REFERENCES workout_templates(id) ON DELETE SET NULL,
  rest INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY(weekday)
);
INSERT INTO workout_templates(
  id,name,weekday,banner_asset,created,description,muscle_groups,estimated_minutes
)
SELECT id,name,weekday,banner_asset,created,description,muscle_groups,estimated_minutes
FROM xtrack_workout_templates_backup;
INSERT INTO template_exercises SELECT * FROM xtrack_template_exercises_backup;
INSERT INTO workout_sessions SELECT * FROM xtrack_workout_sessions_backup;
INSERT INTO workout_session_exercises SELECT * FROM xtrack_workout_session_exercises_backup;
INSERT INTO workout_sets SELECT * FROM xtrack_workout_sets_backup;
INSERT INTO workout_schedule SELECT * FROM xtrack_workout_schedule_backup;
CREATE INDEX workout_sessions_day ON workout_sessions(day,started);
CREATE INDEX workout_sets_exercise ON workout_sets(exercise,session);
DROP TABLE xtrack_workout_templates_backup;
DROP TABLE xtrack_template_exercises_backup;
DROP TABLE xtrack_workout_sessions_backup;
DROP TABLE xtrack_workout_session_exercises_backup;
DROP TABLE xtrack_workout_sets_backup;
DROP TABLE xtrack_workout_schedule_backup;
