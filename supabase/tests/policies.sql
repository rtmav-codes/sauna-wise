-- Run with psql as administrator after migration. All fixtures roll back.
\set ON_ERROR_STOP on
begin;
\set a 00000000-0000-4000-8000-000000000001
\set b 00000000-0000-4000-8000-000000000002
\set c 00000000-0000-4000-8000-000000000003
\set shared 10000000-0000-4000-8000-000000000001
\set limited 10000000-0000-4000-8000-000000000002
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
insert into profiles(id,username) values (auth.uid(),'Alice');
select pg_temp.verify((select visibility='private' from profiles),'default private');
insert into workouts(user_id,date,mode,ms) values (auth.uid(),1700000000000,3,5000);
update workouts set notes='private';
select pg_temp.reject('insert into workouts(user_id,date,mode,ms) values(auth.uid(),1700000000000,0,1)','23505');
select pg_temp.reject('update workouts set splits=''{}''','23514');
select pg_temp.reject('update profiles set goal=0','23514');
select pg_temp.reject('insert into follows values(auth.uid(),auth.uid())','23514');
insert into posts(id,user_id,date,mode,ms,visibility) values
  (:'shared',auth.uid(),1700000000000,3,5000,'public'),
  (:'limited',auth.uid(),1700000000001,0,1000,'followers');
select pg_temp.reject('update posts set visibility=''private''','23514');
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
select pg_temp.reject(format('insert into likes values(auth.uid(),%L)', :'limited'));
select pg_temp.reject(format('insert into reports values(auth.uid(),%L)', :'limited'));
select pg_temp.reject(format('insert into comments(user_id,post_id,body) values(auth.uid(),%L,''test'')', :'limited'));
with changed as (update posts set caption='hijack' returning id)
select pg_temp.verify(not exists(select from changed),'no cross-user edits');
insert into follows values(auth.uid(),:'a');
select pg_temp.verify((select count(*)=2 from posts) and not exists(select from profiles where id=:'a'),'follow grants posts only for private author');
insert into likes values(auth.uid(),:'limited');
insert into comments(user_id,post_id,body) values(auth.uid(),:'limited','hello');
insert into reports values(auth.uid(),:'shared');
select pg_temp.verify((select count(*)=1 from reports),'own report');

set local request.jwt.claim.sub = :'a';
update profiles set visibility='followers';
select pg_temp.verify(not exists(select from reports) and not exists(select from follows),'private reports and follow list');
select pg_temp.verify(exists(select from profiles where id=:'b'),'public profile');
select pg_temp.verify(exists(select from likes) and exists(select from comments where created_at is not null and id is not null),'author sees interactions');
with removed as (delete from comments returning id)
select pg_temp.verify(not exists(select from removed),'cannot delete another comment');
select pg_temp.reject(format('update posts set user_id=%L', :'b'));

set local request.jwt.claim.sub = :'c';
insert into profiles(id) values(auth.uid());
select pg_temp.verify(not exists(select from profiles where id=:'a') and not exists(select from likes)
  and not exists(select from comments),'stranger cannot read follower profile or interactions');
set local request.jwt.claim.sub = :'b';
select pg_temp.verify(exists(select from profiles where id=:'a') and not exists(select from workouts),'follower sees profile but no journal');
delete from follows;
select pg_temp.verify(not exists(select from comments) and not exists(select from likes),'unfollow revokes access');
insert into follows values(auth.uid(),:'a');
insert into blocks values(auth.uid(),:'a');
select pg_temp.verify(not exists(select from posts) and not exists(select from profiles where id=:'a'),'block overrides follow and public access');
select pg_temp.reject(format('insert into likes values(auth.uid(),%L)', :'shared'));
set local request.jwt.claim.sub = :'a';
select pg_temp.verify(not exists(select from profiles where id=:'b') and not exists(select from blocks)
  and not exists(select from likes) and not exists(select from comments),'reverse block and private block list');
select pg_temp.reject(format('insert into follows values(auth.uid(),%L)', :'b'));
set local request.jwt.claim.sub = :'b';
delete from blocks;
select pg_temp.verify((select count(*)=2 from posts),'unblock restores existing follow');
set local request.jwt.claim.sub = :'a';
delete from posts;
select pg_temp.verify(exists(select from workouts where notes='private'),'post deletion preserves journal');
reset role;
select pg_temp.verify(not exists(select from likes where post_id=:'limited')
 and not exists(select from comments where post_id=:'limited')
 and not exists(select from reports where post_id=:'shared'),'interaction cascades');
rollback;
