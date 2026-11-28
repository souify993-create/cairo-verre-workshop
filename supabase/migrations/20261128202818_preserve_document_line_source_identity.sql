alter table public.cv_document_lines
  add column if not exists source_line_id text;

update public.cv_document_lines
set source_line_id = nullif(source_data->>'id','')
where source_line_id is distinct from nullif(source_data->>'id','');

create unique index if not exists cv_document_lines_source_line_unique
on public.cv_document_lines(document_id,source_line_id)
where source_line_id is not null;

create or replace function public.set_cv_document_line_source_fields()
returns trigger language plpgsql set search_path=public as $$
begin
  if new.source_data is not null then
    new.source_line_id := coalesce(new.source_line_id,nullif(new.source_data->>'id',''));
    new.weight := coalesce(new.weight,nullif(new.source_data->>'weight','')::numeric);
    new.group_id := coalesce(new.group_id,nullif(new.source_data->>'groupId',''));
  end if;
  return new;
end;
$$;

drop trigger if exists set_cv_document_line_source_fields on public.cv_document_lines;
create trigger set_cv_document_line_source_fields
before insert or update of source_data on public.cv_document_lines
for each row execute function public.set_cv_document_line_source_fields();

revoke execute on function public.set_cv_document_line_source_fields() from public, anon, authenticated;
