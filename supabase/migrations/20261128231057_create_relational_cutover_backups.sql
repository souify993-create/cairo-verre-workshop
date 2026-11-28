-- Durable, access-restricted cutover snapshots. Existing captured rows are never overwritten.
create table if not exists public.cv_legacy_workshop_state_backup_20261128 (
  id smallint primary key,
  payload jsonb not null,
  revision bigint not null,
  updated_at timestamptz,
  updated_by uuid,
  backup_captured_at timestamptz not null default now()
);
insert into public.cv_legacy_workshop_state_backup_20261128
  (id, payload, revision, updated_at, updated_by)
select id, payload, revision, updated_at, updated_by
from public.workshop_state
where not exists (select 1 from public.cv_legacy_workshop_state_backup_20261128);

create table if not exists public.cv_relational_cutover_backup_20261128 (
  id smallint primary key check (id = 1),
  revision bigint not null,
  payload jsonb not null,
  backup_captured_at timestamptz not null default now()
);
insert into public.cv_relational_cutover_backup_20261128 (id, revision, payload)
select meta.id, meta.revision, public.cv_build_relational_payload()
from public.cv_workshop_meta meta
where meta.id = 1
  and not exists (select 1 from public.cv_relational_cutover_backup_20261128);

alter table public.cv_legacy_workshop_state_backup_20261128 enable row level security;
alter table public.cv_relational_cutover_backup_20261128 enable row level security;
revoke all on table public.cv_legacy_workshop_state_backup_20261128 from public, anon, authenticated;
revoke all on table public.cv_relational_cutover_backup_20261128 from public, anon, authenticated;
