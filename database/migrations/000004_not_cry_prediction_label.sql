-- Make "this recording is not an infant cry" a first-class prediction.
--
-- The device runs an open-set cry gate in front of the three-class need
-- classifier. Its rejection was previously stored as `uncertain`, which
-- recorded an abstention the need classifier never made: every calibration and
-- coverage figure computed from ai_platform.predictions counted a confident
-- rejection as a model that could not decide.

-- Must not run inside a single transaction with the CHECK below: PostgreSQL
-- refuses to use a newly added enum value in the same transaction that added
-- it. apply_sql_file() invokes psql without -1, so each statement commits on
-- its own; keep it that way.
ALTER TYPE ai_platform.prediction_label ADD VALUE IF NOT EXISTS 'not_cry';

-- The old CHECK tied "has an abstention reason" to the single label
-- `uncertain`. `not_cry` also carries a reason and asserts no care need, so the
-- invariant is about the pair of non-committal labels, not about `uncertain`.
ALTER TABLE ai_platform.predictions
    DROP CONSTRAINT IF EXISTS predictions_check;

ALTER TABLE ai_platform.predictions
    ADD CONSTRAINT predictions_abstention_reason_matches_label
    CHECK ((label IN ('uncertain', 'not_cry')) = (abstention_reason IS NOT NULL));
