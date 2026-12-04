-- Decision record: docs/specs/buyer/0011-chat/index.md (build plan task 7)
--
-- SQL checks for chat, migration 0021: AC-11 (delete) and AC-12 (block). Run
-- the whole file in the SQL editor of a TEST or BRANCH database (or with psql)
-- after applying migrations 0014, 0018, 0020 and 0021. It creates its own
-- fixtures, acts as buyers and stores with a fake JWT, and ends with
-- `rollback`, so it leaves no rows behind.
--
-- Output: one NOTICE per check. A failed check raises an error that starts with
-- FAIL and stops the script.

begin;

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

create function pg_temp.try(p_sql text) returns text
language plpgsql as $$
begin
  execute p_sql;
  return 'ok';
exception when others then
  return 'err:' || sqlstate || ':' || sqlerrm;
end;
$$;

insert into public.user_profiles (id, name, username, role, currency, follower_count) values
  ('chk_s1', 'Chk Store 1', 'chk_s1', 'seller', 'TND', 10),
  ('chk_b1', 'Chk Buyer 1', 'chk_b1', 'buyer', 'TND', 0),
  ('chk_b2', 'Chk Buyer 2', 'chk_b2', 'buyer', 'TND', 0);

insert into storage.objects (bucket_id, name) values ('chat-images', 'chk_b1/photo.jpg');

do $chk$
declare
  m1 constant uuid := '00000000-0000-0000-0000-0000000000a1';
  m2 constant uuid := '00000000-0000-0000-0000-0000000000a2';
  m3 constant uuid := '00000000-0000-0000-0000-0000000000a3';
  m4 constant uuid := '00000000-0000-0000-0000-0000000000a4';
  m5 constant uuid := '00000000-0000-0000-0000-0000000000a5';
  v_conv uuid;
  v_path text;
  v_at timestamptz;
  v_row record;
begin
  -- b1 writes to s1: a photo, then a text; s1 answers
  perform pg_temp.act_as('chk_b1');
  perform public.send_message(m1, 'buyer', p_peer_id => 'chk_s1', p_image_path => 'chk_b1/photo.jpg');
  perform public.send_message(m2, 'buyer', p_peer_id => 'chk_s1', p_body => 'hello');
  reset role;
  select id into v_conv from public.conversations where buyer_id = 'chk_b1';
  perform pg_temp.act_as('chk_s1');
  perform public.send_message(m3, 'store', p_conversation_id => v_conv, p_body => 'hi back');
  reset role;
  select last_message_at into v_at from public.conversations where id = v_conv;

  -- ------------------------------------------------------- AC-11 delete
  perform pg_temp.act_as('chk_s1');
  if pg_temp.try(format($q$select public.delete_message(%L)$q$, m2)) <> 'err:P0001:not_found' then
    raise exception 'FAIL AC-11: only the sender may delete a message';
  end if;
  reset role;
  perform pg_temp.act_as('chk_b2');
  if pg_temp.try(format($q$select public.delete_message(%L)$q$, m2)) <> 'err:P0001:not_found' then
    raise exception 'FAIL AC-11: a stranger must get not_found';
  end if;
  reset role;
  raise notice 'ok   AC-11 only the sender can delete';

  -- deleting a photo message returns its path and clears the row
  perform pg_temp.act_as('chk_b1');
  select public.delete_message(m1) into v_path;
  reset role;
  if v_path <> 'chk_b1/photo.jpg' then
    raise exception 'FAIL AC-11: the cleared photo path must come back, got %', v_path;
  end if;
  select * into v_row from public.messages where id = m1;
  if v_row.deleted_at is null or v_row.body is not null or v_row.image_path is not null
     or v_row.product_id is not null then
    raise exception 'FAIL AC-11: a deleted message must be cleared';
  end if;
  raise notice 'ok   AC-11 a delete clears the message and returns the photo path';

  -- an older message does not change the preview; the thread does not move
  if (select last_message_preview from public.conversations where id = v_conv) <> 'hi back' then
    raise exception 'FAIL AC-11: deleting an older message must not change the preview';
  end if;
  if (select last_message_at from public.conversations where id = v_conv) <> v_at
     or (select last_sender_id from public.conversations where id = v_conv) <> 'chk_s1' then
    raise exception 'FAIL AC-11: a delete must not move the thread';
  end if;
  raise notice 'ok   AC-11 a delete never moves the thread';

  -- deleting the newest message changes the preview only
  perform pg_temp.act_as('chk_s1');
  perform public.delete_message(m3);
  reset role;
  if (select last_message_preview from public.conversations where id = v_conv) <> 'Message deleted' then
    raise exception 'FAIL AC-11: deleting the newest message must say Message deleted';
  end if;
  if (select last_message_at from public.conversations where id = v_conv) <> v_at then
    raise exception 'FAIL AC-11: deleting the newest message must not change the time';
  end if;
  raise notice 'ok   AC-11 the preview of a deleted newest message is Message deleted';

  -- twice is a no op
  perform pg_temp.act_as('chk_s1');
  if pg_temp.try(format($q$select public.delete_message(%L)$q$, m3)) <> 'ok' then
    raise exception 'FAIL AC-11: deleting twice must succeed';
  end if;
  reset role;

  -- after 15 minutes
  update public.messages set created_at = clock_timestamp() - interval '16 minutes' where id = m2;
  perform pg_temp.act_as('chk_b1');
  if pg_temp.try(format($q$select public.delete_message(%L)$q$, m2)) <> 'err:P0001:too_late' then
    raise exception 'FAIL AC-11: after 15 minutes the server must say too_late';
  end if;
  reset role;
  raise notice 'ok   AC-11 after 15 minutes the delete is refused with too_late';

  -- ------------------------------------------------------- AC-12 block
  perform pg_temp.act_as('chk_b1');
  perform public.set_conversation_block(v_conv, true);
  reset role;
  perform pg_temp.act_as('chk_b1');
  if pg_temp.try(format($q$select public.send_message(%L, 'buyer', p_conversation_id => %L, p_body => 'x')$q$, m4, v_conv))
     <> 'err:P0001:blocked' then
    raise exception 'FAIL AC-12: the blocker must not send either';
  end if;
  reset role;
  perform pg_temp.act_as('chk_s1');
  if pg_temp.try(format($q$select public.send_message(%L, 'store', p_conversation_id => %L, p_body => 'x')$q$, m4, v_conv))
     <> 'err:P0001:blocked' then
    raise exception 'FAIL AC-12: the blocked person must not send';
  end if;
  -- the blocked person cannot lift it: their call only touches their own flag
  perform public.set_conversation_block(v_conv, false);
  if pg_temp.try(format($q$select public.send_message(%L, 'store', p_conversation_id => %L, p_body => 'x')$q$, m4, v_conv))
     <> 'err:P0001:blocked' then
    raise exception 'FAIL AC-12: only the person who blocked can unblock';
  end if;
  reset role;
  raise notice 'ok   AC-12 a block stops both sides and only the blocker lifts it';

  -- old messages stay readable
  perform pg_temp.act_as('chk_s1');
  if (select count(*) from public.messages where conversation_id = v_conv) <> 3 then
    raise exception 'FAIL AC-12: old messages must stay readable';
  end if;
  reset role;

  -- the blocker lifts it
  perform pg_temp.act_as('chk_b1');
  perform public.set_conversation_block(v_conv, false);
  if pg_temp.try(format($q$select public.send_message(%L, 'buyer', p_conversation_id => %L, p_body => 'back')$q$, m5, v_conv))
     <> 'ok' then
    raise exception 'FAIL AC-12: after unblocking the thread must work again';
  end if;
  reset role;
  raise notice 'ok   AC-12 unblocking reopens the thread';

  -- strangers and sessions
  perform pg_temp.act_as('chk_b2');
  if pg_temp.try(format($q$select public.set_conversation_block(%L, true)$q$, v_conv)) <> 'err:P0001:not_found' then
    raise exception 'FAIL AC-12: a stranger must get not_found';
  end if;
  reset role;
  perform pg_temp.act_as('chk_b1', true);
  if pg_temp.try(format($q$select public.set_conversation_block(%L, true)$q$, v_conv)) <> 'err:P0001:no_session' then
    raise exception 'FAIL AC-12: an anonymous session must get no_session';
  end if;
  reset role;
  raise notice 'ok   AC-12 strangers and anonymous sessions are refused';
end
$chk$;

rollback;
