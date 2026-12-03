-- Website-only delivery for the candidate Telegram receiver. Capture scope
-- stays empty and delivery stays paused until the coordinated cutover.
create table website_activity.delivery_gate (
  singleton boolean primary key default true check (singleton),
  paused boolean not null default true,
  resume_at timestamptz not null default '-infinity',
  verified_through_slot bigint check (verified_through_slot > 0),
  verified_through_at timestamptz,
  check ((verified_through_slot is null) = (verified_through_at is null))
);
insert into website_activity.delivery_gate default values;

create table website_activity.delivery_outbox (
  event_id uuid primary key,
  event_type text not null check (event_type in ('gameplay.flip_completed', 'referral.qualified')),
  business_key text not null unique,
  occurred_at timestamptz not null,
  subjects jsonb not null,
  serialized_body text not null check (octet_length(serialized_body) between 1 and 16384),
  evidence_signatures text[] not null,
  evidence_slots bigint[] not null,
  state text not null default 'queued' check (state in (
    'queued','leased','retry','accepted','zero_xp','duplicate','quarantined','identity_hold'
  )),
  attempts integer not null default 0,
  next_attempt_at timestamptz not null default statement_timestamp(),
  lease_token uuid,
  lease_until timestamptz,
  receiver_code text,
  receiver_http integer,
  zero_xp_reason text,
  finished_at timestamptz
);
create index website_activity_delivery_ready on website_activity.delivery_outbox(next_attempt_at, occurred_at, event_id)
where state in ('queued','retry','leased');
alter table website_activity.delivery_gate enable row level security;
alter table website_activity.delivery_outbox enable row level security;

-- The hash input mirrors JSON.stringify([cluster,program_id,onchain_match_id]).
create view website_activity.game_wire_ids with (security_invoker = true) as
select g.*, 'game_' || encode(sha256(convert_to(
  '[' || to_json(s.cluster)::text || ',' || to_json(s.program_id)::text || ',' ||
  to_json(m.onchain_match_id)::text || ']', 'UTF8')), 'hex') as wire_game_id
from website_activity.settled_games g
join public.matches m on m.id = g.game_ref
join website_activity.scope s on true;

create function website_activity.subjects_current(p_subjects jsonb)
returns boolean language sql stable security invoker set search_path = ''
as $$
  select not exists (
    select 1 from jsonb_array_elements(p_subjects) subject
    where not exists (
      select 1 from public.earn_account_refs a
      join public.earn_social_links l on l.wallet = a.wallet
      where a.account_ref::text = subject->>'account_ref'
        and l.provider = 'telegram' and l.active
        and l.external_id = subject->>'telegram_user_id'
    )
  );
$$;

create function public.stage_website_activity_events(p_program text, p_mint text, p_batch integer default 100)
returns integer language plpgsql security invoker set search_path = ''
as $$
declare
  budget integer := least(200, greatest(1, coalesce(p_batch, 100)));
  gameplay_count integer;
  referral_count integer;
begin
  if not exists (select 1 from website_activity.scope s where s.cluster = 'devnet'
    and s.program_id = p_program and s.token_mint = p_mint)
  then return 0; end if;
  perform website_activity.capture_gameplay(budget);
  with ready as (
    select o.event_id, o.occurred_at, o.settled_slot, o.transaction_signature, o.outcome, g.wire_game_id,
           'game:' || o.game_ref || ':' || o.account_ref as business_key,
           jsonb_build_array(jsonb_build_object('role','member','account_ref',o.account_ref,
             'telegram_user_id',o.telegram_user_id)) as subjects
      from website_activity.gameplay_outbox o
      join website_activity.game_wire_ids g on g.game_ref = o.game_ref
      join website_activity.scope s on o.occurred_at >= s.started_at
     where not exists (select 1 from website_activity.delivery_outbox d where d.event_id = o.event_id)
     order by o.occurred_at, o.event_id
     limit budget
  ), staged as (
    insert into website_activity.delivery_outbox (
      event_id,event_type,business_key,occurred_at,subjects,serialized_body,evidence_signatures,evidence_slots
    )
    select event_id,'gameplay.flip_completed',business_key,occurred_at,subjects,
      json_build_object('version','1','event_id',event_id,'event_type','gameplay.flip_completed',
        'occurred_at',to_char(occurred_at at time zone 'UTC','YYYY-MM-DD"T"HH24:MI:SS"Z"'),
        'subjects',subjects,'data',json_build_object('game_id',wire_game_id,'result',outcome,
          'settled_at',to_char(occurred_at at time zone 'UTC','YYYY-MM-DD"T"HH24:MI:SS"Z"')))::text,
      array[transaction_signature],array[settled_slot]
    from ready on conflict do nothing returning 1
  )
  select count(*)::integer into gameplay_count from staged;

  with ready as (
    select c.*, gen_random_uuid() as event_id, 'referral:' || c.referral_key as business_key,
      jsonb_build_array(
        jsonb_build_object('role','invitee','account_ref',c.invitee_account_ref,'telegram_user_id',c.invitee_telegram_user_id),
        jsonb_build_object('role','referrer','account_ref',c.referrer_account_ref,'telegram_user_id',c.referrer_telegram_user_id)
      ) as subjects, evidence.game_ids,evidence.signatures,evidence.slots
    from website_activity.referral_qualification_candidates c
    join website_activity.delivery_gate w on c.occurred_at <= w.verified_through_at
    cross join lateral (
      select array_agg(g.wire_game_id order by refs.ordinal) as game_ids,
             array_agg(g.transaction_signature order by refs.ordinal) as signatures,
             array_agg(g.settled_slot order by refs.ordinal) as slots
      from unnest(c.game_refs) with ordinality refs(game_ref,ordinal)
      join website_activity.game_wire_ids g on g.game_ref = refs.game_ref
      where g.settled_slot <= w.verified_through_slot
    ) evidence
    where cardinality(evidence.game_ids) = 3
      and c.invitee_telegram_user_id <> c.referrer_telegram_user_id
      and not exists (select 1 from website_activity.delivery_outbox d
        where d.business_key = 'referral:' || c.referral_key)
    order by c.occurred_at, c.referral_key
    limit budget
  ), staged as (
    insert into website_activity.delivery_outbox (
      event_id,event_type,business_key,occurred_at,subjects,serialized_body,evidence_signatures,evidence_slots
    )
    select event_id,'referral.qualified',business_key,occurred_at,subjects,
      json_build_object('version','1','event_id',event_id,'event_type','referral.qualified',
        'occurred_at',to_char(occurred_at at time zone 'UTC','YYYY-MM-DD"T"HH24:MI:SS"Z"'),
        'subjects',subjects,'data',json_build_object('referral_id','ref_' || referral_key,'settled_games',3,
          'attributed_at',to_char(attributed_at at time zone 'UTC','YYYY-MM-DD"T"HH24:MI:SS"Z"'),
          'qualifying_game_ids',to_json(game_ids)))::text,signatures,slots
    from ready on conflict do nothing returning 1
  )
  select count(*)::integer into referral_count from staged;
  return gameplay_count + referral_count;
end;
$$;

create function public.claim_website_activity_event(p_program text, p_mint text)
returns table(event_id uuid, lease_token uuid, serialized_body text, evidence_signatures text[], evidence_slots bigint[], attempts integer)
language plpgsql security invoker set search_path = ''
as $$
declare
  now_at timestamptz := statement_timestamp();
  claimed uuid;
begin
  -- One in-flight delivery across overlapping cron calls.
  if not pg_try_advisory_xact_lock(17642, 16019) then return; end if;
  if not exists (select 1 from website_activity.scope s where s.cluster = 'devnet'
    and s.program_id = p_program and s.token_mint = p_mint)
    or not exists (select 1 from website_activity.delivery_gate g where not g.paused and g.resume_at <= now_at)
    or exists (select 1 from website_activity.delivery_outbox d where d.state = 'leased' and d.lease_until > now_at)
  then return; end if;

  select d.event_id into claimed from website_activity.delivery_outbox d
  where d.state in ('queued','retry','leased') and d.next_attempt_at <= now_at
    and (d.lease_until is null or d.lease_until <= now_at)
  order by d.next_attempt_at,d.occurred_at,d.event_id limit 1 for update skip locked;
  if claimed is null then return; end if;

  update website_activity.delivery_outbox d set
    state = case when d.occurred_at < now_at - interval '30 days' or d.attempts >= 24 then 'quarantined'
      when not website_activity.subjects_current(d.subjects) then 'identity_hold' else 'leased' end,
    receiver_code = case when d.occurred_at < now_at - interval '30 days' then 'event_window_expired'
      when d.attempts >= 24 then 'retry_limit'
      when not website_activity.subjects_current(d.subjects) then 'identity_changed' else null end,
    lease_token = gen_random_uuid(), lease_until = now_at + interval '75 seconds',
    attempts = d.attempts + 1
  where d.event_id = claimed;

  return query select d.event_id,d.lease_token,d.serialized_body,d.evidence_signatures,d.evidence_slots,d.attempts
  from website_activity.delivery_outbox d where d.event_id = claimed and d.state = 'leased';
end;
$$;

create function public.finish_website_activity_event(
  p_event uuid, p_lease uuid, p_state text, p_http integer, p_code text,
  p_zero_xp text, p_retry_seconds integer, p_pause boolean
) returns boolean language plpgsql security invoker set search_path = ''
as $$
declare
  now_at timestamptz := statement_timestamp();
  retry_at timestamptz := now_at + make_interval(secs => greatest(0, least(86400, coalesce(p_retry_seconds,0))));
begin
  if p_state not in ('retry','accepted','zero_xp','duplicate','quarantined','identity_hold')
     or (p_http is not null and p_http not between 100 and 599)
     or (p_code is not null and p_code !~ '^[a-z0-9_]{1,64}$')
     or (p_zero_xp is not null and p_zero_xp !~ '^[a-z0-9_]{1,64}$')
  then return false; end if;
  update website_activity.delivery_outbox d set
    state = p_state, receiver_http = p_http, receiver_code = p_code, zero_xp_reason = p_zero_xp,
    lease_token = null, lease_until = null, next_attempt_at = retry_at,
    finished_at = case when p_state = 'retry' then null else now_at end
  where d.event_id = p_event and d.lease_token = p_lease and d.state = 'leased' and d.lease_until > now_at;
  if not found then return false; end if;
  if p_pause or p_http = 429 then
    update website_activity.delivery_gate set paused = paused or p_pause,
      resume_at = greatest(resume_at,retry_at) where singleton;
  end if;
  return true;
end;
$$;

create function public.confirm_website_activity_event(p_event uuid, p_lease uuid)
returns boolean language sql stable security invoker set search_path = ''
as $$
  select exists (
    select 1 from website_activity.delivery_outbox d
    join website_activity.delivery_gate g on not g.paused and g.resume_at <= statement_timestamp()
    join website_activity.scope s on d.occurred_at >= s.started_at
    where d.event_id = p_event and d.lease_token = p_lease and d.state = 'leased'
      and d.lease_until > statement_timestamp()
      and website_activity.subjects_current(d.subjects)
  );
$$;

revoke all on website_activity.delivery_gate,website_activity.delivery_outbox,website_activity.game_wire_ids
from public,anon,authenticated,service_role;
grant select on website_activity.delivery_gate,website_activity.delivery_outbox,website_activity.game_wire_ids to service_role;
grant update (paused,resume_at) on website_activity.delivery_gate to service_role;
grant insert (event_id,event_type,business_key,occurred_at,subjects,serialized_body,evidence_signatures,evidence_slots)
  on website_activity.delivery_outbox to service_role;
grant update (state,attempts,next_attempt_at,lease_token,lease_until,receiver_code,receiver_http,zero_xp_reason,finished_at)
  on website_activity.delivery_outbox to service_role;
revoke all on function website_activity.subjects_current(jsonb) from public,anon,authenticated;
revoke all on function public.stage_website_activity_events(text,text,integer),
  public.claim_website_activity_event(text,text),
  public.confirm_website_activity_event(uuid,uuid),
  public.finish_website_activity_event(uuid,uuid,text,integer,text,text,integer,boolean)
  from public,anon,authenticated;
grant execute on function website_activity.subjects_current(jsonb),public.stage_website_activity_events(text,text,integer),
  public.claim_website_activity_event(text,text),
  public.confirm_website_activity_event(uuid,uuid),
  public.finish_website_activity_event(uuid,uuid,text,integer,text,text,integer,boolean)
  to service_role;
