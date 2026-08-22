-- Record "a cry, need not claimed" as its own prediction label.
--
-- The care-need classifier performs at the majority-class baseline on this
-- corpus (docs/MODEL_CARD.md), so the app ships as a cry detector and stops
-- before naming a need. That outcome is neither `uncertain` (no need model
-- ran, so nothing abstained) nor `not_cry` (a cry was in fact detected).
-- Reusing either would make every coverage and calibration figure computed
-- from this table describe something that did not happen.

-- Must not run inside a single transaction with the CHECK below: PostgreSQL
-- refuses to use a newly added enum value in the same transaction that added
-- it. apply_sql_file() invokes psql without -1, so each statement commits on
-- its own; keep it that way.
ALTER TYPE ai_platform.prediction_label ADD VALUE IF NOT EXISTS 'cry_detected';

ALTER TABLE ai_platform.predictions
    DROP CONSTRAINT IF EXISTS predictions_abstention_reason_matches_label;

ALTER TABLE ai_platform.predictions
    ADD CONSTRAINT predictions_abstention_reason_matches_label
    CHECK (
        (label IN ('uncertain', 'not_cry', 'cry_detected'))
        = (abstention_reason IS NOT NULL)
    );
