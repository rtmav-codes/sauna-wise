begin;

-- Additive columns for cross-device thermal-exposure session & feed sync
alter table public.profiles
  add column if not exists venue_presets jsonb not null default '[]'::jsonb
    check (jsonb_typeof(venue_presets) = 'array'),
  add column if not exists updated_at timestamptz not null default now();

alter table public.workouts
  add column if not exists session_id uuid,
  add column if not exists venue_name text not null default ''
    check (length(venue_name) <= 80),
  add column if not exists humidity_pct int
    check (humidity_pct is null or humidity_pct between 0 and 100),
  add column if not exists manual_avg_bpm int
    check (manual_avg_bpm is null or manual_avg_bpm between 30 and 240),
  add column if not exists time_cap_minutes int
    check (time_cap_minutes is null or time_cap_minutes between 1 and 180),
  add column if not exists thermal_comfort int
    check (thermal_comfort is null or thermal_comfort between 1 and 5),
  add column if not exists mood_tag text not null default ''
    check (length(mood_tag) <= 40),
  add column if not exists ending_modality text
    check (ending_modality is null or ending_modality in ('heat', 'cold')),
  add column if not exists transition_lags jsonb not null default '[]'::jsonb
    check (jsonb_typeof(transition_lags) = 'array'),
  add column if not exists updated_at timestamptz not null default now();

create unique index if not exists workouts_user_session_id
  on public.workouts (user_id, session_id)
  where session_id is not null;

alter table public.posts
  add column if not exists workout_date bigint
    check (workout_date is null or workout_date >= 0),
  add column if not exists venue_name text not null default ''
    check (length(venue_name) <= 80),
  add column if not exists temperature text not null default ''
    check (length(temperature) <= 24),
  add column if not exists humidity_pct int
    check (humidity_pct is null or humidity_pct between 0 and 100);

create unique index if not exists posts_user_workout_date
  on public.posts (user_id, workout_date)
  where workout_date is not null;

-- Consolidate permissive SELECT policies on profiles and posts to eliminate
-- multiple_permissive_policies performance warnings while preserving exact access rules.
drop policy if exists own_profile on public.profiles;
drop policy if exists shared_profiles on public.profiles;

create policy profiles_select on public.profiles for select to authenticated
  using (
    id = (select auth.uid())
    or (
      not sauna_private.blocked(id)
      and (
        visibility = 'public'
        or (
          visibility = 'followers'
          and exists (
            select 1 from public.follows f
            where f.user_id = (select auth.uid()) and f.target_id = profiles.id
          )
        )
      )
    )
  );

create policy profiles_insert on public.profiles for insert to authenticated
  with check (id = (select auth.uid()));

create policy profiles_update on public.profiles for update to authenticated
  using (id = (select auth.uid()))
  with check (id = (select auth.uid()));

drop policy if exists own_posts on public.posts;
drop policy if exists shared_posts on public.posts;

create policy posts_select on public.posts for select to authenticated
  using (
    user_id = (select auth.uid())
    or (
      not sauna_private.blocked(user_id)
      and (
        visibility = 'public'
        or (
          visibility = 'followers'
          and exists (
            select 1 from public.follows f
            where f.user_id = (select auth.uid()) and f.target_id = posts.user_id
          )
        )
      )
    )
  );

create policy posts_insert on public.posts for insert to authenticated
  with check (user_id = (select auth.uid()));

create policy posts_update on public.posts for update to authenticated
  using (user_id = (select auth.uid()))
  with check (user_id = (select auth.uid()));

create policy posts_delete on public.posts for delete to authenticated
  using (user_id = (select auth.uid()));

-- Ensure PostgREST reloads schema cache immediately
notify pgrst, 'reload schema';

commit;
