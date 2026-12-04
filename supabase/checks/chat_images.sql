-- Decision record: docs/specs/buyer/0011-chat/index.md (build plan task 6)
--
-- SQL checks for chat, migration 0020: AC-9 and AC-13 (photos). Run the whole
-- file in the SQL editor of a TEST or BRANCH database (or with psql) after
-- applying migrations 0014, 0018 and 0020. It creates its own fixtures, acts as
-- buyers and stores with a fake JWT, and ends with `rollback`, so it leaves no
-- rows behind.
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

create function pg_temp.send_photo(p_to text, p_path text, p_body text default null)
returns text language sql as $$
  select format(
    $q$select public.send_message(gen_random_uuid(), 'buyer', p_peer_id => %L, p_body => %L, p_image_path => %L)$q$,
    p_to, p_body, p_path)
$$;

insert into public.user_profiles (id, name, username, role, currency, follower_count) values
  ('chk_s1', 'Chk Store 1', 'chk_s1', 'seller', 'TND', 10),
  ('chk_b1', 'Chk Buyer 1', 'chk_b1', 'buyer', 'TND', 0),
  ('chk_b2', 'Chk Buyer 2', 'chk_b2', 'buyer', 'TND', 0);

-- Files, created as the table owner. b1 uploaded one photo.
insert into storage.objects (bucket_id, name) values
  ('chat-images', 'chk_b1/photo.jpg'),
  ('chat-images', 'chk_b2/other.jpg');

do $chk$
declare
  v_text text;
  v_count integer;
begin
  -- ------------------------------------------------------- AC-13 photo path
  perform pg_temp.act_as('chk_b1');
  if pg_temp.try(pg_temp.send_photo('chk_s1', 'chk_b1/photo.jpg')) <> 'ok' then
    raise exception 'FAIL AC-9: a photo the sender uploaded must send';
  end if;
  raise notice 'ok   AC-9 a photo with no text sends';

  for v_text in
    select unnest(array[
      'chk_b2/other.jpg',            -- somebody else's folder
      'chk_b1/missing.jpg',          -- not uploaded
      'chk_b1/sub/photo.jpg',        -- three parts
      'chk_b1/../chk_b2/other.jpg',  -- parent folder
      'photo.jpg',                   -- one part
      'chk_b1/'                      -- no file name
    ])
  loop
    if pg_temp.try(pg_temp.send_photo('chk_s1', v_text)) <> 'err:P0001:bad_image' then
      raise exception 'FAIL AC-13: the path % must be bad_image', v_text;
    end if;
  end loop;
  raise notice 'ok   AC-13 a bad photo path is refused';
  reset role;

  -- the message and the thread preview
  select count(*) into v_count from public.messages
  where sender_id = 'chk_b1' and image_path = 'chk_b1/photo.jpg';
  if v_count <> 1 then
    raise exception 'FAIL AC-9: the photo message must be stored once';
  end if;
  if (select last_message_preview from public.conversations where buyer_id = 'chk_b1') <> 'Photo' then
    raise exception 'FAIL AC-9: the preview of a photo is Photo';
  end if;
  raise notice 'ok   AC-9 the photo is stored and the preview says Photo';

  -- ------------------------------------------------------- storage policies
  perform pg_temp.act_as('chk_b1');
  select count(*) into v_count from storage.objects where bucket_id = 'chat-images';
  if v_count <> 1 then
    raise exception 'FAIL AC-9: b1 must read only their own folder here, saw %', v_count;
  end if;
  if pg_temp.try($q$insert into storage.objects (bucket_id, name) values ('chat-images', 'chk_b2/x.jpg')$q$)
     not like 'err:42501%' then
    raise exception 'FAIL AC-9: writing in another person''s folder must be refused';
  end if;
  if pg_temp.try($q$insert into storage.objects (bucket_id, name) values ('chat-images', 'chk_b1/new.jpg')$q$) <> 'ok' then
    raise exception 'FAIL AC-9: writing in one''s own folder must work';
  end if;
  reset role;
  raise notice 'ok   AC-9 a person writes only in their own folder';

  -- the store of the thread reads the photo, a stranger does not
  perform pg_temp.act_as('chk_s1');
  select count(*) into v_count from storage.objects
  where bucket_id = 'chat-images' and name = 'chk_b1/photo.jpg';
  if v_count <> 1 then
    raise exception 'FAIL AC-9: the store of the thread must read the photo';
  end if;
  reset role;
  perform pg_temp.act_as('chk_b2');
  select count(*) into v_count from storage.objects
  where bucket_id = 'chat-images' and name = 'chk_b1/photo.jpg';
  if v_count <> 0 then
    raise exception 'FAIL AC-9: a stranger must not read the photo';
  end if;
  reset role;
  raise notice 'ok   AC-9 only the two people of the thread read the photo';

  -- an anonymous session cannot write
  perform pg_temp.act_as('chk_b1', true);
  if pg_temp.try($q$insert into storage.objects (bucket_id, name) values ('chat-images', 'chk_b1/anon.jpg')$q$)
     not like 'err:42501%' then
    raise exception 'FAIL AC-9: an anonymous session must not upload';
  end if;
  reset role;
  raise notice 'ok   AC-9 an anonymous session cannot upload';
end
$chk$;

rollback;
