ALTER TABLE exercise_catalog ADD COLUMN catalog_key TEXT;
ALTER TABLE exercise_catalog ADD COLUMN built_in INTEGER NOT NULL DEFAULT 0;
ALTER TABLE exercise_catalog ADD COLUMN favourite INTEGER NOT NULL DEFAULT 0;
ALTER TABLE exercise_catalog ADD COLUMN target_regions TEXT NOT NULL DEFAULT '{}';
ALTER TABLE exercise_catalog ADD COLUMN secondary_groups TEXT NOT NULL DEFAULT '[]';
ALTER TABLE exercise_catalog ADD COLUMN aliases TEXT NOT NULL DEFAULT '[]';
ALTER TABLE exercise_catalog ADD COLUMN tracking_type TEXT NOT NULL DEFAULT '';
ALTER TABLE template_exercises ADD COLUMN rest_seconds INTEGER NOT NULL DEFAULT 90 CHECK(rest_seconds>=0);
CREATE UNIQUE INDEX IF NOT EXISTS exercise_catalog_key ON exercise_catalog(catalog_key);
