-- Run with psql as administrator after migration. All fixtures roll back.
\set ON_ERROR_STOP on
begin;
\set a 00000000-0000-4000-8000-000000000001
\set b 00000000-0000-4000-8000-000000000002
\set c 00000000-0000-4000-8000-000000000003
\set shared 10000000-0000-4000-8000-000000000001
\set limited 10000000-0000-4000-8000-000000000002
\set third 10000000-0000-4000-8000-000000000003
insert into auth.users(id) values (:'a'),(:'b'),(:'c');

create function pg_temp.verify(ok boolean, label text) returns void language plpgsql as $$
begin
  if ok is not true then raise exception 'Failed %', label; end if;
  raise notice 'PASS %', label;
end $$;
create function pg_temp.reject(stmt text, expected text default '42501') returns void language plpgsql as $$
begin
  begin
    execute stmt;
  exception when others then
    if sqlstate <> expected then raise; end if;
    raise notice 'PASS rejected % (%)', stmt, sqlstate;
    return;
  end;
  raise exception 'Unexpected success %', stmt;
end $$;

set local role anon;
select pg_temp.reject('select * from public.' || t)
from unnest(array['profiles','workouts','posts','likes','comments','follows','blocks','reports']) t;
select pg_temp.reject('insert into public.profiles default values');
select pg_temp.reject('select sauna_private.blocked(null)');

set local role authenticated;
set local request.jwt.claim.sub = :'a';
select pg_temp.verify((select count(*)=8 and bool_and(rowsecurity) from pg_tables
  where schemaname='public' and tablename in
    ('profiles','workouts','posts','likes','comments','follows','blocks','reports')), 'all feed tables enforce RLS');
insert into profiles(id,username) values (auth.uid(),'Alice');
select pg_temp.verify((select visibility='private' from profiles),'default private');
insert into workouts(user_id,date,mode,ms) values (auth.uid(),1700000000000,3,5000);
update workouts set notes='private';
update workouts set session_id=:'shared', splits='[3000,5000]', temps='["Sauna 80°C","Ice bath 9°C"]',
  transition_lags='[10]', ending_modality='cold', humidity_pct=15;
select pg_temp.reject(format('insert into workouts(user_id,date,session_id,mode,ms) values(auth.uid(),1700000001000,%L,3,5000)', :'shared'),'23505');
select pg_temp.reject('update workouts set ending_modality=''warm_rest''','23514');
select pg_temp.reject('insert into workouts(user_id,date,mode,ms) values(auth.uid(),1700000000000,0,1)','23505');
select pg_temp.reject('update workouts set splits=''{}''','23514');
select pg_temp.reject('update profiles set goal=0','23514');
select pg_temp.reject('insert into follows values(auth.uid(),auth.uid())','23514');
insert into posts(id,user_id,date,mode,ms,visibility) values
  (:'shared',auth.uid(),1700000000000,3,5000,'public'),
  (:'limited',auth.uid(),1700000000001,0,1000,'followers');
update posts set workout_date=date, venue_name='Studio', temperature='80°C' where id=:'shared';
select pg_temp.reject('update posts set workout_date=1700000000000 where workout_date is null','23505');
select pg_temp.reject('update posts set visibility=''private''','23514');
select pg_temp.reject('update posts set caption=repeat(''a'',401)','23514');
select pg_temp.reject('update posts set photo=''https://example.invalid/image.jpg''','23514');
select pg_temp.reject('update profiles set avatar=''data:image/svg+xml;base64,AAAA''','23514');
select pg_temp.reject(format('insert into reports values(auth.uid(),%L)', :'shared'));

set local request.jwt.claim.sub = :'b';
select pg_temp.reject('insert into profiles(id,username) values(auth.uid(),''alice'')','23505');
insert into profiles(id,visibility) values(auth.uid(),'public');
select pg_temp.verify((select count(*)=1 and count(p.id)=0 from posts s left join profiles p on p.id=s.user_id
  where s.id=:'shared'),'public post survives hidden profile');
select pg_temp.verify((select count(*)=1 from posts) and not exists(select from workouts),'no follower post or journal');
select pg_temp.reject(format('insert into profiles(id) values(%L)', :'c'));
select pg_temp.reject(format('insert into workouts(user_id,date,mode,ms) values(%L,1,1,1)', :'a'));
select pg_temp.reject(format('insert into posts(user_id,date,mode,ms,visibility) values(%L,1,1,1,''public'')', :'a'));
select pg_temp.reject(format('insert into likes values(%L,%L)', :'a', :'shared'));
select pg_temp.reject(format('insert into comments(user_id,post_id,body) values(%L,%L,''forged'')', :'a', :'shared'));
select pg_temp.reject(format('insert into comments(user_id,post_id,body,created_at) values(auth.uid(),%L,''test'',now())', :'shared'));
select pg_temp.reject(format('insert into comments(user_id,post_id,body) values(auth.uid(),%L,''   '')', :'shared'),'23514');
select pg_temp.reject(format('insert into comments(user_id,post_id,body) values(auth.uid(),%L,repeat(''a'',501))', :'shared'),'23514');
select pg_temp.reject(format('insert into follows values(%L,auth.uid())', :'a'));
select pg_temp.reject(format('insert into blocks values(%L,auth.uid())', :'a'));
select pg_temp.reject(format('insert into reports values(%L,%L)', :'a', :'shared'));
select pg_temp.reject(format('insert into likes values(auth.uid(),%L)', :'limited'));
select pg_temp.reject(format('insert into reports values(auth.uid(),%L)', :'limited'));
select pg_temp.reject(format('insert into comments(user_id,post_id,body) values(auth.uid(),%L,''test'')', :'limited'));
with changed as (update posts set caption='hijack' returning id)
select pg_temp.verify(not exists(select from changed),'no cross-user edits');
with removed as (delete from posts where id=:'shared' returning id)
select pg_temp.verify(not exists(select from removed),'no cross-user post deletion');
with removed as (delete from workouts returning date)
select pg_temp.verify(not exists(select from removed),'no cross-user workout deletion');
insert into follows values(auth.uid(),:'a');
select pg_temp.reject(format('insert into follows values(auth.uid(),%L)', :'a'),'23505');
select pg_temp.verify((select count(*)=2 from posts) and not exists(select from profiles where id=:'a'),'follow grants posts only for private author');
insert into likes values(auth.uid(),:'limited');
select pg_temp.reject(format('insert into likes values(auth.uid(),%L)', :'limited'),'23505');
insert into comments(user_id,post_id,body) values(auth.uid(),:'limited','hello');
insert into reports values(auth.uid(),:'shared');
select pg_temp.reject(format('insert into reports values(auth.uid(),%L)', :'shared'),'23505');
select pg_temp.verify((select count(*)=1 from reports),'own report');

set local request.jwt.claim.sub = :'a';
update profiles set visibility='followers';
select pg_temp.verify(not exists(select from reports) and not exists(select from follows),'private reports and follow list');
select pg_temp.verify(exists(select from profiles where id=:'b'),'public profile');
select pg_temp.verify(exists(select from likes) and exists(select from comments where created_at is not null and id is not null),'author sees interactions');
with removed as (delete from comments returning id)
select pg_temp.verify(not exists(select from removed),'cannot delete another comment');
with removed as (delete from likes returning post_id)
select pg_temp.verify(not exists(select from removed),'cannot remove another like');
with changed as (update profiles set bio='changed' where id=:'b' returning id)
select pg_temp.verify(not exists(select from changed),'cannot edit a visible profile belonging to someone else');
select pg_temp.reject(format('update posts set user_id=%L', :'b'));

set local request.jwt.claim.sub = :'c';
insert into profiles(id) values(auth.uid());
select pg_temp.verify(not exists(select from profiles where id=:'a') and not exists(select from likes)
  and not exists(select from comments),'stranger cannot read follower profile or interactions');
insert into posts(id,user_id,date,mode,ms,visibility) values (:'third',auth.uid(),1,0,5000,'public');
set local request.jwt.claim.sub = :'b';
select pg_temp.verify(exists(select from profiles where id=:'a') and not exists(select from workouts),'follower sees profile but no journal');
delete from follows;
select pg_temp.verify(not exists(select from comments) and not exists(select from likes),'unfollow revokes access');
insert into follows values(auth.uid(),:'a');
insert into comments(user_id,post_id,body) values(auth.uid(),:'third','third party thread');
insert into likes values(auth.uid(),:'third');
set local request.jwt.claim.sub = :'a';
select pg_temp.verify(exists(select from comments where post_id=:'third') and
  exists(select from likes where post_id=:'third'),'interactions on an unrelated public post are visible');
set local request.jwt.claim.sub = :'b';
insert into blocks values(auth.uid(),:'a');
select pg_temp.verify(not exists(select from posts where user_id=:'a') and not exists(select from profiles where id=:'a'),'block overrides follow and public access');
select pg_temp.reject(format('insert into likes values(auth.uid(),%L)', :'shared'));
select pg_temp.reject(format('insert into comments(user_id,post_id,body) values(auth.uid(),%L,''blocked'')', :'shared'));
set local request.jwt.claim.sub = :'a';
select pg_temp.verify(not exists(select from profiles where id=:'b') and not exists(select from blocks)
  and not exists(select from likes) and not exists(select from comments)
  and exists(select from posts where id=:'third'),'reverse block hides interactions even on visible third-party posts');
select pg_temp.reject(format('insert into follows values(auth.uid(),%L)', :'b'));
set local request.jwt.claim.sub = :'b';
delete from blocks;
select pg_temp.verify((select count(*)=2 from posts where user_id=:'a'),'unblock restores existing follow');
delete from likes where post_id=:'third';
delete from comments where post_id=:'third';
select pg_temp.verify(not exists(select from likes where post_id=:'third') and
  not exists(select from comments where post_id=:'third'),'can remove own interactions');
-- The account feed first blocks the author, then deletes the viewer's follow.
insert into blocks values(auth.uid(),:'a');
delete from follows where user_id=auth.uid() and target_id=:'a';
select pg_temp.verify(not exists(select from follows) and exists(select from blocks),
  'a block still permits removal of the old follow');
delete from blocks;
select pg_temp.verify(exists(select from posts where id=:'shared') and not exists(select from posts where id=:'limited'),
  'unblocking after unfollow restores only public access');
set local request.jwt.claim.sub = :'a';
delete from posts;
select pg_temp.verify(exists(select from workouts where notes='private'),'post deletion preserves journal');
reset role;
select pg_temp.verify(not exists(select from likes where post_id=:'limited')
 and not exists(select from comments where post_id=:'limited')
 and not exists(select from reports where post_id=:'shared'),'interaction cascades');
rollback;
