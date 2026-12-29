-- When the person withdrew consent to storing health data (GDPR Art. 7(3)). Null while the consent is valid.
alter table users add column if not exists health_consent_withdrawn_at timestamptz;
