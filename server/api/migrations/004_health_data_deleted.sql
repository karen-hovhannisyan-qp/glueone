-- Set when a person deletes their health data after withdrawing consent: the time of that withdrawal. Phones still hold
-- older readings and journal entries; if consent is given again, nothing from before this time is stored again.
alter table users add column if not exists health_data_deleted_before timestamptz;
