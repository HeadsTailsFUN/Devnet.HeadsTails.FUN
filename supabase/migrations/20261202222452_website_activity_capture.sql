-- Private input to the future Telegram sender. This migration sends nothing.
-- The verified settlement index and the referral table remain authoritative.
create schema website_activity;
revoke all on schema website_activity from public, anon, authenticated, service_role;
grant usage on schema website_activity to service_role;

create table website_activity.scope (
  singleton boolean primary key default true check (singleton),
  started_at timestamptz not null,
  cluster text not null check (cluster = 'devnet'),
  program_id text not null check (program_id <> ''),
  token_mint text not null check (token_mint <> '')
);

-- The existing link row can clear unlinked_at on a reconnect. Record intervals
-- prospectively instead of inferring consent across such a gap.
create table website_activity.telegram_intervals (
  wallet text not null,
  telegram_user_id bigint not null check (telegram_user_id between 1 and 9007199254740991),
  opened_at timestamptz not null,
  closed_at timestamptz,
  primary key (wallet, opened_at),
  check (closed_at is null or closed_at >= opened_at)
);
create unique index website_activity_one_open_link
  on website_activity.telegram_intervals(wallet) where closed_at is null;

alter table website_activity.scope enable row level security;
alter table website_activity.telegram_intervals enable row level security;

-- Hold a writer-conflicting lock across trigger installation and the initial
-- snapshot. Existing links are proven only from this migration forward.
lock table public.earn_social_links in share row exclusive mode;

insert into website_activity.telegram_intervals(wallet, telegram_user_id, opened_at)
select wallet, external_id::bigint, statement_timestamp()
from public.earn_social_links
where provider = 'telegram' and active
  and case when external_id ~ '^[1-9][0-9]{0,15}$'
           then external_id::bigint <= 9007199254740991 else false end;

create function website_activity.record_telegram_interval()
returns trigger language plpgsql security invoker set search_path = ''
as $$
declare
  edge timestamptz := clock_timestamp();
begin
  if tg_op = 'UPDATE'
     and (new.provider, new.wallet, new.active, new.external_id)
         is not distinct from (old.provider, old.wallet, old.active, old.external_id) then
    return null;
  end if;

  if tg_op in ('UPDATE', 'DELETE') and old.provider = 'telegram' and old.active then
    update website_activity.telegram_intervals
       set closed_at = greatest(edge, opened_at)
     where wallet = old.wallet and closed_at is null;
  end if;

  if tg_op in ('INSERT', 'UPDATE') and new.provider = 'telegram' and new.active
     and (case when new.external_id ~ '^[1-9][0-9]{0,15}$'
               then new.external_id::bigint <= 9007199254740991 else false end) then
    insert into website_activity.telegram_intervals(wallet, telegram_user_id, opened_at)
    values (new.wallet, new.external_id::bigint, edge);
  end if;
  return null;
end;
$$;
revoke all on function website_activity.record_telegram_interval() from public, anon, authenticated;
grant execute on function website_activity.record_telegram_interval() to service_role;
grant select, insert, update on website_activity.telegram_intervals to service_role;

create trigger website_activity_telegram_interval
after insert or update or delete on public.earn_social_links
for each row execute function website_activity.record_telegram_interval();

-- The single scope row remains absent until capture is explicitly activated.
-- All source matches remain independently available during any worker outage.
create view website_activity.settled_games with (security_invoker = true) as
select m.id as game_ref, m.settled_at, m.settled_slot, m.transaction_signature,
       m.event_index, m.heads_wallet, m.tails_wallet, m.winner_wallet
from public.matches m
join website_activity.scope s using (cluster, program_id, token_mint)
where m.settled_at is not null and m.settled_slot is not null and m.settled_slot > 0
  and m.transaction_signature ~ '^[1-9A-HJ-NP-Za-km-z]{64,88}$'
  and m.heads_wallet <> m.tails_wallet
  and ((m.result = 'HEADS' and m.winner_wallet = m.heads_wallet)
    or (m.result = 'TAILS' and m.winner_wallet = m.tails_wallet));

create view website_activity.gameplay_candidates with (security_invoker = true) as
select g.game_ref, a.account_ref, i.telegram_user_id, p.side,
       case when p.wallet = g.winner_wallet then 'win' else 'loss' end as outcome,
       g.settled_at as occurred_at, g.settled_slot, g.transaction_signature, g.event_index
from website_activity.settled_games g
join website_activity.scope s on g.settled_at >= s.started_at
cross join lateral (values (g.heads_wallet, 'heads'), (g.tails_wallet, 'tails')) p(wallet, side)
join public.earn_account_refs a on a.wallet = p.wallet
join website_activity.telegram_intervals i on i.wallet = p.wallet
  and i.opened_at <= g.settled_at and (i.closed_at is null or g.settled_at < i.closed_at);

-- A recorded pending attribution is already an established website relation.
-- The existing website qualified_at is independent of Telegram qualification.
create view website_activity.referral_progress with (security_invoker = true) as
select r.invitee_wallet, r.referrer_wallet, r.attributed_at,
       r.status as website_status, r.qualified_at as website_qualified_at,
       a.account_ref as invitee_account_ref, b.account_ref as referrer_account_ref,
       count(g.game_ref) as settled_game_count,
       count(g.game_ref) filter (where g.settled_at >= r.attributed_at) as since_attribution_count,
       count(c.game_ref) as reportable_games
from public.referral_attributions r
left join public.earn_account_refs a on a.wallet = r.invitee_wallet
left join public.earn_account_refs b on b.wallet = r.referrer_wallet
left join website_activity.settled_games g
  on r.invitee_wallet in (g.heads_wallet, g.tails_wallet)
left join website_activity.gameplay_candidates c
  on c.game_ref = g.game_ref and c.account_ref = a.account_ref
where r.status in ('pending', 'qualified') and r.invitee_wallet <> r.referrer_wallet
group by r.invitee_wallet, r.referrer_wallet, r.attributed_at, r.status, r.qualified_at,
         a.account_ref, b.account_ref;

-- Recompute from settled games in occurrence order. Do not freeze a wire
-- event until the receiver's treatment of late indexing is confirmed.
create view website_activity.referral_qualification_candidates with (security_invoker = true) as
select a.account_ref as referral_key, a.account_ref as invitee_account_ref,
       b.account_ref as referrer_account_ref, invitee.telegram_user_id as invitee_telegram_user_id,
       referrer.telegram_user_id as referrer_telegram_user_id, r.attributed_at,
       evidence.third_at as occurred_at, evidence.count_at_crossing, evidence.game_refs
from public.referral_attributions r
join public.earn_account_refs a on a.wallet = r.invitee_wallet
join public.earn_account_refs b on b.wallet = r.referrer_wallet
cross join lateral (
  select count(*) as count_at_crossing, max(first_games.settled_at) as third_at,
         array_agg(first_games.game_ref order by first_games.settled_at, first_games.settled_slot,
                   first_games.event_index, first_games.game_ref) as game_refs
  from (
    select g.game_ref, g.settled_at, g.settled_slot, g.event_index
    from website_activity.settled_games g
    where r.invitee_wallet in (g.heads_wallet, g.tails_wallet) and g.settled_at >= r.attributed_at
    order by g.settled_at, g.settled_slot, g.event_index, g.game_ref
    limit 3
  ) first_games
) evidence
join website_activity.scope s on evidence.third_at >= s.started_at
join website_activity.telegram_intervals invitee on invitee.wallet = r.invitee_wallet
  and invitee.opened_at <= evidence.third_at
  and (invitee.closed_at is null or evidence.third_at < invitee.closed_at)
join website_activity.telegram_intervals referrer on referrer.wallet = r.referrer_wallet
  and referrer.opened_at <= evidence.third_at
  and (referrer.closed_at is null or evidence.third_at < referrer.closed_at)
where r.status in ('pending', 'qualified') and r.invitee_wallet <> r.referrer_wallet
  and evidence.count_at_crossing = 3;

-- Keep the stable id and original business facts before wire encoding. The
-- receiver-specific body and acknowledgement belong to the eventual sender.
create table website_activity.gameplay_outbox (
  event_id uuid not null default gen_random_uuid() unique,
  game_ref uuid not null,
  account_ref uuid not null,
  telegram_user_id bigint not null,
  side text not null check (side in ('heads', 'tails')),
  outcome text not null check (outcome in ('win', 'loss')),
  occurred_at timestamptz not null,
  settled_slot bigint not null,
  transaction_signature text not null,
  event_index integer not null,
  queued_at timestamptz not null default statement_timestamp(),
  primary key (game_ref, account_ref)
);
alter table website_activity.gameplay_outbox enable row level security;

create function website_activity.capture_gameplay(batch_size integer default 100)
returns integer language sql volatile security invoker set search_path = ''
as $$
  with captured as (
    insert into website_activity.gameplay_outbox (
      game_ref, account_ref, telegram_user_id, side, outcome, occurred_at,
      settled_slot, transaction_signature, event_index
    )
    select c.game_ref, c.account_ref, c.telegram_user_id, c.side, c.outcome, c.occurred_at,
           c.settled_slot, c.transaction_signature, c.event_index
      from website_activity.gameplay_candidates c
     where not exists (
       select 1 from website_activity.gameplay_outbox o
        where (o.game_ref, o.account_ref) = (c.game_ref, c.account_ref)
     )
     order by c.occurred_at, c.game_ref, c.account_ref
     limit least(500, greatest(1, coalesce(batch_size, 100)))
    on conflict (game_ref, account_ref) do nothing
    returning 1
  )
  select count(*)::integer from captured;
$$;

revoke all on all tables in schema website_activity from public, anon, authenticated;
revoke all on function website_activity.capture_gameplay(integer) from public, anon, authenticated;
grant select on website_activity.scope, website_activity.settled_games,
  website_activity.gameplay_candidates, website_activity.referral_progress,
  website_activity.referral_qualification_candidates, website_activity.gameplay_outbox to service_role;
grant insert on website_activity.gameplay_outbox to service_role;
grant execute on function website_activity.capture_gameplay(integer) to service_role;
