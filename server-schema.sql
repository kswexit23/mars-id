-- Mars ID shared registry (runs on the Jjosu Supabase project, public schema)
-- Access is RPC-only: RLS is enabled with no policies, all functions are SECURITY DEFINER.

create sequence if not exists public.mars_seq start with 1;

create table if not exists public.mars_citizens (
  seq bigint primary key default nextval('public.mars_seq'),
  id text generated always as ('MARS-' || lpad(seq::text, 8, '0')) stored,
  name text not null,
  email text not null unique,
  nation text not null default '',
  dob text not null default '',
  root text not null default '',
  pass_country text not null default '',
  pass_mask text not null default '',
  pass_hash text not null default '',
  photo text not null default '',
  coins bigint not null default 0,
  created_at timestamptz not null default now()
);

alter table public.mars_citizens enable row level security;
revoke all on table public.mars_citizens from anon, authenticated;
revoke all on sequence public.mars_seq from anon, authenticated;

-- JOIN: returns existing record for the email, or creates a new citizen.
-- Signup grant follows the growth stage: <100 -> 1000, <1000 -> 500, <10000 -> 250, <100000 -> 100, else 50.
create or replace function public.mars_join(p_name text, p_email text, p_nation text, p_photo text)
returns json language plpgsql security definer set search_path = public as $$
declare v_count bigint; v_grant bigint; v_row public.mars_citizens;
begin
  select * into v_row from public.mars_citizens where email = lower(trim(p_email));
  if found then
    return json_build_object('id', v_row.id, 'coins', v_row.coins, 'name', v_row.name,
      'nation', v_row.nation, 'dob', v_row.dob, 'root', v_row.root,
      'passCountry', v_row.pass_country, 'passMask', v_row.pass_mask,
      'verified', v_row.pass_hash <> '', 'photo', v_row.photo, 'existing', true);
  end if;
  select count(*) into v_count from public.mars_citizens;
  v_grant := case when v_count < 100 then 1000 when v_count < 1000 then 500
                  when v_count < 10000 then 250 when v_count < 100000 then 100 else 50 end;
  insert into public.mars_citizens(name, email, nation, photo, coins)
  values (p_name, lower(trim(p_email)), coalesce(p_nation, ''), coalesce(p_photo, ''), v_grant)
  returning * into v_row;
  return json_build_object('id', v_row.id, 'coins', v_row.coins, 'name', v_row.name,
    'nation', v_row.nation, 'dob', '', 'root', '', 'passCountry', '', 'passMask', '',
    'verified', false, 'photo', v_row.photo, 'existing', false);
end $$;

-- GET own record by email (restore on a new device).
create or replace function public.mars_get(p_email text)
returns json language plpgsql security definer set search_path = public as $$
declare v_row public.mars_citizens;
begin
  select * into v_row from public.mars_citizens where email = lower(trim(p_email));
  if not found then return json_build_object('found', false); end if;
  return json_build_object('found', true, 'id', v_row.id, 'coins', v_row.coins, 'name', v_row.name,
    'nation', v_row.nation, 'dob', v_row.dob, 'root', v_row.root,
    'passCountry', v_row.pass_country, 'passMask', v_row.pass_mask,
    'verified', v_row.pass_hash <> '', 'photo', v_row.photo);
end $$;

-- VERIFY: attach passport hash etc. First verification grants +1000 bonus.
create or replace function public.mars_verify(p_email text, p_pass_hash text, p_pass_mask text,
    p_pass_country text, p_dob text, p_root text, p_photo text)
returns json language plpgsql security definer set search_path = public as $$
declare v_row public.mars_citizens; v_bonus bigint := 0;
begin
  select * into v_row from public.mars_citizens where email = lower(trim(p_email));
  if not found then return json_build_object('ok', false); end if;
  if v_row.pass_hash = '' and p_pass_hash <> '' then v_bonus := 1000; end if;
  update public.mars_citizens set
    pass_hash = case when p_pass_hash <> '' then p_pass_hash else pass_hash end,
    pass_mask = case when p_pass_mask <> '' then p_pass_mask else pass_mask end,
    pass_country = case when p_pass_country <> '' then p_pass_country else pass_country end,
    dob = case when p_dob <> '' then p_dob else dob end,
    root = case when p_root <> '' then p_root else root end,
    photo = case when p_photo <> '' then p_photo else photo end,
    coins = coins + v_bonus
  where email = lower(trim(p_email))
  returning * into v_row;
  return json_build_object('ok', true, 'coins', v_row.coins, 'bonus', v_bonus, 'id', v_row.id);
end $$;

-- SET PHOTO only (card edit).
create or replace function public.mars_set_photo(p_email text, p_photo text)
returns json language plpgsql security definer set search_path = public as $$
begin
  update public.mars_citizens set photo = p_photo where email = lower(trim(p_email));
  return json_build_object('ok', found);
end $$;

-- SET COINS (client-mirrored balance; last writer wins, prototype trust model).
create or replace function public.mars_set_coins(p_email text, p_coins bigint)
returns json language plpgsql security definer set search_path = public as $$
begin
  update public.mars_citizens set coins = p_coins where email = lower(trim(p_email));
  return json_build_object('ok', found, 'coins', p_coins);
end $$;

-- STATS for the global counter.
create or replace function public.mars_stats()
returns json language plpgsql security definer set search_path = public as $$
declare v_total bigint; v_verified bigint;
begin
  select count(*), count(*) filter (where pass_hash <> '') into v_total, v_verified from public.mars_citizens;
  return json_build_object('total', v_total, 'verified', v_verified);
end $$;

-- PUBLIC LIST: latest citizens, public fields only (no email, no photo).
create or replace function public.mars_public_list(p_limit int)
returns json language plpgsql security definer set search_path = public as $$
declare v json;
begin
  select coalesce(json_agg(x), '[]'::json) into v from (
    select id, name, nation, coins, (pass_hash <> '') as verified, created_at
    from public.mars_citizens order by seq desc limit greatest(1, least(p_limit, 100))
  ) x;
  return v;
end $$;

grant execute on function public.mars_join(text, text, text, text) to anon;
grant execute on function public.mars_get(text) to anon;
grant execute on function public.mars_verify(text, text, text, text, text, text, text) to anon;
grant execute on function public.mars_set_photo(text, text) to anon;
grant execute on function public.mars_set_coins(text, bigint) to anon;
grant execute on function public.mars_stats() to anon;
grant execute on function public.mars_public_list(int) to anon;
