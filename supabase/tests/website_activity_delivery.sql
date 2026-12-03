-- Run only in an isolated database. Original business records remain untouched.
begin;

create function pg_temp.require(ok boolean, label text) returns void
language plpgsql as $$
begin
  if ok is distinct from true then raise exception 'Delivery acceptance: %', label; end if;
end;
$$;

select pg_temp.require(not has_function_privilege('anon','public.stage_website_activity_events(text,text,integer)','EXECUTE'), 'anon cannot stage');
select pg_temp.require(not has_function_privilege('authenticated','public.claim_website_activity_event(text,text)','EXECUTE'), 'browser cannot claim');
select pg_temp.require(not has_column_privilege('service_role','website_activity.delivery_outbox','serialized_body','UPDATE'), 'body is immutable to worker');
select pg_temp.require(not has_column_privilege('service_role','website_activity.delivery_gate','verified_through_slot','UPDATE'), 'worker cannot attest completeness');
select pg_temp.require((select paused from website_activity.delivery_gate), 'delivery starts paused');

insert into public.earn_account_refs(wallet,account_ref) values
  ('a','71000000-0000-4000-8000-000000000001'),
  ('b','71000000-0000-4000-8000-000000000002'),
  ('c','71000000-0000-4000-8000-000000000003');
insert into public.earn_social_links(provider,wallet,external_id)
values ('telegram','a','1001'),('telegram','b','1002'),('telegram','c','1003');
update website_activity.telegram_intervals set opened_at = transaction_timestamp() - interval '4 hours';
insert into website_activity.scope(started_at,cluster,program_id,token_mint)
values (transaction_timestamp()-interval '3 hours','devnet','fixture-program','fixture-mint');
insert into public.referral_attributions(invitee_wallet,referrer_wallet,referral_code,attributed_at)
values ('b','a','fixture',transaction_timestamp()-interval '2 hours');

create function pg_temp.add_match(id integer, minutes integer, heads text, tails text) returns void
language sql as $$
  insert into public.matches(cluster,program_id,onchain_match_id,transaction_signature,heads_wallet,tails_wallet,
    heads_amount,tails_amount,token_mint,result,winner_wallet,settled_at,settled_slot,event_index)
  values ('devnet','fixture-program',id::text,repeat('s',64)||translate(id::text,'0123456789','ABCDEFGHJK'),
    heads,tails,100,100,'fixture-mint','HEADS',heads,
    transaction_timestamp()-interval '90 minutes'+make_interval(mins=>minutes),1000+id,0);
$$;
select pg_temp.add_match(1,1,'b','c');
select pg_temp.add_match(2,3,'b','c');
select pg_temp.add_match(3,4,'c','b');

set local role service_role;
select pg_temp.require(public.stage_website_activity_events('wrong','fixture-mint',50) = 0, 'wrong namespace cannot stage');
select pg_temp.require(public.stage_website_activity_events('fixture-program','fixture-mint',50) = 6, 'two roles per match but no pre-watermark referral');
select pg_temp.require((select count(distinct serialized_body::jsonb->'data'->>'game_id') = 3
  and count(distinct serialized_body::jsonb->'data'->>'result') = 2 from website_activity.delivery_outbox), 'scoped shared matches with both results');
select pg_temp.require((select count(*) = 0 from public.claim_website_activity_event('fixture-program','fixture-mint')), 'paused outbox never claims');
reset role;

-- Prior settlement arrives after the provisional third game was already seen.
select pg_temp.add_match(4,2,'b','a');
update website_activity.delivery_gate set verified_through_slot = 1020,
  verified_through_at = transaction_timestamp() - interval '60 minutes';
set local role service_role;
select pg_temp.require(public.stage_website_activity_events('fixture-program','fixture-mint',50) = 3, 'two new game deliveries and one verified referral');
select pg_temp.require((select occurred_at = transaction_timestamp()-interval '87 minutes'
  and serialized_body::jsonb->'data'->>'settled_games' = '3'
  and serialized_body::jsonb->'data'->'qualifying_game_ids' = to_jsonb(array[
    (select wire_game_id from website_activity.game_wire_ids where settled_slot=1001),
    (select wire_game_id from website_activity.game_wire_ids where settled_slot=1004),
    (select wire_game_id from website_activity.game_wire_ids where settled_slot=1002)
  ]) from website_activity.delivery_outbox where event_type='referral.qualified'), 'qualify at corrected third settlement with ordered matching IDs');
reset role;
create temporary table frozen_referral as select event_id,serialized_body from website_activity.delivery_outbox
where event_type='referral.qualified';
select pg_temp.add_match(5,0,'b','c');
set local role service_role;
select pg_temp.require(public.stage_website_activity_events('fixture-program','fixture-mint',50) = 2, 'late game does not manufacture a second referral');
reset role;
select pg_temp.require((select (d.event_id,d.serialized_body) = (f.event_id,f.serialized_body)
  from website_activity.delivery_outbox d cross join frozen_referral f where d.event_type='referral.qualified'), 'body stays frozen after staging');

update website_activity.delivery_gate set paused = false;
set local role service_role;
select pg_temp.require((select count(*)=0 from public.claim_website_activity_event('wrong','fixture-mint')), 'other namespace blocked');
reset role;
create temporary table first_claim as select * from public.claim_website_activity_event('fixture-program','fixture-mint');
select pg_temp.require((select count(*)=1 from first_claim), 'one event leased');
select pg_temp.require((select count(*)=0 from public.claim_website_activity_event('fixture-program','fixture-mint')), 'overlap cannot lease while in flight');
select pg_temp.require((select public.confirm_website_activity_event(event_id,lease_token) from first_claim), 'current identity passes immediately before send');
select pg_temp.require((select public.finish_website_activity_event(event_id,lease_token,'retry',429,'rate_limited',null,29,false) from first_claim), 'retry-after persisted');
select pg_temp.require((select count(*)=0 from public.claim_website_activity_event('fixture-program','fixture-mint')), 'rate limit applies globally');
update website_activity.delivery_gate set resume_at='-infinity';

-- Model a killed worker. The next lease receives the exact saved bytes.
update website_activity.delivery_outbox d set next_attempt_at = '-infinity',
  state = 'leased', lease_until = statement_timestamp()-interval '1 second' from first_claim f where d.event_id=f.event_id;
create temporary table second_claim as select * from public.claim_website_activity_event('fixture-program','fixture-mint');
select pg_temp.require((select (f.event_id,f.serialized_body) = (s.event_id,s.serialized_body) and f.lease_token <> s.lease_token
  from first_claim f cross join second_claim s), 'restart uses identical event and bytes with a fresh lease');
select pg_temp.require(not (select public.finish_website_activity_event(event_id,lease_token,'accepted',200,null,null,0,false)
  from first_claim), 'expired lease cannot overwrite receipt');
select pg_temp.require((select public.finish_website_activity_event(event_id,lease_token,'duplicate',200,null,'cap_reached',0,false)
  from second_claim), 'duplicate zero-XP acknowledgment preserved');
select pg_temp.require((select d.state='duplicate' and d.zero_xp_reason='cap_reached'
  from website_activity.delivery_outbox d join second_claim s using (event_id)), 'database stores final status separately from rewards');

create temporary table disabled_claim as select * from public.claim_website_activity_event('fixture-program','fixture-mint');
select pg_temp.require((select public.finish_website_activity_event(event_id,lease_token,'retry',503,'events_disabled',null,120,true)
  from disabled_claim), 'receiver disabled response pauses delivery');
select pg_temp.require((select paused from website_activity.delivery_gate), 'workers remain paused after receiver disabled');
rollback;
