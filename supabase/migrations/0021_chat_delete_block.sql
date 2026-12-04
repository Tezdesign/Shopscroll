-- ============================================================
-- 0021: delete a message, block and unblock (spec 0011, task 7)
-- ============================================================
-- Run against a TEST or BRANCH project first, after 0020. It only adds two
-- functions and changes no table.
--
-- What it adds:
--   1. delete_message: the sender clears a message within 15 minutes. The text,
--      the photo reference and the product are cleared and deleted_at is set.
--      It returns the photo path it cleared so the app can remove the file. A
--      delete never moves last_message_at or last_sender_id; when the deleted
--      message is the newest one the thread preview becomes 'Message deleted'.
--   2. set_conversation_block: either person sets or clears their own block
--      flag. send_message already refuses while either flag is set, so a
--      block stops both sides, and only the person who set a flag can clear it.
--
-- Refusals are the whole error message: no_session, no_profile, not_found,
-- too_late.
--
-- Rollback: drop function public.delete_message(uuid);
-- drop function public.set_conversation_block(uuid, boolean);

create or replace function public.delete_message(p_message_id uuid)
returns text
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user text := public.chat_caller();
  v_msg public.messages;
  v_conv public.conversations;
  v_path text;
begin
  select * into v_msg from public.messages where id = p_message_id;
  if not found or v_msg.sender_id <> v_user then
    raise exception 'not_found';
  end if;

  -- Lock the thread first, like every other write, then look at the message.
  select * into v_conv from public.conversations
  where id = v_msg.conversation_id and (buyer_id = v_user or store_id = v_user)
  for update;
  if not found then
    raise exception 'not_found';
  end if;

  select * into v_msg from public.messages where id = p_message_id;
  -- Deleting twice is a no op that succeeds.
  if v_msg.deleted_at is not null then
    return null;
  end if;
  if clock_timestamp() - v_msg.created_at > interval '15 minutes' then
    raise exception 'too_late';
  end if;

  v_path := v_msg.image_path;
  update public.messages
  set body = null, image_path = null, product_id = null, deleted_at = clock_timestamp()
  where id = p_message_id;

  -- Only the preview changes, and only when this was the newest message.
  if not exists (
    select 1 from public.messages as m
    where m.conversation_id = v_conv.id
      and (m.created_at, m.id) > (v_msg.created_at, v_msg.id)
  ) then
    update public.conversations
    set last_message_preview = 'Message deleted'
    where id = v_conv.id;
  end if;

  return v_path;
end;
$$;

revoke all on function public.delete_message(uuid) from public, anon;
grant execute on function public.delete_message(uuid) to authenticated;

create or replace function public.set_conversation_block(
  p_conversation_id uuid,
  p_blocked boolean
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user text := public.chat_caller();
  v_conv public.conversations;
begin
  if p_blocked is null then
    raise exception 'not_allowed';
  end if;
  select * into v_conv from public.conversations
  where id = p_conversation_id and (buyer_id = v_user or store_id = v_user)
  for update;
  if not found then
    raise exception 'not_found';
  end if;

  -- Each person owns one flag and can change only that one.
  if v_conv.buyer_id = v_user then
    update public.conversations set buyer_blocked = p_blocked where id = v_conv.id;
  else
    update public.conversations set store_blocked = p_blocked where id = v_conv.id;
  end if;
end;
$$;

revoke all on function public.set_conversation_block(uuid, boolean) from public, anon;
grant execute on function public.set_conversation_block(uuid, boolean) to authenticated;
