begin;

-- Run after employee_app_authentication.sql,
-- employee_app_data_access.sql, and employee_app_messaging.sql.

do $$
begin
  if to_regclass('public.employee_app_session') is null
    or to_regclass('public.employee_account') is null
    or to_regclass('public.employee') is null
    or to_regclass('public.employee_app_chat_participant') is null
    or to_regclass('public.employee_app_chat_message') is null
    or to_regclass('realtime.messages') is null
    or to_regprocedure('realtime.send(jsonb, text, text, boolean)') is null then
    raise exception
      'Apply employee app authentication, data access, messaging, and Supabase Realtime prerequisites first';
  end if;
end;
$$;

create or replace function public.employee_app_chat_can_receive_topic(
  p_topic text
)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.employee_app_session as app_session
    join public.employee_account as account
      on account.id = app_session.employee_account_id
    join public.employee as employee
      on employee.id = account.employee_id
    where p_topic = 'employee-chat:' || app_session.session_token::text
      and app_session.expires_at > now()
      and employee.employment_status = 'active'
  );
$$;

revoke all on function public.employee_app_chat_can_receive_topic(text)
  from public, anon, authenticated;
grant execute on function public.employee_app_chat_can_receive_topic(text)
  to anon, authenticated;

drop policy if exists employee_app_chat_realtime_receive
  on realtime.messages;

create policy employee_app_chat_realtime_receive
on realtime.messages
for select
to anon, authenticated
using (
  extension = 'broadcast'
  and public.employee_app_chat_can_receive_topic(realtime.topic())
);

create or replace function public.employee_app_chat_broadcast_new_message()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_session record;
begin
  for v_session in
    select app_session.session_token
    from public.employee_app_chat_participant as participant
    join public.employee as employee
      on employee.id = participant.employee_id
    join public.employee_account as account
      on account.employee_id = employee.id
    join public.employee_app_session as app_session
      on app_session.employee_account_id = account.id
    where participant.conversation_id = new.conversation_id
      and participant.left_at is null
      and participant.joined_at <= new.sent_at
      and employee.employment_status = 'active'
      and app_session.expires_at > now()
  loop
    perform realtime.send(
      payload => jsonb_build_object(
        'conversation_id', new.conversation_id,
        'message_id', new.id,
        'sender_employee_id', new.sender_employee_id,
        'message_body', new.body,
        'sent_at', new.sent_at
      ),
      event => 'new_message',
      topic => 'employee-chat:' || v_session.session_token::text,
      private => true
    );
  end loop;

  return new;
end;
$$;

revoke all on function public.employee_app_chat_broadcast_new_message()
  from public, anon, authenticated;

drop trigger if exists employee_app_chat_broadcast_new_message
  on public.employee_app_chat_message;

create trigger employee_app_chat_broadcast_new_message
after insert on public.employee_app_chat_message
for each row
execute function public.employee_app_chat_broadcast_new_message();

commit;
