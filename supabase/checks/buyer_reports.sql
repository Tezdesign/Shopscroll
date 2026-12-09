-- Decision record: docs/specs/_root/0021-buyer-problem-reports/index.md (build plan task 1)
--
-- SQL checks for buyer problem reports, migration 0023: AC-7, AC-8, AC-9,
-- AC-10, AC-11, AC-12 and AC-13. Run the whole file in the SQL editor of a TEST
-- or BRANCH database (or with psql) after applying migrations 0014 to 0017 and
-- 0023. It creates its own fixtures, acts as buyers and sellers with a fake
-- JWT, and ends with `rollback`, so it leaves no rows behind.
--
-- Output: one NOTICE per check. A failed check raises an error that starts with
-- FAIL and stops the script.

begin;

create function pg_temp.try(p_sql text) returns text
language plpgsql as $$
begin
  execute p_sql;
  return 'ok';
exception when others then
  return 'err:' || sqlstate || ':' || sqlerrm;
end;
$$;

create function pg_temp.act_as(p_sub text, p_anonymous boolean default false)
returns void language plpgsql as $$
begin
  perform set_config(
    'request.jwt.claims',
    json_build_object('sub', p_sub, 'is_anonymous', p_anonymous)::text,
    true
  );
  execute 'set local role authenticated';
end;
$$;

create function pg_temp.expect(p_label text, p_actual text, p_prefix text)
returns void language plpgsql as $$
begin
  if p_actual not like p_prefix || '%' then
    raise exception 'FAIL %: expected %, got %', p_label, p_prefix, p_actual;
  end if;
  raise notice 'ok   %', p_label;
end;
$$;

-- One submit_report call as SQL text. Items and paths are SQL literals.
create function pg_temp.submit(
  p_report uuid, p_order uuid, p_store text, p_title text, p_desc text,
  p_items text, p_paths text default '{}'
) returns text language sql as $$
  select format(
    $q$select * from public.submit_report(%L, %L, %L, %L, %L, %s::uuid[], %L::text[])$q$,
    p_report, p_order, p_store, p_title, p_desc, p_items, p_paths)
$$;

-- Fixtures, created as the table owner.
insert into public.user_profiles (id, name, username, role, currency) values
  ('chk_sa', 'Chk Seller A', 'chk_sa', 'seller', 'TND'),
  ('chk_sb', 'Chk Seller B', 'chk_sb', 'seller', 'TND'),
  ('chk_b1', 'Chk Buyer 1', 'chk_b1', 'buyer', 'TND'),
  ('chk_b2', 'Chk Buyer 2', 'chk_b2', 'buyer', 'TND');

-- o1: buyer 1 bought from both stores. o2: buyer 2 bought from store A.
-- o3 to o8: six more orders of buyer 1 from store A, for the rate limit.
insert into public.orders (id, user_id, status, total_amount, contact_name)
select
  ('00000000-0000-0000-0000-0000000001' || lpad(n::text, 2, '0'))::uuid,
  case when n = 2 then 'chk_b2' else 'chk_b1' end,
  'inProgress', 10, 'Test Buyer'
from generate_series(1, 8) as n;

insert into public.order_items (id, order_id, title, store_name, unit_price, store_id) values
  ('00000000-0000-0000-0000-0000000002a1', '00000000-0000-0000-0000-000000000101', 'Dress A', 'Store A', 10, 'chk_sa'),
  ('00000000-0000-0000-0000-0000000002a2', '00000000-0000-0000-0000-000000000101', 'Shoe A', 'Store A', 10, 'chk_sa'),
  ('00000000-0000-0000-0000-0000000002b1', '00000000-0000-0000-0000-000000000101', 'Shirt B', 'Store B', 10, 'chk_sb'),
  ('00000000-0000-0000-0000-0000000002c1', '00000000-0000-0000-0000-000000000102', 'Cap A', 'Store A', 10, 'chk_sa');

insert into public.order_items (id, order_id, title, store_name, unit_price, store_id)
select
  ('00000000-0000-0000-0000-0000000003' || lpad(n::text, 2, '0'))::uuid,
  ('00000000-0000-0000-0000-0000000001' || lpad(n::text, 2, '0'))::uuid,
  'Extra ' || n, 'Store A', 10, 'chk_sa'
from generate_series(3, 8) as n;

insert into public.store_orders (order_id, store_id, status, created_at)
select o.id, oi.store_id, 'inProgress', now()
from public.orders as o
join public.order_items as oi on oi.order_id = o.id
group by o.id, oi.store_id
on conflict (order_id, store_id) do nothing;

do $chk$
declare
  o1 constant uuid := '00000000-0000-0000-0000-000000000101';
  o2 constant uuid := '00000000-0000-0000-0000-000000000102';
  l_a1 constant text := '''{00000000-0000-0000-0000-0000000002a1}''';
  l_a2 constant text := '''{00000000-0000-0000-0000-0000000002a2}''';
  l_b1 constant text := '''{00000000-0000-0000-0000-0000000002b1}''';
  l_c1 constant text := '''{00000000-0000-0000-0000-0000000002c1}''';
  r1 constant uuid := '00000000-0000-0000-0000-0000000004a1';
  r2 constant uuid := '00000000-0000-0000-0000-0000000004a2';
  r3 constant uuid := '00000000-0000-0000-0000-0000000004a3';
  v_rows integer;
  v_num bigint;
  v_first uuid;
  v_text text;
  v_json jsonb;
  v_at timestamptz;
  v_path text := 'chk_sa/00000000-0000-0000-0000-0000000004a1/one.jpg';
  i integer;
begin
  -- ------------------------------------------------------- AC-7 refusals
  perform pg_temp.act_as('chk_b1', true);
  perform pg_temp.expect('AC-7 an anonymous session gets no_session',
    pg_temp.try(pg_temp.submit(r1, o1, 'chk_sa', 'T', 'D', l_a1)),
    'err:P0001:no_session');
  reset role;

  perform pg_temp.act_as('chk_b2');
  perform pg_temp.expect('AC-7 another buyer''s order gives not_found',
    pg_temp.try(pg_temp.submit(r1, o1, 'chk_sa', 'T', 'D', l_a1)),
    'err:P0001:not_found');
  reset role;

  perform pg_temp.act_as('chk_b1');
  perform pg_temp.expect('AC-7 a store with no part in the order gives not_found',
    pg_temp.try(pg_temp.submit(r1, o1, 'chk_zz', 'T', 'D', l_a1)),
    'err:P0001:not_found');
  perform pg_temp.expect('AC-7 an empty title gives bad_title',
    pg_temp.try(pg_temp.submit(r1, o1, 'chk_sa', '   ', 'D', l_a1)),
    'err:P0001:bad_title');
  perform pg_temp.expect('AC-7 a long title gives bad_title',
    pg_temp.try(pg_temp.submit(r1, o1, 'chk_sa', repeat('x', 121), 'D', l_a1)),
    'err:P0001:bad_title');
  perform pg_temp.expect('AC-7 an empty description gives bad_description',
    pg_temp.try(pg_temp.submit(r1, o1, 'chk_sa', 'T', '', l_a1)),
    'err:P0001:bad_description');
  perform pg_temp.expect('AC-7 a long description gives bad_description',
    pg_temp.try(pg_temp.submit(r1, o1, 'chk_sa', 'T', repeat('x', 2001), l_a1)),
    'err:P0001:bad_description');
  perform pg_temp.expect('AC-7 no item gives bad_items',
    pg_temp.try(pg_temp.submit(r1, o1, 'chk_sa', 'T', 'D', '''{}''')),
    'err:P0001:bad_items');
  perform pg_temp.expect('AC-7 a line of another store gives bad_items',
    pg_temp.try(pg_temp.submit(r1, o1, 'chk_sa', 'T', 'D', l_b1)),
    'err:P0001:bad_items');
  perform pg_temp.expect('AC-7 a line of another order gives bad_items',
    pg_temp.try(pg_temp.submit(r1, o1, 'chk_sa', 'T', 'D', l_c1)),
    'err:P0001:bad_items');
  perform pg_temp.expect('AC-7 a photo that was never uploaded gives bad_attachments',
    pg_temp.try(pg_temp.submit(r1, o1, 'chk_sa', 'T', 'D', l_a1,
      '{' || v_path || '}')),
    'err:P0001:bad_attachments');
  perform pg_temp.expect('AC-7 seven photos give bad_attachments',
    pg_temp.try(pg_temp.submit(r1, o1, 'chk_sa', 'T', 'D', l_a1,
      '{' || (select string_agg('chk_sa/' || r1 || '/' || n || '.jpg', ',')
              from generate_series(1, 7) as n) || '}')),
    'err:P0001:bad_attachments');
  reset role;

  -- ------------------------------------------------------- AC-13 storage
  perform pg_temp.act_as('chk_b1');
  perform pg_temp.expect('AC-13 a buyer uploads under a store they bought from',
    pg_temp.try(format($q$insert into storage.objects (bucket_id, name)
      values ('report-attachments', %L)$q$, v_path)), 'ok');
  perform pg_temp.expect('AC-13 a store the buyer never bought from is refused',
    pg_temp.try($q$insert into storage.objects (bucket_id, name)
      values ('report-attachments', 'chk_zz/00000000-0000-0000-0000-0000000004a1/x.jpg')$q$),
    'err:42501');
  perform pg_temp.expect('AC-13 a folder that is not a uuid is refused',
    pg_temp.try($q$insert into storage.objects (bucket_id, name)
      values ('report-attachments', 'chk_sa/not-a-uuid/x.jpg')$q$),
    'err:42501');
  reset role;

  perform pg_temp.act_as('chk_b2');
  perform pg_temp.expect('AC-13 a buyer cannot upload under a store they did not buy from',
    pg_temp.try($q$insert into storage.objects (bucket_id, name)
      values ('report-attachments', 'chk_sb/00000000-0000-0000-0000-0000000004a9/x.jpg')$q$),
    'err:42501');
  reset role;

  perform pg_temp.act_as('chk_b1', true);
  perform pg_temp.expect('AC-13 an anonymous session cannot upload',
    pg_temp.try($q$insert into storage.objects (bucket_id, name)
      values ('report-attachments', 'chk_sa/00000000-0000-0000-0000-0000000004a8/x.jpg')$q$),
    'err:42501');
  reset role;

  -- ------------------------------------------------------- AC-7 success
  perform pg_temp.act_as('chk_b1');
  select report_number into v_num from public.submit_report(
    r1, o1, 'chk_sa', ' Broken zip ', 'It came torn.',
    array['00000000-0000-0000-0000-0000000002a1']::uuid[], array[v_path]);
  perform pg_temp.expect('AC-7 a valid report is created',
    case when v_num is not null then 'ok' else 'none' end, 'ok');

  select count(*) into v_rows
  from public.submit_report(r1, o1, 'chk_sa', 'Other', 'Other',
    array['00000000-0000-0000-0000-0000000002a2']::uuid[]);
  select count(*) into v_rows from public.my_reports_list();
  if v_rows <> 1 then
    raise exception 'FAIL AC-7: the same id twice must give one report, saw %', v_rows;
  end if;
  select title into v_text from public.my_report_detail(r1);
  if v_text <> 'Broken zip' then
    raise exception 'FAIL AC-7: the retry must return the first report, got %', v_text;
  end if;
  raise notice 'ok   AC-7 sending the same id twice returns the stored report';

  perform pg_temp.expect('AC-7 a second unsolved report on the same order and store gives already_reported',
    pg_temp.try(pg_temp.submit(r2, o1, 'chk_sa', 'T', 'D', l_a2)),
    'err:P0001:already_reported');

  perform pg_temp.expect('AC-7 the other store of the same order is still open',
    pg_temp.try(pg_temp.submit(r2, o1, 'chk_sb', 'Wrong size', 'Too small.', l_b1)),
    'ok');
  reset role;

  -- A seller resolving report 1 lets the buyer send a new one for that store.
  update public.reports set status = 'resolved', resolved_at = now() where id = r1;
  perform pg_temp.act_as('chk_b1');
  perform pg_temp.expect('AC-7 after Resolve a new report is allowed',
    pg_temp.try(pg_temp.submit(r3, o1, 'chk_sa', 'Again', 'Still wrong.', l_a2)),
    'ok');
  reset role;

  -- Rate limit: b1 has 3 reports now, 2 more are allowed, the next is refused.
  perform pg_temp.act_as('chk_b1');
  for i in 3..4 loop
    perform pg_temp.expect('AC-7 report ' || (i + 1) || ' of the hour is allowed',
      pg_temp.try(pg_temp.submit(
        ('00000000-0000-0000-0000-0000000005' || lpad(i::text, 2, '0'))::uuid,
        ('00000000-0000-0000-0000-0000000001' || lpad(i::text, 2, '0'))::uuid,
        'chk_sa', 'Rate ' || i, 'Rate',
        format('''{00000000-0000-0000-0000-0000000003%s}''', lpad(i::text, 2, '0')))),
      'ok');
  end loop;
  perform pg_temp.expect('AC-7 the sixth report in an hour gives rate_limited',
    pg_temp.try(pg_temp.submit(
      '00000000-0000-0000-0000-000000000505',
      '00000000-0000-0000-0000-000000000105', 'chk_sa', 'Rate 5', 'Rate',
      '''{00000000-0000-0000-0000-000000000305}''')),
    'err:P0001:rate_limited');
  reset role;

  -- ------------------------------------------------------- AC-8 list
  perform pg_temp.act_as('chk_b1');
  select count(*) into v_rows from public.my_reports_list();
  if v_rows <> 5 then
    raise exception 'FAIL AC-8: b1 must see their 5 reports, saw %', v_rows;
  end if;
  select count(*) into v_rows from public.my_reports_list(p_order_id => o1);
  if v_rows <> 3 then
    raise exception 'FAIL AC-8: the order filter must give 3, saw %', v_rows;
  end if;
  select count(*) into v_rows from public.my_reports_list(p_status => 'resolved');
  if v_rows <> 1 then
    raise exception 'FAIL AC-8: the status filter must give 1, saw %', v_rows;
  end if;
  select store_name into v_text from public.my_reports_list(p_order_id => o1) order by created_at limit 1;
  if v_text <> 'Chk Seller A' then
    raise exception 'FAIL AC-8: the store name must come from the profile, got %', v_text;
  end if;
  raise notice 'ok   AC-8 a buyer sees their own reports, with order and status filters';

  select id, created_at into v_first, v_at from public.my_reports_list(p_limit => 1);
  select count(*) into v_rows from public.my_reports_list(
    p_limit => 10, p_cursor_created_at => v_at, p_cursor_id => v_first);
  if v_rows <> 4 then
    raise exception 'FAIL AC-8: the cursor must skip the first row, saw %', v_rows;
  end if;
  perform pg_temp.expect('AC-8 half a cursor gives bad_cursor',
    pg_temp.try($q$select * from public.my_reports_list(p_cursor_id => '00000000-0000-0000-0000-000000000001')$q$),
    'err:P0001:bad_cursor');
  perform pg_temp.expect('AC-8 a wrong status gives bad_status',
    pg_temp.try($q$select * from public.my_reports_list(p_status => 'open')$q$),
    'err:P0001:bad_status');
  reset role;

  perform pg_temp.act_as('chk_b2');
  select count(*) into v_rows from public.my_reports_list();
  if v_rows <> 0 then
    raise exception 'FAIL AC-12: b2 must not see b1''s reports, saw %', v_rows;
  end if;
  reset role;
  raise notice 'ok   AC-12 a buyer sees none of another buyer''s reports';

  -- ------------------------------------------------------- AC-9 detail
  perform pg_temp.act_as('chk_b1');
  select items, attachment_paths[1] into v_json, v_text from public.my_report_detail(r1);
  if jsonb_array_length(v_json) <> 1 or v_text <> v_path then
    raise exception 'FAIL AC-9: the detail must list its products and photo';
  end if;
  raise notice 'ok   AC-9 the detail lists the products and the photo path';
  reset role;

  perform pg_temp.act_as('chk_b2');
  perform pg_temp.expect('AC-12 another buyer''s report id gives not_found',
    pg_temp.try(format('select * from public.my_report_detail(%L)', r1)),
    'err:P0001:not_found');
  reset role;

  -- ------------------------------------------------------- AC-13 reads
  perform pg_temp.act_as('chk_b1');
  select count(*) into v_rows from storage.objects where bucket_id = 'report-attachments';
  if v_rows <> 1 then
    raise exception 'FAIL AC-13: the buyer must read the one file their report lists, saw %', v_rows;
  end if;
  reset role;
  perform pg_temp.act_as('chk_b2');
  select count(*) into v_rows from storage.objects where bucket_id = 'report-attachments';
  if v_rows <> 0 then
    raise exception 'FAIL AC-13: another buyer must read no file, saw %', v_rows;
  end if;
  reset role;
  raise notice 'ok   AC-13 a buyer reads only the files of their own reports';

  -- ------------------------------------------------------- AC-10 seller sees it
  perform pg_temp.act_as('chk_sa');
  select count(*) into v_rows from public.store_reports_list();
  if v_rows <> 4 then
    raise exception 'FAIL AC-10: store A must see its 4 reports, saw %', v_rows;
  end if;
  reset role;
  perform pg_temp.act_as('chk_sb');
  select count(*) into v_rows from public.store_reports_list();
  if v_rows <> 1 then
    raise exception 'FAIL AC-10: store B must see its 1 report, saw %', v_rows;
  end if;
  reset role;
  raise notice 'ok   AC-10 each seller sees only the reports of their own store';

  -- ------------------------------------------------------- AC-11 notices
  perform pg_temp.act_as('chk_sa');
  select count(*) into v_rows from public.store_notifications_list();
  if v_rows <> 4 or public.store_notifications_unread_count() <> 4 then
    raise exception 'FAIL AC-11: store A must have 4 unread notices';
  end if;
  select body into v_text from public.store_notifications_list(p_limit => 1);
  select count(*) into v_rows from public.store_notifications_list(p_alerts_only => true);
  if v_rows <> 4 then
    raise exception 'FAIL AC-11: the Alerts tab must hold the report notices, saw %', v_rows;
  end if;
  v_rows := public.store_notifications_mark_all_read();
  if v_rows <> 4 or public.store_notifications_unread_count() <> 0 then
    raise exception 'FAIL AC-11: Mark all as read must clear the 4 notices';
  end if;
  raise notice 'ok   AC-11 notices list, count, Alerts and Mark all as read';
  reset role;

  perform pg_temp.act_as('chk_sb');
  if public.store_notifications_unread_count() <> 1 then
    raise exception 'FAIL AC-11: Mark all as read of store A must not touch store B';
  end if;
  reset role;
  raise notice 'ok   AC-11 one store''s Mark all as read leaves the other store alone';

  perform pg_temp.act_as('chk_b1');
  perform pg_temp.expect('AC-12 a buyer calling a seller function gets not_seller',
    pg_temp.try('select * from public.store_notifications_list()'),
    'err:P0001:not_seller');
  reset role;

  -- ------------------------------------------------------- AC-12 closed tables
  perform pg_temp.act_as('chk_b1');
  perform pg_temp.expect('AC-12 reports is closed to clients',
    pg_temp.try('select * from public.reports'), 'err:42501');
  perform pg_temp.expect('AC-12 report_items is closed to clients',
    pg_temp.try('select * from public.report_items'), 'err:42501');
  perform pg_temp.expect('AC-12 store_notifications is closed to clients',
    pg_temp.try('select * from public.store_notifications'), 'err:42501');
  reset role;

  perform pg_temp.act_as('chk_b1');
  set local role anon;
  perform pg_temp.expect('AC-12 the anon role cannot call submit_report',
    pg_temp.try(pg_temp.submit(r1, o1, 'chk_sa', 'T', 'D', l_a1)), 'err:42501');
  reset role;
end
$chk$;

rollback;
