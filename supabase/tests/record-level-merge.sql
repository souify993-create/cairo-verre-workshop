-- Focused regression tests for the row-level merge primitive.
-- Safe to run in production: this DO block performs no writes.

do $$
declare
  actual jsonb;
  raised boolean;
begin
  -- Concurrent additions to different records must both survive.
  actual := public.merge_workshop_json_array(
    '[{"id":"a","v":1}]'::jsonb,
    '[{"id":"a","v":1},{"id":"b","v":2}]'::jsonb,
    '[{"id":"a","v":1},{"id":"c","v":3}]'::jsonb,
    'id', 'test_additions'
  );
  if actual <> '[{"id":"a","v":1},{"id":"c","v":3},{"id":"b","v":2}]'::jsonb then
    raise exception 'Independent additions were not merged: %', actual;
  end if;

  -- A client's update must preserve another session's unrelated update.
  actual := public.merge_workshop_json_array(
    '[{"id":"a","v":1},{"id":"b","v":1}]'::jsonb,
    '[{"id":"a","v":2},{"id":"b","v":1}]'::jsonb,
    '[{"id":"a","v":1},{"id":"b","v":2}]'::jsonb,
    'id', 'test_independent_updates'
  );
  if actual <> '[{"id":"a","v":2},{"id":"b","v":2}]'::jsonb then
    raise exception 'Independent updates were not preserved: %', actual;
  end if;

  -- Editing the same record differently must raise a serialization conflict.
  raised := false;
  begin
    perform public.merge_workshop_json_array(
      '[{"id":"a","v":1}]'::jsonb,
      '[{"id":"a","v":2}]'::jsonb,
      '[{"id":"a","v":3}]'::jsonb,
      'id', 'test_same_record_conflict'
    );
  exception when sqlstate '40001' then
    raised := true;
  end;
  if not raised then raise exception 'Same-record concurrent edit was not rejected'; end if;

  -- Deletion must be applied when the current record has not changed.
  actual := public.merge_workshop_json_array(
    '[{"id":"a","v":1},{"id":"b","v":1}]'::jsonb,
    '[{"id":"b","v":1}]'::jsonb,
    '[{"id":"a","v":1},{"id":"b","v":2}]'::jsonb,
    'id', 'test_delete'
  );
  if actual <> '[{"id":"b","v":2}]'::jsonb then
    raise exception 'Deletion did not preserve unrelated current data: %', actual;
  end if;

  -- Deleting a record changed by another session must be rejected.
  raised := false;
  begin
    perform public.merge_workshop_json_array(
      '[{"id":"a","v":1}]'::jsonb,
      '[]'::jsonb,
      '[{"id":"a","v":2}]'::jsonb,
      'id', 'test_delete_conflict'
    );
  exception when sqlstate '40001' then
    raised := true;
  end;
  if not raised then raise exception 'Delete-vs-update conflict was not rejected'; end if;

  -- An identical concurrent creation is an idempotent retry, not a conflict.
  actual := public.merge_workshop_json_array(
    '[]'::jsonb,
    '[{"id":"new","v":7}]'::jsonb,
    '[{"id":"new","v":7}]'::jsonb,
    'id', 'test_identical_retry'
  );
  if actual <> '[{"id":"new","v":7}]'::jsonb then
    raise exception 'Identical retry was not idempotent: %', actual;
  end if;
end;
$$;
