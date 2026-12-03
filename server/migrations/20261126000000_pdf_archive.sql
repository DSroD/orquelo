ALTER TABLE presentations
  ADD COLUMN original_pdf_bytes bigint,
  ADD COLUMN pdf_encoding text NOT NULL DEFAULT 'identity';

UPDATE presentations SET original_pdf_bytes = pdf_bytes;

ALTER TABLE presentations
  ALTER COLUMN original_pdf_bytes SET NOT NULL,
  ADD CONSTRAINT pdf_representation CHECK (
    original_pdf_bytes >= pdf_bytes AND
    ((pdf_encoding = 'identity' AND original_pdf_bytes = pdf_bytes) OR
     (pdf_encoding = 'gzip' AND archived_at IS NOT NULL))
  );
