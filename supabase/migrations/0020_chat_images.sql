-- ============================================================
-- 0020: chat photos (spec 0011, task 6)
-- ============================================================
-- Run against a TEST or BRANCH project first, after 0019. It adds a private
-- storage bucket and its policies, and replaces send_message so a photo path
-- is accepted. Everything else in send_message is the 0018 text, unchanged.
--
-- What it adds:
--   1. The private chat-images bucket (5 MB, JPEG, PNG and WebP).
--   2. Storage policies on that bucket: a person writes and deletes only in
--      their own folder (never an anonymous session, never an overwrite), and
--      reads a file only when it is their own or it belongs to a message in a
--      thread they are in.
--   3. send_message: a photo path must be exactly '<sender id>/<file>' for a
--      file that exists in the bucket (else bad_image), and a message with a
--      photo is no longer 'empty'.
--
-- Rollback: put back the 0018 send_message, drop the four policies below and
-- remove the bucket (its files first).

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'chat-images', 'chat-images', false, 5242880,
  array['image/jpeg', 'image/png', 'image/webp']
)
on conflict (id) do update
set public = false,
    file_size_limit = 5242880,
    allowed_mime_types = array['image/jpeg', 'image/png', 'image/webp'];

drop policy if exists chat_images_insert on storage.objects;
create policy chat_images_insert on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'chat-images'
    and coalesce((auth.jwt() ->> 'is_anonymous')::boolean, false) = false
    and (storage.foldername(name))[1] = (select auth.jwt() ->> 'sub')
  );

drop policy if exists chat_images_delete on storage.objects;
create policy chat_images_delete on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'chat-images'
    and (storage.foldername(name))[1] = (select auth.jwt() ->> 'sub')
  );

-- Read: one's own folder, or a photo that a message of one's own thread points
-- to. There is no update policy, so a file can never be overwritten.
drop policy if exists chat_images_select on storage.objects;
create policy chat_images_select on storage.objects
  for select to authenticated
  using (
    bucket_id = 'chat-images'
    and (
      (storage.foldername(name))[1] = (select auth.jwt() ->> 'sub')
      or exists (
        select 1
        from public.messages as m
        join public.conversations as c on c.id = m.conversation_id
        where m.image_path = storage.objects.name
          and (
            c.buyer_id = (select auth.jwt() ->> 'sub')
            or c.store_id = (select auth.jwt() ->> 'sub')
          )
      )
    )
  );

create or replace function public.send_message(
  p_message_id uuid,
  p_as text,
  p_conversation_id uuid default null,
  p_peer_id text default null,
  p_order_id uuid default null,
  p_body text default null,
  p_image_path text default null,
  p_product_id uuid default null
)
returns public.messages
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user text := public.chat_caller();
  v_old public.messages;
  v_conv public.conversations;
  v_body text;
  v_buyer text;
  v_store text;
  v_msg public.messages;
begin
  if p_message_id is null or p_as is null or p_as not in ('buyer', 'store') then
    raise exception 'not_allowed';
  end if;

  -- 2. A repeat. It comes before every other check, so a message that was
  -- stored but whose reply was lost never comes back as blocked or rate_limited.
  select * into v_old from public.messages where id = p_message_id;
  if found then
    select * into v_conv from public.conversations where id = v_old.conversation_id;
    if v_old.sender_id <> v_user
       or (p_as = 'buyer' and v_conv.buyer_id <> v_user)
       or (p_as = 'store' and v_conv.store_id <> v_user)
       or (p_conversation_id is not null and p_conversation_id <> v_old.conversation_id)
       or (p_peer_id is not null and p_peer_id <> v_conv.store_id)
       or (p_order_id is not null and v_conv.buyer_id is distinct from (
             select o.user_id from public.orders as o where o.id = p_order_id)) then
      raise exception 'conflict';
    end if;
    return v_old;
  end if;

  -- 3. One lock per sender, so parallel sends cannot go over the limits.
  perform pg_advisory_xact_lock(hashtextextended('chat_send:' || v_user, 0));
  if (
    select count(*) from public.messages
    where sender_id = v_user and created_at > clock_timestamp() - interval '1 minute'
  ) >= 30 then
    raise exception 'rate_limited';
  end if;

  -- 4. The thread.
  if p_conversation_id is not null then
    select * into v_conv from public.conversations
    where id = p_conversation_id
      and ((p_as = 'buyer' and buyer_id = v_user) or (p_as = 'store' and store_id = v_user));
    if not found then
      raise exception 'not_found';
    end if;
  else
    if p_as = 'buyer' then
      if p_peer_id is null then
        raise exception 'not_found';
      end if;
      if p_peer_id = v_user then
        raise exception 'not_allowed';
      end if;
      if not exists (
        select 1 from public.user_profiles where id = p_peer_id and role = 'seller'
      ) then
        raise exception 'not_found';
      end if;
      v_buyer := v_user;
      v_store := p_peer_id;
    else
      if p_order_id is null then
        raise exception 'not_found';
      end if;
      if not (select public.is_seller()) then
        raise exception 'not_allowed';
      end if;
      select o.user_id into v_buyer
      from public.orders as o
      join public.store_orders as so on so.order_id = o.id and so.store_id = v_user
      where o.id = p_order_id;
      if v_buyer is null or v_buyer = v_user then
        raise exception 'not_allowed';
      end if;
      v_store := v_user;
    end if;

    select * into v_conv from public.conversations
    where buyer_id = v_buyer and store_id = v_store;
    if not found then
      if (
        select count(*) from public.conversations
        where created_by = v_user and created_at > clock_timestamp() - interval '1 day'
      ) >= 20 then
        raise exception 'rate_limited';
      end if;
      -- A race with the other side creating the same pair ends with one row.
      insert into public.conversations (buyer_id, store_id, created_by, last_sender_id)
      values (v_buyer, v_store, v_user, v_user)
      on conflict (buyer_id, store_id) do nothing;
      select * into v_conv from public.conversations
      where buyer_id = v_buyer and store_id = v_store;
    end if;
  end if;

  -- 5. Lock the thread, then look at the block flags under the lock.
  select * into v_conv from public.conversations where id = v_conv.id for update;
  if v_conv.buyer_blocked or v_conv.store_blocked then
    raise exception 'blocked';
  end if;

  -- 6. Content.
  v_body := nullif(btrim(coalesce(p_body, '')), '');
  if v_body is not null and char_length(v_body) > 2000 then
    raise exception 'too_long';
  end if;
  -- A photo path is exactly '<sender id>/<file>' (two parts, no '..') for a file
  -- the sender uploaded to the private chat-images bucket (spec 0011, AC-13).
  if p_image_path is not null then
    if split_part(p_image_path, '/', 1) <> v_user
       or split_part(p_image_path, '/', 2) = ''
       or split_part(p_image_path, '/', 3) <> ''
       or position('..' in p_image_path) > 0
       or not exists (
         select 1 from storage.objects as o
         where o.bucket_id = 'chat-images' and o.name = p_image_path
       ) then
      raise exception 'bad_image';
    end if;
  end if;
  if p_product_id is not null
     and not exists (select 1 from public.products where id = p_product_id) then
    raise exception 'not_found';
  end if;
  if v_body is null and p_image_path is null and p_product_id is null then
    raise exception 'empty';
  end if;

  -- 7. Store the message and copy the preview, time and sender to the thread.
  insert into public.messages (id, conversation_id, sender_id, body, image_path, product_id, created_at)
  values (p_message_id, v_conv.id, v_user, v_body, p_image_path, p_product_id, clock_timestamp())
  returning * into v_msg;

  update public.conversations
  set last_message_at = v_msg.created_at,
      last_sender_id = v_user,
      last_message_preview = left(
        coalesce(v_body, case when p_image_path is not null then 'Photo' else 'Product' end),
        120)
  where id = v_conv.id;

  return v_msg;
end;
$$;

revoke all on function public.send_message(
  uuid, text, uuid, text, uuid, text, text, uuid
) from public, anon;
grant execute on function public.send_message(
  uuid, text, uuid, text, uuid, text, text, uuid
) to authenticated;
