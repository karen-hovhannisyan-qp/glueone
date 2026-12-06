-- Sign-in protection: temporary lock after repeated failures, and no re-use of an authenticator code.
alter table users add column if not exists failed_logins integer not null default 0;
alter table users add column if not exists locked_until timestamptz;
alter table users add column if not exists totp_last_counter bigint;
