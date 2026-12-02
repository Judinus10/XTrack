CREATE TABLE exercise_catalog(
  id INTEGER PRIMARY KEY,
  name TEXT NOT NULL UNIQUE,
  equipment TEXT NOT NULL DEFAULT '',
  unit TEXT NOT NULL DEFAULT 'kg',
  guide_asset TEXT NOT NULL DEFAULT '',
  archived INTEGER NOT NULL DEFAULT 0
);
CREATE TABLE workout_templates(
  id INTEGER PRIMARY KEY,
  name TEXT NOT NULL,
  weekday INTEGER NOT NULL UNIQUE CHECK(weekday BETWEEN 1 AND 7),
  banner_asset TEXT NOT NULL DEFAULT '',
  created INTEGER NOT NULL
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
CREATE TABLE body_measurements(
  id INTEGER PRIMARY KEY,
  day TEXT NOT NULL UNIQUE,
  chest REAL,
  waist REAL,
  left_arm REAL,
  right_arm REAL,
  shoulder REAL,
  thigh REAL
);
CREATE INDEX workout_sessions_day ON workout_sessions(day,started);
CREATE INDEX workout_sets_exercise ON workout_sets(exercise,session);
