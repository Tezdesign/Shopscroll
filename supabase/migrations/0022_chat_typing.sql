-- ============================================================
-- 0022: typing hints over a private Realtime channel (spec 0011, task 4)
-- ============================================================
-- Run against a TEST or BRANCH project first, after 0021. It only adds two
-- policies on realtime.messages and changes no table of ours.
--
-- A person who types sends a small 'typing' broadcast on the private topic
-- 'chat:<conversation id>'. Nothing is stored. The policies let only the two
-- people of that thread join the topic and send on it, so a stranger can
-- neither listen nor write.
--
-- Rollback: drop policy chat_typing_select on realtime.messages;
-- drop policy chat_typing_insert on realtime.messages;

drop policy if exists chat_typing_select on realtime.messages;
create policy chat_typing_select on realtime.messages
  for select to authenticated
  using (
    realtime.messages.extension = 'broadcast'
    and exists (
      select 1 from public.conversations as c
      where 'chat:' || c.id::text = (select realtime.topic())
        and (
          c.buyer_id = (select auth.jwt() ->> 'sub')
          or c.store_id = (select auth.jwt() ->> 'sub')
        )
    )
  );

drop policy if exists chat_typing_insert on realtime.messages;
create policy chat_typing_insert on realtime.messages
  for insert to authenticated
  with check (
    realtime.messages.extension = 'broadcast'
    and exists (
      select 1 from public.conversations as c
      where 'chat:' || c.id::text = (select realtime.topic())
        and (
          c.buyer_id = (select auth.jwt() ->> 'sub')
          or c.store_id = (select auth.jwt() ->> 'sub')
        )
    )
  );
