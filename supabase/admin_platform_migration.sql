-- Campy admin tools: member search + platform analytics.
--
-- Run after `commerce_notifications_migration.sql` and
-- `push_welcome_wanted_migration.sql`. Everything here is a security-definer
-- RPC guarded by public.is_campy_admin(), so a signed-in non-admin simply gets
-- an exception and can never read another member's data.
--
--   admin_search_profiles(query, limit) -> members, with how many listings and
--                                          completed sales each one has, plus
--                                          their shop (if any) so a vendor can
--                                          be verified in the same row
--   admin_set_shop_status(shop, status) -> approve/suspend a vendor's shop
--   admin_platform_stats()             -> one JSON blob with every headline
--                                          number the platform dashboard needs
--
-- The corresponding client UI lives in lib/pages/admin/admin_hub_page.dart.

-- --- admin_search_profiles: find a member to verify or message -------------
create or replace function public.admin_search_profiles(
  p_query text default null,
  p_limit integer default 60
)
returns table (
  id uuid,
  name text,
  photo_url text,
  university_name text,
  is_verified boolean,
  is_system_account boolean,
  listing_count integer,
  sold_count integer,
  shop_id uuid,
  shop_name text,
  shop_status text,
  created_at timestamptz
)
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if not (select public.is_campy_admin()) then
    raise exception 'Only Campy admins can search members';
  end if;

  return query
  select
    p.id,
    p.name,
    p.photo_url,
    u.name as university_name,
    p.is_verified,
    p.is_system_account,
    (select count(*)::int
       from public.listings l
      where l.seller_id = p.id and l.status <> 'deleted') as listing_count,
    (select count(*)::int
       from public.deals d
      where d.seller_id = p.id and d.status in ('accepted', 'completed')) as sold_count,
    s.id as shop_id,
    s.name as shop_name,
    s.status as shop_status,
    p.created_at
  from public.profiles p
  left join public.universities u on u.id = p.university_id
  left join public.vendor_shops s on s.owner_id = p.id
  where coalesce(btrim(p_query), '') = ''
     or p.name ilike '%' || btrim(p_query) || '%'
     or s.name ilike '%' || btrim(p_query) || '%'
  order by p.is_verified asc, p.created_at desc
  limit greatest(1, least(coalesce(p_limit, 60), 200));
end;
$$;
revoke all on function public.admin_search_profiles(text, integer) from public;
grant execute on function public.admin_search_profiles(text, integer) to authenticated;

-- --- admin_set_shop_status: approve, suspend or re-open a vendor's shop ----
create or replace function public.admin_set_shop_status(
  p_shop_id uuid,
  p_status text
)
returns void
language plpgsql
security definer
set search_path = ''
as $$
begin
  if not (select public.is_campy_admin()) then
    raise exception 'Only Campy admins can change shop status';
  end if;
  if p_status not in ('verified', 'pending', 'suspended', 'unverified', 'rejected') then
    raise exception 'Unsupported shop status: %', p_status;
  end if;
  update public.vendor_shops
     set status = p_status,
         updated_at = now()
   where id = p_shop_id;
end;
$$;
revoke all on function public.admin_set_shop_status(uuid, text) from public;
grant execute on function public.admin_set_shop_status(uuid, text) to authenticated;

-- --- admin_platform_stats: the platform dashboard -------------------------
create or replace function public.admin_platform_stats()
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  stats jsonb;
begin
  if not (select public.is_campy_admin()) then
    raise exception 'Only Campy admins can view platform analytics';
  end if;

  select jsonb_build_object(
    'members', jsonb_build_object(
      'total', (select count(*) from public.profiles),
      'verified', (select count(*) from public.profiles where is_verified),
      'joined_7d', (select count(*) from public.profiles
                      where created_at >= now() - interval '7 days'),
      'joined_30d', (select count(*) from public.profiles
                      where created_at >= now() - interval '30 days')
    ),
    'shops', jsonb_build_object(
      'total', (select count(*) from public.vendor_shops)
    ),
    'listings', jsonb_build_object(
      'active', (select count(*) from public.listings where status = 'active'),
      'sold', (select count(*) from public.listings where status = 'sold'),
      'deleted', (select count(*) from public.listings where status = 'deleted'),
      'available_units', (select coalesce(sum(quantity_available), 0)
                            from public.listings where status = 'active')
    ),
    'orders', jsonb_build_object(
      'pending', (select count(*) from public.deals where status = 'pending'),
      'accepted', (select count(*) from public.deals where status = 'accepted'),
      'completed', (select count(*) from public.deals where status = 'completed'),
      'rejected', (select count(*) from public.deals where status = 'rejected'),
      'cancelled', (select count(*) from public.deals where status = 'cancelled'),
      'sold_units', (select coalesce(sum(quantity), 0) from public.deals
                       where status in ('accepted', 'completed'))
    ),
    -- Busiest and quietest seller, by completed sales and by live stock.
    'per_seller', jsonb_build_object(
      'max_sold', (select coalesce(max(c), 0) from (
        select count(*) as c from public.deals
         where status in ('accepted', 'completed') group by seller_id) t),
      'min_sold', (select coalesce(min(c), 0) from (
        select count(*) as c from public.deals
         where status in ('accepted', 'completed') group by seller_id) t),
      'max_available', (select coalesce(max(s), 0) from (
        select sum(quantity_available) as s from public.listings
         where status = 'active' group by seller_id) t),
      'min_available', (select coalesce(min(s), 0) from (
        select sum(quantity_available) as s from public.listings
         where status = 'active' group by seller_id) t)
    ),
    'wanted', jsonb_build_object(
      'open', (select count(*) from public.wanted_posts where status = 'open'),
      'total', (select count(*) from public.wanted_posts)
    ),
    'reviews', jsonb_build_object(
      'total', (select count(*) from public.reviews),
      'average', (select coalesce(round(avg(stars)::numeric, 2), 0)
                    from public.reviews)
    )
  ) into stats;

  return stats;
end;
$$;
revoke all on function public.admin_platform_stats() from public;
grant execute on function public.admin_platform_stats() to authenticated;

-- --- admin_message_member: a Campy admin DMs one member --------------------
-- Sibling of send_official_message() (in push_welcome_wanted_migration.sql),
-- but guarded by is_campy_admin() instead of the "verified official account"
-- flag, so any admin can message any member straight from the Chats inbox.
-- The member gets it as an ordinary direct conversation, exactly like the
-- sign-up welcome DM.
create or replace function public.admin_message_member(
  p_recipient uuid,
  p_body text
)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  actor uuid := (select auth.uid());
  conversation_uuid uuid;
begin
  if not (select public.is_campy_admin()) then
    raise exception 'Only Campy admins can message members';
  end if;
  if p_recipient is null then raise exception 'Choose a recipient'; end if;
  if p_recipient = actor then raise exception 'You cannot message yourself'; end if;
  if length(btrim(coalesce(p_body, ''))) < 1 then raise exception 'Write a message'; end if;

  select c.id into conversation_uuid
  from public.conversations c
  where c.listing_id is null and c.wanted_post_id is null
    and ((c.participant_a = actor and c.participant_b = p_recipient)
      or (c.participant_a = p_recipient and c.participant_b = actor))
  limit 1;

  if conversation_uuid is null then
    insert into public.conversations (participant_a, participant_b)
    values (actor, p_recipient)
    returning id into conversation_uuid;
  end if;

  insert into public.messages (conversation_id, sender_id, body)
  values (conversation_uuid, actor, p_body);

  insert into public.notifications
    (recipient_id, sender_id, kind, title, body, conversation_id, data)
  values (
    p_recipient, actor, 'campy_official_message', 'Campy admin', p_body,
    conversation_uuid,
    jsonb_build_object('conversation_id', conversation_uuid, 'official', true)
  );

  return conversation_uuid;
end;
$$;
revoke all on function public.admin_message_member(uuid, text) from public;
grant execute on function public.admin_message_member(uuid, text) to authenticated;
