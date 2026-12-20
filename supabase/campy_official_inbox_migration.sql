-- Authenticated shared inbox for Campy Official.
-- Run after schema.sql and the existing chat/storage migrations.

alter table public.messages
  add column if not exists image_bucket text not null default 'campy-images';
alter table public.messages
  drop constraint if exists messages_image_bucket_check;
alter table public.messages
  add constraint messages_image_bucket_check
  check (image_bucket in ('campy-images', 'campy-chat-images'));
alter table public.messages
  drop constraint if exists messages_private_image_path_check;
alter table public.messages
  add constraint messages_private_image_path_check
  check (
    image_path is null
    or image_bucket = 'campy-images'
    or (
      (storage.foldername(image_path))[1] = sender_id::text
      and (storage.foldername(image_path))[2] = 'chat'
    )
  );
grant insert (image_bucket) on public.messages to authenticated;

create table if not exists public.campy_official_messages (
  id uuid primary key default gen_random_uuid(),
  sender_id uuid not null references public.profiles(id) on delete cascade,
  body text check (body is null or char_length(body) <= 5000),
  image_path text,
  image_bucket text not null default 'campy-chat-images'
    check (image_bucket = 'campy-chat-images'),
  check (
    image_path is null
    or (
      (storage.foldername(image_path))[1] = sender_id::text
      and (storage.foldername(image_path))[2] = 'chat'
    )
  ),
  created_at timestamptz not null default now(),
  check (nullif(trim(body), '') is not null or image_path is not null)
);

create index if not exists campy_official_messages_created_idx
  on public.campy_official_messages (created_at desc);
create index if not exists campy_official_messages_sender_created_idx
  on public.campy_official_messages (sender_id, created_at desc);

alter table public.campy_official_messages enable row level security;
revoke all on public.campy_official_messages from public, anon;
grant select, insert on public.campy_official_messages to authenticated;

drop policy if exists "Members read Campy Official messages"
  on public.campy_official_messages;
create policy "Members read Campy Official messages"
  on public.campy_official_messages
  for select to authenticated
  using (
    (select auth.uid()) is not null
    and not public.is_blocked_between(
      (select auth.uid()),
      sender_id
    )
  );

drop policy if exists "Members send their own Campy Official messages"
  on public.campy_official_messages;
create policy "Members send their own Campy Official messages"
  on public.campy_official_messages
  for insert to authenticated
  with check (
    sender_id = (select auth.uid())
    and (
      image_path is null
      or (
        image_bucket = 'campy-chat-images'
        and
        (storage.foldername(image_path))[1] = (select auth.uid())::text
        and (storage.foldername(image_path))[2] = 'chat'
      )
    )
  );

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values (
  'campy-chat-images',
  'campy-chat-images',
  false,
  8388608,
  array['image/jpeg', 'image/png', 'image/webp']
)
on conflict (id) do update
set public = false,
    file_size_limit = excluded.file_size_limit,
    allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists "Members upload their own chat images" on storage.objects;
create policy "Members upload their own chat images"
  on storage.objects
  for insert to authenticated
  with check (
    bucket_id = 'campy-chat-images'
    and (storage.foldername(name))[1] = (select auth.uid())::text
    and (storage.foldername(name))[2] = 'chat'
  );

drop policy if exists "Chat participants read chat images" on storage.objects;
create policy "Chat participants read chat images"
  on storage.objects
  for select to authenticated
  using (
    bucket_id = 'campy-chat-images'
    and (
      (storage.foldername(name))[1] = (select auth.uid())::text
      or exists (
        select 1
        from public.campy_official_messages m
        where m.image_path = name
          and not public.is_blocked_between(
            (select auth.uid()),
            m.sender_id
          )
      )
      or exists (
        select 1
        from public.messages m
        join public.conversations c on c.id = m.conversation_id
        where m.image_path = name
          and m.image_bucket = 'campy-chat-images'
          and (select auth.uid()) in (c.participant_a, c.participant_b)
          and not public.is_blocked_between(
            (select auth.uid()),
            case
              when c.participant_a = (select auth.uid()) then c.participant_b
              else c.participant_a
            end
          )
      )
    )
  );

drop policy if exists "Members delete their own chat images" on storage.objects;
create policy "Members delete their own chat images"
  on storage.objects
  for delete to authenticated
  using (
    bucket_id = 'campy-chat-images'
    and (storage.foldername(name))[1] = (select auth.uid())::text
  );

do $$
begin
  if exists (
    select 1
    from pg_publication
    where pubname = 'supabase_realtime'
  ) and not exists (
    select 1
    from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'campy_official_messages'
  ) then
    alter publication supabase_realtime
      add table public.campy_official_messages;
  end if;
end
$$;
