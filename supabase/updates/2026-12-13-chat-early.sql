-- EthioCarry update, 13 Dec 2026: the chat opens as soon as the sender picks
-- a traveler, so the traveler can ask questions before accepting.
-- Run once in Supabase → SQL Editor, after 2026-11-28-chat.sql. Safe to run again.

-- Writing is allowed from the moment the sender picks the traveler (so the
-- traveler can ask questions before accepting), while the match is accepted,
-- and for 14 days after it was completed (delivered) or cancelled after accepting.
create or replace function public.chat_open(p_match bigint)
returns boolean language sql stable security definer set search_path = '' as $$
  select m.status in ('proposed', 'accepted')
      or (m.status = 'completed' and m.completed_at > now() - interval '14 days')
      or (m.status = 'cancelled' and m.responded_at is not null and m.cancelled_at > now() - interval '14 days')
    from public.matches m where m.id = p_match;
$$;

-- Can I read this chat? Its two people and the admin.
create or replace function public.can_read_chat(p_match bigint)
returns boolean language sql stable security definer set search_path = '' as $$
  select public.is_admin() or public.match_role(p_match) is not null;
$$;


-- My matches now also returns the last message (for the Messages inbox).
drop function if exists public.my_matches(boolean);
-- Everything the "My matches" page and the chat header need, for the
-- logged-in person (or any match, for the admin with p_all).
create function public.my_matches(p_all boolean default false)
returns table (match_id bigint, my_role text, status text, created_at timestamptz, responded_at timestamptz,
               other_first_name text, other_rating jsonb, sender_name text, traveler_name text,
               item_request_id bigint, trip_request_id bigint, direction public.request_dir, city text, home_city text,
               item_type public.item_type, weight_kg numeric, flight_date date, item_status public.request_status,
               handed_over boolean, chat_open boolean, can_chat boolean,
               unread integer, last_message_at timestamptz, other_last_read timestamptz,
               last_body text, last_from_me boolean, last_has_photo boolean)
language sql stable security definer set search_path = '' as $$
  select m.id,
         case when s.user_id = auth.uid() then 'sender' when t.user_id = auth.uid() then 'traveler' else 'admin' end,
         m.status, m.created_at, m.responded_at,
         split_part(btrim(case when s.user_id = auth.uid() then t.contact_name else s.contact_name end), ' ', 1),
         public.user_rating(case when s.user_id = auth.uid() then t.user_id else s.user_id end),
         case when public.is_admin() and p_all then s.contact_name end,
         case when public.is_admin() and p_all then t.contact_name end,
         s.id, t.id, s.direction, s.city, s.home_city, s.item_type, s.weight_kg, t.flight_date, s.status,
         m.handed_over_at is not null,
         coalesce(public.chat_open(m.id), false),
         m.status in ('proposed', 'accepted', 'completed') or m.responded_at is not null
           or exists (select 1 from public.messages x where x.match_id = m.id),
         (select count(*)::int from public.messages x
           where x.match_id = m.id and x.sender_id <> auth.uid()
             and x.created_at > coalesce((select r.last_read_at from public.match_reads r where r.match_id = m.id and r.user_id = auth.uid()), '-infinity'))
           * (case when s.user_id = auth.uid() or t.user_id = auth.uid() then 1 else 0 end),
         (select max(x.created_at) from public.messages x where x.match_id = m.id),
         (select r.last_read_at from public.match_reads r where r.match_id = m.id
             and r.user_id = case when s.user_id = auth.uid() then t.user_id else s.user_id end),
         lm.body, lm.sender_id = auth.uid(), lm.image_path is not null
    from public.matches m
    join public.requests s on s.id = m.sender_request_id
    join public.requests t on t.id = m.traveler_request_id
    left join lateral (select left(x.body, 140) as body, x.sender_id, x.image_path from public.messages x
                        where x.match_id = m.id order by x.created_at desc, x.id desc limit 1) lm on true
   where (s.user_id = auth.uid() or t.user_id = auth.uid() or (p_all and public.is_admin()))
     and (m.status in ('proposed', 'accepted', 'completed') or m.responded_at is not null
          or (m.status in ('declined', 'cancelled') and m.created_at > now() - interval '30 days'))
   order by greatest(m.created_at, coalesce(m.responded_at, m.created_at),
                     coalesce((select max(x.created_at) from public.messages x where x.match_id = m.id), m.created_at)) desc
   limit case when p_all then 500 else 100 end;
$$;


revoke all on function public.my_matches(boolean) from public, anon;
grant execute on function public.my_matches(boolean) to authenticated;
