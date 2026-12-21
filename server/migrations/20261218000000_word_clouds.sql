ALTER TABLE polls DROP CONSTRAINT polls_kind_check;
ALTER TABLE polls ADD CONSTRAINT polls_kind_check
  CHECK (kind IN ('single', 'multi', 'word-cloud-single', 'word-cloud-multi'));
