-- Gig applications for Campy Wants & Gigs.
-- Keeps wants and gigs separate while allowing each gig to show applicant totals.

create table if not exists public.gig_applications (
  id uuid primary key default gen_random_uuid(),
  gig_post_id uuid not null references public.wanted_posts(id) on delete cascade,
  applicant_id uuid not null references public.profiles(id) on delete cascade,
  status text not null default 'applied'
    check (status in ('applied','selected','rejected')),
  applied_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (gig_post_id, applicant_id)
);

create index if not exists gig_applications_gig_idx
  on public.gig_applications (gig_post_id, applied_at desc);
create index if not exists gig_applications_applicant_idx
  on public.gig_applications (applicant_id, applied_at desc);

alter table public.gig_applications enable row level security;

drop policy if exists "Gig applicant counts are readable" on public.gig_applications;
create policy "Gig applicant counts are readable" on public.gig_applications
  for select to anon, authenticated using (
    gig_post_id in (
      select id from public.wanted_posts
      where post_type = 'gig' and status = 'open'
    )
    and (applicant_id = (select auth.uid())
      or exists (
        select 1 from public.wanted_posts w
        where w.id = gig_post_id and w.user_id = (select auth.uid())
      ))
  );

drop policy if exists "Members apply to gigs" on public.gig_applications;
create policy "Members apply to gigs" on public.gig_applications
  for insert to authenticated with check (
    applicant_id = (select auth.uid())
    and exists (
      select 1 from public.wanted_posts
      where id = gig_post_id and post_type = 'gig' and status = 'open'
    )
  );

drop policy if exists "Gig owners manage applications" on public.gig_applications;
create policy "Gig owners manage applications" on public.gig_applications
  for update to authenticated using (
    exists (
      select 1 from public.wanted_posts w
      where w.id = gig_post_id and w.user_id = (select auth.uid())
    )
  ) with check (
    exists (
      select 1 from public.wanted_posts w
      where w.id = gig_post_id and w.user_id = (select auth.uid())
    )
  );

drop policy if exists "Applicants withdraw gig applications" on public.gig_applications;
create policy "Applicants withdraw gig applications" on public.gig_applications
  for delete to authenticated using (
    applicant_id = (select auth.uid())
  );

grant select on public.gig_applications to anon, authenticated;
grant insert, update, delete on public.gig_applications to authenticated;

create or replace function public.apply_to_gig(p_gig_post_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
  owner_id uuid;
  application_count integer;
begin
  if actor is null then raise exception 'Sign in to apply for a gig'; end if;

  select w.user_id into owner_id
  from public.wanted_posts w
  where w.id = p_gig_post_id
    and w.post_type = 'gig'
    and w.status = 'open';
  if owner_id is null then raise exception 'That gig is no longer available'; end if;
  if owner_id = actor then raise exception 'You cannot apply to your own gig'; end if;

  insert into public.gig_applications (gig_post_id, applicant_id)
  values (p_gig_post_id, actor)
  on conflict (gig_post_id, applicant_id) do update
    set status = 'applied', updated_at = now();

  select count(*)::int into application_count
  from public.gig_applications
  where gig_post_id = p_gig_post_id;

  insert into public.notifications (recipient_id, sender_id, kind, title, body, data)
  values (
    owner_id,
    actor,
    'gig_application',
    'New gig application',
    'Someone applied to your gig.',
    jsonb_build_object('post_id', p_gig_post_id)
  );

  return jsonb_build_object(
    'applied', true,
    'application_count', application_count
  );
end;
$$;
revoke all on function public.apply_to_gig(uuid) from public;
grant execute on function public.apply_to_gig(uuid) to authenticated;

create or replace function public.gig_application_summary(p_gig_post_id uuid)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
  owner_id uuid;
  application_count integer;
  applied_by_me boolean;
begin
  select user_id into owner_id
  from public.wanted_posts
  where id = p_gig_post_id and post_type = 'gig';

  select count(*)::int into application_count
  from public.gig_applications
  where gig_post_id = p_gig_post_id;

  applied_by_me := actor is not null and exists (
    select 1 from public.gig_applications
    where gig_post_id = p_gig_post_id and applicant_id = actor
  );

  return jsonb_build_object(
    'application_count', coalesce(application_count, 0),
    'applied_by_me', coalesce(applied_by_me, false),
    'is_owner', owner_id is not null and owner_id = actor
  );
end;
$$;
revoke all on function public.gig_application_summary(uuid) from public;
grant execute on function public.gig_application_summary(uuid) to anon, authenticated;

create or replace function public.select_gig_applicant(p_gig_post_id uuid, p_applicant_id uuid)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
begin
  if actor is null then raise exception 'Sign in to select a gig applicant'; end if;

  if not exists (
    select 1 from public.wanted_posts
    where id = p_gig_post_id and post_type = 'gig' and user_id = actor
  ) then
    raise exception 'Only the gig owner can select applicants'; end if;

  update public.gig_applications
  set status = 'selected', updated_at = now()
  where gig_post_id = p_gig_post_id and applicant_id = p_applicant_id;

  if not found then raise exception 'That applicant has not applied'; end if;

  insert into public.notifications (recipient_id, sender_id, kind, title, body, data)
  values (
    p_applicant_id,
    actor,
    'gig_selected',
    'You were selected',
    'The gig owner selected you.',
    jsonb_build_object('post_id', p_gig_post_id)
  );

  return jsonb_build_object('selected', true);
end;
$$;
revoke all on function public.select_gig_applicant(uuid, uuid) from public;
grant execute on function public.select_gig_applicant(uuid, uuid) to authenticated;
