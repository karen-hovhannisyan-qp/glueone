-- Glu-One API schema, version 1. PostgreSQL 14+ (uses gen_random_uuid() from core).

create table users (
  id               uuid primary key default gen_random_uuid(),
  email            text not null,
  password_hash    text not null,
  name             text not null default '',
  phone            text,
  language         text not null default 'en' check (language in ('en', 'ar', 'ckb')),
  role             text not null default 'user' check (role in ('user', 'clinician', 'support', 'admin')),
  diabetes_type    text,
  alert_settings   jsonb not null default '{}',
  totp_secret      text,
  totp_enabled     boolean not null default false,
  must_change_password boolean not null default false,
  consent_version  text,
  consent_at       timestamptz,
  created_at       timestamptz not null default now(),
  last_login_at    timestamptz,
  disabled_at      timestamptz
);
create unique index users_email_key on users (lower(email));
create index users_role on users (role);

create table sessions (
  id           uuid primary key default gen_random_uuid(),
  user_id      uuid not null references users(id) on delete cascade,
  token_hash   bytea not null unique,
  kind         text not null check (kind in ('app', 'portal')),
  scope        text not null default 'full' check (scope in ('full', 'totp_setup')),
  created_at   timestamptz not null default now(),
  last_seen_at timestamptz not null default now(),
  expires_at   timestamptz not null,
  user_agent   text,
  ip           text
);
create index sessions_user on sessions (user_id);

create table password_resets (
  user_id    uuid primary key references users(id) on delete cascade,
  code_hash  bytea not null,
  expires_at timestamptz not null,
  attempts   int not null default 0
);

create table devices (
  id           uuid primary key default gen_random_uuid(),
  user_id      uuid not null references users(id) on delete cascade,
  platform     text not null check (platform in ('android', 'ios')),
  push_token   text not null,
  app_version  text,
  created_at   timestamptz not null default now(),
  last_seen_at timestamptz not null default now(),
  unique (push_token)
);
create index devices_user on devices (user_id);

create table clinics (
  id         uuid primary key default gen_random_uuid(),
  name       text not null,
  city       text,
  phone      text,
  created_at timestamptz not null default now()
);

create table clinic_members (
  clinic_id uuid not null references clinics(id) on delete cascade,
  user_id   uuid not null references users(id) on delete cascade,
  is_admin  boolean not null default false,
  primary key (clinic_id, user_id)
);
create index clinic_members_user on clinic_members (user_id);

-- Sensor stock. A row exists from import (in_stock) or from first pairing when activation isn't enforced.
create table sensors (
  id                 uuid primary key default gen_random_uuid(),
  serial             text not null unique check (serial ~ '^[0-9]{10}$'),
  batch              text,
  status             text not null default 'in_stock' check (status in ('in_stock', 'assigned', 'paired', 'ended', 'blocked')),
  assigned_user_id   uuid references users(id) on delete set null,
  assigned_clinic_id uuid references clinics(id) on delete set null,
  user_id            uuid references users(id) on delete set null,
  ssn                text,
  ssn_status         text check (ssn_status in ('pending', 'verified', 'updated', 'failed')),
  ssn_checked_at     timestamptz,
  paired_at          timestamptz,
  expires_at         timestamptz,
  ended_at           timestamptz,
  end_reason         text,
  notes              text,
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now()
);
create index sensors_user on sensors (user_id);
create index sensors_status on sensors (status);
create index sensors_batch on sensors (batch);

-- Pairing keys backed up so a sensor survives a phone change. AES-256-GCM, see src/secretbox.js.
create table sensor_keys (
  sensor_id   uuid primary key references sensors(id) on delete cascade,
  user_id     uuid not null references users(id) on delete cascade,
  blob        bytea not null,
  key_version int not null default 1,
  updated_at  timestamptz not null default now()
);
create index sensor_keys_user on sensor_keys (user_id);

create table readings (
  user_id       uuid not null references users(id) on delete cascade,
  sensor_serial text not null,
  glucose_id    int not null,
  t             timestamptz not null,
  mgdl          smallint,
  trend         smallint not null default 0,
  error_code    smallint not null default 0,
  primary key (user_id, sensor_serial, glucose_id)
);
create index readings_user_time on readings (user_id, t);

create table journal (
  id         uuid not null,
  user_id    uuid not null references users(id) on delete cascade,
  kind       text not null check (kind in ('meal', 'activity', 'note')),
  t          timestamptz not null,
  title      text not null default '',
  meal_type  smallint,
  carbs      smallint,
  minutes    smallint,
  note       text,
  deleted    boolean not null default false,
  updated_at timestamptz not null default now(),
  primary key (user_id, id)
);
create index journal_user_updated on journal (user_id, updated_at);

-- Sharing: a patient (owner) invites a follower (family) or a clinic. Invite codes are single use.
create table shares (
  id                uuid primary key default gen_random_uuid(),
  owner_id          uuid not null references users(id) on delete cascade,
  kind              text not null check (kind in ('follower', 'clinic')),
  invite_code       text unique,
  invite_expires_at timestamptz,
  follower_id       uuid references users(id) on delete cascade,
  clinic_id         uuid references clinics(id) on delete cascade,
  label             text,
  alerts            boolean not null default true,
  status            text not null default 'pending' check (status in ('pending', 'active', 'revoked')),
  created_at        timestamptz not null default now(),
  accepted_at       timestamptz,
  revoked_at        timestamptz
);
create index shares_owner on shares (owner_id);
create index shares_follower on shares (follower_id) where status = 'active';
create index shares_clinic on shares (clinic_id) where status = 'active';

create table plans (
  id                 text primary key,
  name               text not null,
  features           jsonb not null default '{}',
  apple_product_ids  text[] not null default '{}',
  google_product_ids text[] not null default '{}',
  sort               int not null default 0
);
insert into plans (id, name, features, apple_product_ids, google_product_ids, sort) values
  ('free', 'Free', '{"maxFollowers": 2, "clinicSharing": true, "cloudBackup": true, "historyDays": 90}', '{}', '{}', 0),
  ('plus', 'Glu-One Plus', '{"maxFollowers": 10, "clinicSharing": true, "cloudBackup": true, "historyDays": 3650}',
   '{com.gluone.plus.monthly,com.gluone.plus.yearly}', '{gluone_plus}', 1);

create table subscriptions (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid references users(id) on delete cascade,
  platform    text not null check (platform in ('apple', 'google', 'manual')),
  plan_id     text not null references plans(id),
  product_id  text,
  external_id text not null,
  status      text not null check (status in ('active', 'grace', 'expired', 'revoked')),
  expires_at  timestamptz,
  auto_renew  boolean,
  environment text,
  raw         jsonb,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  unique (platform, external_id)
);
create index subscriptions_user on subscriptions (user_id);

create table alert_events (
  id       bigserial primary key,
  user_id  uuid not null references users(id) on delete cascade,
  kind     text not null,
  at       timestamptz not null default now(),
  mgdl     smallint,
  notified int not null default 0
);
create index alert_events_user on alert_events (user_id, kind, at desc);

create table ssn_log (
  id      bigserial primary key,
  at      timestamptz not null default now(),
  user_id uuid references users(id) on delete set null,
  serial  text,
  op      text not null,
  ok      boolean not null,
  detail  jsonb
);
create index ssn_log_serial on ssn_log (serial);

create table audit_log (
  id          bigserial primary key,
  at          timestamptz not null default now(),
  actor_id    uuid,
  actor_role  text,
  action      text not null,
  target_type text,
  target_id   text,
  ip          text,
  meta        jsonb
);
create index audit_log_at on audit_log (at desc);
create index audit_log_target on audit_log (target_type, target_id);
