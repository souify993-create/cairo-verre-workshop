begin;

alter table public.cv_legacy_workshop_state_backup_20261128
  alter column id set not null;
alter table public.cv_legacy_workshop_state_backup_20261128
  add constraint cv_legacy_workshop_state_backup_20261128_pkey primary key (id);

alter table public.cv_relational_cutover_backup_20261128
  alter column id set not null;
alter table public.cv_relational_cutover_backup_20261128
  add constraint cv_relational_cutover_backup_20261128_pkey primary key (id);

alter table public.cv_relational_cutover_backup_20261129
  alter column id set not null;
alter table public.cv_relational_cutover_backup_20261129
  add constraint cv_relational_cutover_backup_20261129_pkey primary key (id);

create index if not exists cv_workshop_meta_updated_by_idx
  on public.cv_workshop_meta (updated_by);

create index if not exists workshop_state_updated_by_idx
  on public.workshop_state (updated_by);

commit;
