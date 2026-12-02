-- Run on a disposable database after website_activity_capture. All fixtures roll back.
begin;

create function pg_temp.require(ok boolean, label text) returns void
language plpgsql as $$
begin
  if ok is distinct from true then raise exception 'Activity acceptance: %', label; end if;
end;
$$;

select pg_temp.require(not has_schema_privilege('anon', 'website_activity', 'USAGE'), 'anonymous is denied');
select pg_temp.require(not has_schema_privilege('authenticated', 'website_activity', 'USAGE'), 'browser is denied');
select pg_temp.require(not has_table_privilege('service_role', 'website_activity.gameplay_outbox', 'UPDATE'), 'queued facts are immutable to worker');
select pg_temp.require(not has_table_privilege('service_role', 'website_activity.scope', 'INSERT'), 'worker cannot start capture');

insert into public.earn_account_refs(wallet, account_ref)
select wallet, ('70000000-0000-4000-8000-' || lpad(n::text, 12, '0'))::uuid
from (values (1,'inviter'),(2,'invitee-b'),(3,'invitee-c'),(4,'opponent'),(5,'offline'),
             (6,'invitee-d'),(7,'invitee-e'),(8,'invitee-f'),(9,'invitee-g')) accounts(n, wallet);

set local role service_role;
insert into public.earn_social_links(provider, wallet, external_id)
select 'telegram', wallet, (1000 + n)::text
from (values (1,'inviter'),(2,'invitee-b'),(3,'invitee-c'),(4,'opponent'),
             (6,'invitee-d'),(7,'invitee-e'),(8,'invitee-f'),(9,'invitee-g')) accounts(n, wallet);
select pg_temp.require(website_activity.capture_gameplay() = 0, 'no active reporting scope');
reset role;

-- Rebase synthetic link start times so evidence chronology is deterministic.
update website_activity.telegram_intervals set opened_at = '2026-12-03 09:00Z'
where wallet in ('inviter','invitee-b','invitee-c','opponent','invitee-d','invitee-e','invitee-f','invitee-g');
insert into website_activity.scope(started_at, cluster, program_id, token_mint)
values ('2026-12-03 10:00Z','devnet','fixture-program','fixture-mint');

insert into public.referral_attributions(invitee_wallet, referrer_wallet, referral_code, attributed_at, status)
select wallet, 'inviter', 'SYNTHETIC', '2026-12-03 09:30Z', status
from (values ('invitee-b','pending'),('invitee-c','pending'),('offline','pending'),
             ('invitee-d','pending'),('invitee-e','pending'),('invitee-f','pending'),
             ('invitee-g','pending'),('opponent','blocked')) invitees(wallet, status);

-- Use base58 fixtures. A zero in a signature is invalid; use an alphabet tail.
create function pg_temp.game(n integer, player text, played_at timestamptz, mint text default 'fixture-mint')
returns void language sql as $$
  insert into public.matches(cluster, program_id, onchain_match_id, transaction_signature,
    heads_wallet, tails_wallet, heads_amount, tails_amount, token_mint, result, winner_wallet,
    settled_at, settled_slot)
  values ('devnet','fixture-program', n::text, repeat('s', 64) || translate(n::text, '0123456789', 'ABCDEFGHJK'),
    player, 'opponent', 100, 100, mint, case when n % 2 = 0 then 'HEADS' else 'TAILS' end,
    case when n % 2 = 0 then player else 'opponent' end, played_at, 100000 + n)
  on conflict (cluster, program_id, onchain_match_id) do update
     set settled_at = excluded.settled_at;
$$;

select pg_temp.game(101, 'invitee-b', '2026-12-03 11:01Z');
select pg_temp.game(102, 'invitee-b', '2026-12-03 11:02Z');
select pg_temp.game(110+n, 'invitee-c', '2026-12-03 11:00Z'::timestamptz + n * interval '1 minute')
from generate_series(1,5) n;
select pg_temp.game(201, 'offline', '2026-12-03 11:10Z');
select pg_temp.game(202, 'invitee-b', '2026-12-03 09:01Z');
select pg_temp.game(203, 'invitee-b', null);
select pg_temp.game(204, 'invitee-b', '2026-12-03 11:10Z', 'different-mint');

set local role service_role;
select pg_temp.require((select settled_game_count = 3 and since_attribution_count = 2 and reportable_games = 2
  from website_activity.referral_progress where invitee_wallet='invitee-b'), 'B: two games after attribution');
select pg_temp.require((select settled_game_count = 5 and reportable_games = 5
  from website_activity.referral_progress where invitee_wallet='invitee-c'), 'C: five games');
select pg_temp.require((select settled_game_count = 1 and reportable_games = 0
  from website_activity.referral_progress where invitee_wallet='offline'), 'unlinked activity retained');
select pg_temp.require((select count(*) = 1 and max(occurred_at) = '2026-12-03 11:03Z'::timestamptz
  from website_activity.referral_qualification_candidates), 'only C qualifies at third settlement');
select pg_temp.require(website_activity.capture_gameplay(3) = 3, 'bounded first batch');
select pg_temp.require(website_activity.capture_gameplay() = 12, 'both sides and one linked opponent');
select pg_temp.require(website_activity.capture_gameplay() = 0, 'retry is idempotent');
reset role;

select pg_temp.game(103, 'invitee-b', '2026-12-03 11:20Z');
select pg_temp.game(110+n, 'invitee-c', '2026-12-03 11:00Z'::timestamptz + n * interval '1 minute')
from generate_series(6,25) n;
select pg_temp.game(400 + 10 * i + n, 'invitee-' || chr(ascii('d') + i),
       '2026-12-03 12:00Z'::timestamptz + n * interval '1 minute')
from generate_series(0,3) i cross join generate_series(1,3) n;
select pg_temp.game(102, 'invitee-b', '2026-12-03 11:02Z');
-- Index a previously missing occurrence after newer matches. Its original
-- timestamp stays intact and the next recovery scan finds it.
select pg_temp.game(105, 'invitee-c', '2026-12-03 10:59Z');

set local role service_role;
select pg_temp.require(website_activity.capture_gameplay() = 68, 'catch up after interruption across six referrals');
select pg_temp.require((select count(*) = 26 from website_activity.gameplay_outbox
  where telegram_user_id=1003), 'all UTC-day games captured beyond ten');
select pg_temp.require((select count(*) = 6 and min(count_at_crossing)=3 and max(count_at_crossing)=3
  from website_activity.referral_qualification_candidates), 'six relationships, one threshold crossing each');
select pg_temp.require((select count(distinct outcome) = 2 and count(distinct account_ref)=2
  from website_activity.gameplay_outbox where settled_slot=100102), 'two participants are win and loss');
select pg_temp.require((select count(*) = 1 from website_activity.gameplay_outbox
  where occurred_at='2026-12-03 10:59Z' and telegram_user_id=1003), 'out of order occurrence is intact');
select pg_temp.require((select count(*) = 1 from website_activity.referral_qualification_candidates
  where invitee_telegram_user_id=1003 and occurred_at='2026-12-03 11:02Z'), 'late index changes the candidate, not the relationship');
update public.earn_social_links set active = false, unlinked_at = statement_timestamp() where wallet='invitee-b';
update public.earn_social_links set active = true, unlinked_at = null where wallet='invitee-b';
reset role;

select pg_temp.require((select count(*)=2 and count(*) filter(where closed_at is null)=1
  from website_activity.telegram_intervals where wallet='invitee-b'), 'relink keeps prior interval');
update website_activity.telegram_intervals set closed_at='2026-12-03 12:00Z'
where wallet='invitee-b' and closed_at is not null;
update website_activity.telegram_intervals set opened_at='2026-12-03 13:00Z'
where wallet='invitee-b' and closed_at is null;
select pg_temp.game(301, 'invitee-b', '2026-12-03 12:30Z');
select pg_temp.game(302, 'invitee-b', '2026-12-03 13:01Z');
set local role service_role;
select pg_temp.require(website_activity.capture_gameplay() = 3, 'gap suppresses one identity only');
select pg_temp.require((select count(*)=4 from website_activity.gameplay_outbox where telegram_user_id=1002), 'B has no event during disconnect');
select pg_temp.require((select count(*)=86 from website_activity.gameplay_outbox), 'receipt identity count stable');
reset role;
rollback;
