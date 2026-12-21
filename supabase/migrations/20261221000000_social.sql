begin;

create table public.profiles (
  id uuid primary key references auth.users on delete cascade,
  username text unique check (length(username) between 3 and 24
    and username ~ '^[A-Za-z0-9_]+([.][A-Za-z0-9_]+)*$'),
  name text not null default '' check (length(name) <= 30),
  bio text not null default '' check (length(bio) <= 160),
  avatar text check (octet_length(avatar) <= 524288 and
    (avatar = '' or avatar ~ '^data:image/(jpeg|png|webp);base64,[A-Za-z0-9+/]+=*$')),
  visibility text not null default 'private' check (visibility in ('private','followers','public')),
  unit text check (unit in ('F','C')),
  favorite int not null default 0 check (favorite between 0 and 3),
  goal int check (goal between 1 and 30)
);
create unique index profiles_handle on public.profiles (lower(username)) where username is not null;

create table public.workouts (
  user_id uuid not null references auth.users on delete cascade,
  date bigint not null check (date >= 0),
  mode int not null check (mode between 0 and 3),
  ms bigint not null check (ms > 0),
  splits jsonb not null default '[]' check (jsonb_typeof(splits) = 'array'),
  temps jsonb not null default '[]' check (jsonb_typeof(temps) = 'array'),
  notes text not null default '' check (length(notes) <= 160),
  primary key (user_id,date)
);

-- Independent snapshot. Left embed profiles so a hidden author doesn't hide a post.
create table public.posts (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles on delete cascade,
  date bigint not null check (date >= 0),
  mode int not null check (mode between 0 and 3),
  ms bigint not null check (ms > 0),
  caption text not null default '' check (length(caption) <= 400),
  visibility text not null check (visibility in ('public','followers')),
  photo text check (octet_length(photo) <= 2097152 and
    (photo = '' or photo ~ '^data:image/(jpeg|png|webp);base64,[A-Za-z0-9+/]+=*$'))
);
create index posts_feed on public.posts (date desc,id);
create index posts_author on public.posts (user_id,date desc);

create table public.likes (
  user_id uuid references public.profiles on delete cascade,
  post_id uuid references public.posts on delete cascade,
  primary key (user_id,post_id)
);
create index likes_post on public.likes (post_id);
create table public.comments (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles on delete cascade,
  post_id uuid not null references public.posts on delete cascade,
  body text not null check (length(body) <= 500 and body ~ '[^[:space:]]'),
  created_at timestamptz not null default now()
);
create index comments_post on public.comments (post_id,created_at);
create index comments_author on public.comments (user_id);
create table public.follows (
  user_id uuid references public.profiles on delete cascade,
  target_id uuid references public.profiles on delete cascade,
  primary key (user_id,target_id),
  check (user_id <> target_id)
);
create index follows_target on public.follows (target_id);
create table public.blocks (
  user_id uuid references public.profiles on delete cascade,
  target_id uuid references public.profiles on delete cascade,
  primary key (user_id,target_id),
  check (user_id <> target_id)
);
create index blocks_target on public.blocks (target_id);
create table public.reports (
  user_id uuid references public.profiles on delete cascade,
  post_id uuid references public.posts on delete cascade,
  primary key (user_id,post_id)
);
create index reports_post on public.reports (post_id);

-- Only the migration owner reads both directions outside RLS. No arbitrary viewer argument.
create schema if not exists sauna_private;
revoke all on schema sauna_private from public, anon, authenticated;
grant usage on schema sauna_private to authenticated;
create function sauna_private.blocked(other_user uuid) returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select from public.blocks b
    where (b.user_id = auth.uid() and b.target_id = other_user)
       or (b.target_id = auth.uid() and b.user_id = other_user)
  )
$$;
revoke all on function sauna_private.blocked(uuid) from public, anon, authenticated;
grant execute on function sauna_private.blocked(uuid) to authenticated;

alter table public.profiles enable row level security;
alter table public.workouts enable row level security;
alter table public.posts enable row level security;
alter table public.likes enable row level security;
alter table public.comments enable row level security;
alter table public.follows enable row level security;
alter table public.blocks enable row level security;
alter table public.reports enable row level security;

revoke all on public.profiles, public.workouts, public.posts, public.likes,
  public.comments, public.follows, public.blocks, public.reports from public, anon, authenticated;
grant select, insert, update on public.profiles to authenticated;
grant select, insert, update, delete on public.workouts, public.posts to authenticated;
grant select, insert, delete on public.likes, public.follows, public.blocks, public.reports to authenticated;
grant select, insert (id,user_id,post_id,body), delete on public.comments to authenticated;

create policy own_blocks on public.blocks for all to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
create policy own_follows on public.follows for all to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()) and not sauna_private.blocked(target_id));

create policy own_profile on public.profiles for all to authenticated
  using (id = (select auth.uid())) with check (id = (select auth.uid()));
create policy shared_profiles on public.profiles for select to authenticated
  using ((select auth.uid()) is not null and not sauna_private.blocked(id)
    and (visibility = 'public' or (visibility = 'followers' and exists (
      select from public.follows f where f.user_id = (select auth.uid()) and f.target_id = profiles.id
    ))));

create policy own_journal on public.workouts for all to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
create policy own_posts on public.posts for all to authenticated
  using (user_id = (select auth.uid())) with check (user_id = (select auth.uid()));
create policy shared_posts on public.posts for select to authenticated
  using ((select auth.uid()) is not null and not sauna_private.blocked(user_id)
    and (visibility = 'public' or (visibility = 'followers' and exists (
      select from public.follows f where f.user_id = (select auth.uid()) and f.target_id = posts.user_id
    ))));

-- Parent SELECT runs under the viewer's post policies. No reverse dependency.
create policy read_likes on public.likes for select to authenticated
  using (not sauna_private.blocked(user_id) and exists (select from public.posts where id = likes.post_id));
create policy add_like on public.likes for insert to authenticated
  with check (user_id = (select auth.uid()) and exists (select from public.posts where id = likes.post_id));
create policy remove_like on public.likes for delete to authenticated using (user_id = (select auth.uid()));
create policy read_comments on public.comments for select to authenticated
  using (not sauna_private.blocked(user_id) and exists (select from public.posts where id = comments.post_id));
create policy add_comment on public.comments for insert to authenticated
  with check (user_id = (select auth.uid()) and exists (select from public.posts where id = comments.post_id));
create policy remove_comment on public.comments for delete to authenticated using (user_id = (select auth.uid()));
create policy own_reports on public.reports for all to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()) and exists (
    select from public.posts where id = reports.post_id and user_id <> (select auth.uid())
  ));
commit;
