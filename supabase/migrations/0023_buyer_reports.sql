-- ============================================================
-- 0023: buyer problem reports and the seller's report notices (spec 0021)
-- ============================================================
-- Run against a TEST or BRANCH project first, after 0017. It adds functions,
-- one table, two indexes and storage policies, so nothing existing changes.
-- Rollback:
--   drop function public.store_notifications_mark_all_read();
--   drop function public.store_notifications_unread_count();
--   drop function public.store_notifications_list(boolean, integer, timestamptz, uuid);
--   drop function public.my_report_detail(uuid);
--   drop function public.my_reports_list(uuid, text, integer, timestamptz, uuid);
--   drop function public.submit_report(uuid, uuid, text, text, text, uuid[], text[]);
--   drop policy "buyers upload report attachments" on storage.objects;
--   drop policy "buyers read own report attachments" on storage.objects;
--   drop function public.can_upload_report_file(text, text);
--   drop function public.owns_report_file(text);
--   drop table public.store_notifications;
--   drop index public.reports_one_unsolved_idx;
--   drop index public.reports_reporter_idx;
--
-- Same convention as supabase/AGENTS.md: security definer, empty search_path,
-- execute revoked from public and anon and granted to authenticated only.
-- Refusals are raised as the whole error message: no_session, not_found,
-- bad_title, bad_description, bad_items, bad_attachments, already_reported,
-- rate_limited, bad_status, bad_cursor, not_seller.

-- ------------------------------------------------------------
-- 1. indexes on reports
-- ------------------------------------------------------------
-- One unsolved report at a time for one buyer, one order and one store.
create unique index if not exists reports_one_unsolved_idx
  on public.reports (order_id, store_id, reporter_id)
  where status = 'unsolved';

-- My reports: the buyer's list, newest first.
create index if not exists reports_reporter_idx
  on public.reports (reporter_id, created_at desc, id desc);

-- ------------------------------------------------------------
-- 2. store_notifications
-- ------------------------------------------------------------
-- The seller's Notifications feed. Only newReport has a writer today (the
-- submit_report function below). Order and stock notices add their type to
-- the check when their own specs are built.
create table if not exists public.store_notifications (
  id uuid primary key default gen_random_uuid(),
  -- The seller's Clerk id. No foreign key, same as orders.user_id.
  store_id text not null,
  type text not null check (type in ('newReport')),
  title text not null,
  body text not null,
  -- The report this notice is about. It goes away with the report.
  resource_id uuid references public.reports (id) on delete cascade,
  is_read boolean not null default false,
  created_at timestamptz not null default now()
);

create index if not exists store_notifications_list_idx
  on public.store_notifications (store_id, created_at desc, id desc);

alter table public.store_notifications enable row level security;
revoke all on public.store_notifications from anon, authenticated;

-- ------------------------------------------------------------
-- 3. storage: report-attachments for buyers
-- ------------------------------------------------------------
-- reports and report_items are closed to clients, so the policies below ask
-- two small security definer helpers instead of reading the tables themselves.
create or replace function public.can_upload_report_file(
  p_store_id text,
  p_buyer_id text
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.store_orders as so
    join public.orders as o on o.id = so.order_id
    where so.store_id = p_store_id and o.user_id = p_buyer_id
  );
$$;

revoke all on function public.can_upload_report_file(text, text)
  from public, anon;
grant execute on function public.can_upload_report_file(text, text)
  to authenticated;

create or replace function public.owns_report_file(p_path text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.reports as r
    where r.reporter_id = (select auth.jwt() ->> 'sub')
      and p_path = any (r.attachment_paths)
  );
$$;

revoke all on function public.owns_report_file(text) from public, anon;
grant execute on function public.owns_report_file(text) to authenticated;

-- Upload only into <store id>/<uuid>/ where that store sold in one of the
-- buyer's orders, never as an anonymous session. There is no update policy,
-- so a file can never be overwritten.
drop policy if exists "buyers upload report attachments" on storage.objects;
create policy "buyers upload report attachments"
on storage.objects for insert
to authenticated
with check (
  bucket_id = 'report-attachments'
  and coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false) = false
  and (storage.foldername(name))[2] ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
  and public.can_upload_report_file(
    (storage.foldername(name))[1],
    (select auth.jwt() ->> 'sub')
  )
);

-- A buyer reads a file only when one of their own reports lists it. The
-- seller policy from 0017 stays.
drop policy if exists "buyers read own report attachments" on storage.objects;
create policy "buyers read own report attachments"
on storage.objects for select
to authenticated
using (
  bucket_id = 'report-attachments'
  and public.owns_report_file(name)
);

-- ------------------------------------------------------------
-- 4. submit_report
-- ------------------------------------------------------------
-- The only way a report is created. Order of checks: session, a repeat of the
-- same report id (returned unchanged), the order and the store, the text, the
-- items, the photo paths, the rate limit, then the insert. One transaction.
create or replace function public.submit_report(
  p_report_id uuid,
  p_order_id uuid,
  p_store_id text,
  p_title text,
  p_description text,
  p_order_item_ids uuid[],
  p_attachment_paths text[] default '{}'
)
returns table (
  id uuid,
  report_number bigint,
  status text,
  created_at timestamptz
)
language plpgsql
security definer
set search_path = ''
as $$
#variable_conflict use_column
declare
  v_user text := auth.jwt() ->> 'sub';
  v_title text := btrim(coalesce(p_title, ''));
  v_description text := btrim(coalesce(p_description, ''));
  v_items uuid[];
  v_paths text[] := coalesce(p_attachment_paths, '{}');
  v_path text;
  v_prefix text := p_store_id || '/' || p_report_id::text || '/';
  v_report public.reports;
begin
  if v_user is null
     or coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false) then
    raise exception 'no_session';
  end if;

  -- A retry with the same id returns the stored report, before the rate limit
  -- and the duplicate check can refuse it.
  select * into v_report from public.reports as r where r.id = p_report_id;
  if found then
    if v_report.reporter_id <> v_user then
      raise exception 'not_found';
    end if;
    return query
    select v_report.id, v_report.report_number, v_report.status,
           v_report.created_at;
    return;
  end if;

  if not exists (
    select 1
    from public.orders as o
    join public.store_orders as so on so.order_id = o.id
    where o.id = p_order_id and o.user_id = v_user and so.store_id = p_store_id
  ) then
    raise exception 'not_found';
  end if;

  if char_length(v_title) not between 1 and 120 then
    raise exception 'bad_title';
  end if;
  if char_length(v_description) not between 1 and 2000 then
    raise exception 'bad_description';
  end if;

  select coalesce(array_agg(distinct x), '{}') into v_items
  from unnest(coalesce(p_order_item_ids, '{}')) as x;
  if cardinality(v_items) = 0
     or (
       select count(*)
       from public.order_items as oi
       where oi.id = any (v_items)
         and oi.order_id = p_order_id
         and oi.store_id = p_store_id
     ) <> cardinality(v_items) then
    raise exception 'bad_items';
  end if;

  if cardinality(v_paths) > 6 then
    raise exception 'bad_attachments';
  end if;
  foreach v_path in array v_paths loop
    if v_path is null
       or position('..' in v_path) > 0
       or char_length(v_path) <= char_length(v_prefix)
       or left(v_path, char_length(v_prefix)) <> v_prefix
       or not exists (
         select 1
         from storage.objects as so
         where so.bucket_id = 'report-attachments' and so.name = v_path
       ) then
      raise exception 'bad_attachments';
    end if;
  end loop;

  if (
    select count(*)
    from public.reports as r
    where r.reporter_id = v_user and r.created_at > now() - interval '1 hour'
  ) >= 5 then
    raise exception 'rate_limited';
  end if;

  begin
    insert into public.reports (
      id, order_id, store_id, reporter_id, title, description, attachment_paths
    )
    values (
      p_report_id, p_order_id, p_store_id, v_user, v_title, v_description,
      v_paths
    )
    returning * into v_report;
  exception when unique_violation then
    -- A second device sent the same id a moment earlier: that is a retry.
    select * into v_report from public.reports as r where r.id = p_report_id;
    if found and v_report.reporter_id = v_user then
      return query
      select v_report.id, v_report.report_number, v_report.status,
             v_report.created_at;
      return;
    end if;
    raise exception 'already_reported';
  end;

  insert into public.report_items (report_id, order_item_id, order_id, store_id)
  select v_report.id, x, p_order_id, p_store_id from unnest(v_items) as x;

  insert into public.store_notifications (
    store_id, type, title, body, resource_id
  )
  values (
    p_store_id,
    'newReport',
    'New report',
    '#R-' || lpad(v_report.report_number::text, 4, '0') || ' · ' || v_title,
    v_report.id
  );

  return query
  select v_report.id, v_report.report_number, v_report.status,
         v_report.created_at;
end;
$$;

revoke all on function public.submit_report(
  uuid, uuid, text, text, text, uuid[], text[]
) from public, anon;
grant execute on function public.submit_report(
  uuid, uuid, text, text, text, uuid[], text[]
) to authenticated;

-- ------------------------------------------------------------
-- 5. my_reports_list
-- ------------------------------------------------------------
-- The caller's own reports, newest first, paged by (created_at, id). Pass
-- p_order_id to see one order's reports only (the receipt icon does). The
-- store name and logo come from the seller's profile. No column returns the
-- caller's account id.
create or replace function public.my_reports_list(
  p_order_id uuid default null,
  p_status text default null,
  p_limit integer default 20,
  p_cursor_created_at timestamptz default null,
  p_cursor_id uuid default null
)
returns table (
  id uuid,
  report_number bigint,
  created_at timestamptz,
  status text,
  title text,
  description text,
  store_id text,
  store_name text,
  store_logo_url text,
  first_item_title text,
  item_count bigint,
  order_id uuid,
  order_number bigint
)
language plpgsql
stable
security definer
set search_path = ''
as $$
#variable_conflict use_column
declare
  v_user text := auth.jwt() ->> 'sub';
  v_limit integer := least(greatest(coalesce(p_limit, 20), 1), 50);
begin
  if v_user is null
     or coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false) then
    raise exception 'no_session';
  end if;
  if p_status is not null and p_status not in ('unsolved', 'resolved') then
    raise exception 'bad_status';
  end if;
  if (p_cursor_created_at is null) <> (p_cursor_id is null) then
    raise exception 'bad_cursor';
  end if;

  return query
  select
    r.id,
    r.report_number,
    r.created_at,
    r.status,
    r.title,
    r.description,
    r.store_id,
    coalesce(up.name, i.store_name, 'Store'),
    up.avatar_url,
    i.first_title,
    i.item_count,
    r.order_id,
    o.order_number
  from public.reports as r
  join public.orders as o on o.id = r.order_id
  left join public.user_profiles as up on up.id = r.store_id
  cross join lateral (
    select
      (array_agg(oi.title order by oi.id))[1] as first_title,
      (array_agg(oi.store_name order by oi.id))[1] as store_name,
      count(*) as item_count
    from public.report_items as ri
    join public.order_items as oi on oi.id = ri.order_item_id
    where ri.report_id = r.id
  ) as i
  where r.reporter_id = v_user
    and (p_order_id is null or r.order_id = p_order_id)
    and (p_status is null or r.status = p_status)
    and (
      p_cursor_created_at is null
      or (r.created_at, r.id) < (p_cursor_created_at, p_cursor_id)
    )
  order by r.created_at desc, r.id desc
  limit v_limit;
end;
$$;

revoke all on function public.my_reports_list(
  uuid, text, integer, timestamptz, uuid
) from public, anon;
grant execute on function public.my_reports_list(
  uuid, text, integer, timestamptz, uuid
) to authenticated;

-- ------------------------------------------------------------
-- 6. my_report_detail
-- ------------------------------------------------------------
-- One of the caller's reports with its products and attachment paths (the app
-- turns the paths into signed links). Another buyer's id and an unknown id
-- give the same not_found.
create or replace function public.my_report_detail(p_report_id uuid)
returns table (
  id uuid,
  report_number bigint,
  created_at timestamptz,
  resolved_at timestamptz,
  status text,
  title text,
  description text,
  store_id text,
  store_name text,
  store_logo_url text,
  order_id uuid,
  order_number bigint,
  purchased_at timestamptz,
  items jsonb,
  attachment_paths text[]
)
language plpgsql
stable
security definer
set search_path = ''
as $$
#variable_conflict use_column
declare
  v_user text := auth.jwt() ->> 'sub';
begin
  if v_user is null
     or coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false) then
    raise exception 'no_session';
  end if;

  return query
  select
    r.id,
    r.report_number,
    r.created_at,
    r.resolved_at,
    r.status,
    r.title,
    r.description,
    r.store_id,
    coalesce(up.name, i.store_name, 'Store'),
    up.avatar_url,
    r.order_id,
    o.order_number,
    o.created_at,
    i.items,
    r.attachment_paths
  from public.reports as r
  join public.orders as o on o.id = r.order_id
  left join public.user_profiles as up on up.id = r.store_id
  cross join lateral (
    select
      coalesce(
        jsonb_agg(
          jsonb_build_object('title', oi.title, 'image_url', oi.image_url)
          order by oi.id
        ),
        '[]'::jsonb
      ) as items,
      (array_agg(oi.store_name order by oi.id))[1] as store_name
    from public.report_items as ri
    join public.order_items as oi on oi.id = ri.order_item_id
    where ri.report_id = r.id
  ) as i
  where r.id = p_report_id and r.reporter_id = v_user;

  if not found then
    raise exception 'not_found';
  end if;
end;
$$;

revoke all on function public.my_report_detail(uuid) from public, anon;
grant execute on function public.my_report_detail(uuid) to authenticated;

-- ------------------------------------------------------------
-- 7. the seller's notices
-- ------------------------------------------------------------
-- p_alerts_only is the Alerts tab: the types that need action, which is only
-- newReport until the stock type exists.
create or replace function public.store_notifications_list(
  p_alerts_only boolean default false,
  p_limit integer default 20,
  p_cursor_created_at timestamptz default null,
  p_cursor_id uuid default null
)
returns table (
  id uuid,
  type text,
  title text,
  body text,
  is_read boolean,
  created_at timestamptz,
  resource_id uuid
)
language plpgsql
stable
security definer
set search_path = ''
as $$
#variable_conflict use_column
declare
  v_store text := public.require_seller();
  v_limit integer := least(greatest(coalesce(p_limit, 20), 1), 50);
begin
  if (p_cursor_created_at is null) <> (p_cursor_id is null) then
    raise exception 'bad_cursor';
  end if;

  return query
  select n.id, n.type, n.title, n.body, n.is_read, n.created_at, n.resource_id
  from public.store_notifications as n
  where n.store_id = v_store
    and (not coalesce(p_alerts_only, false) or n.type in ('newReport'))
    and (
      p_cursor_created_at is null
      or (n.created_at, n.id) < (p_cursor_created_at, p_cursor_id)
    )
  order by n.created_at desc, n.id desc
  limit v_limit;
end;
$$;

revoke all on function public.store_notifications_list(
  boolean, integer, timestamptz, uuid
) from public, anon;
grant execute on function public.store_notifications_list(
  boolean, integer, timestamptz, uuid
) to authenticated;

create or replace function public.store_notifications_unread_count()
returns integer
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_store text := public.require_seller();
begin
  return (
    select count(*)::integer
    from public.store_notifications as n
    where n.store_id = v_store and not n.is_read
  );
end;
$$;

revoke all on function public.store_notifications_unread_count()
  from public, anon;
grant execute on function public.store_notifications_unread_count()
  to authenticated;

create or replace function public.store_notifications_mark_all_read()
returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_store text := public.require_seller();
  v_changed integer;
begin
  update public.store_notifications as n
  set is_read = true
  where n.store_id = v_store and not n.is_read;
  get diagnostics v_changed = row_count;
  return v_changed;
end;
$$;

revoke all on function public.store_notifications_mark_all_read()
  from public, anon;
grant execute on function public.store_notifications_mark_all_read()
  to authenticated;
