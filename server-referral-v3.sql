-- Mars ID referral v3: referred_by column + referral bonus in mars_join.
-- When a NEW citizen joins with a valid referral code, both sides get +100 coins.
-- Referral code = the referrer's citizen id text (e.g. MARS-00000001) or its number.

alter table public.mars_citizens add column if not exists referred_by bigint;

-- JOIN v3: extra p_ref parameter. Existing-email joins never earn referral bonuses.
drop function if exists public.mars_join(text, text, text, text, text);
create or replace function public.mars_join(p_name text, p_email text, p_nation text, p_photo text, p_pw_hash text default '', p_ref text default '')
returns json language plpgsql security definer set search_path = public as $$
declare v_count bigint; v_grant bigint; v_row public.mars_citizens;
        v_ref_seq bigint; v_ref_row public.mars_citizens; v_ref_bonus bigint := 0;
        v_ref_count bigint;
begin
  select * into v_row from public.mars_citizens where email = lower(trim(p_email));
  if found then
    if v_row.pw_hash = '' and coalesce(p_pw_hash, '') <> '' then
      update public.mars_citizens set pw_hash = p_pw_hash where seq = v_row.seq returning * into v_row;
    end if;
    select count(*) into v_ref_count from public.mars_citizens where referred_by = v_row.seq;
    return json_build_object('id', v_row.id, 'coins', v_row.coins, 'name', v_row.name,
      'nation', v_row.nation, 'dob', v_row.dob, 'root', v_row.root,
      'passCountry', v_row.pass_country, 'passMask', v_row.pass_mask,
      'verified', v_row.pass_hash <> '', 'photo', v_row.photo, 'existing', true,
      'pwSet', v_row.pw_hash <> '', 'refCount', v_ref_count, 'refBonus', 0);
  end if;
  -- Resolve the referral code (accepts "MARS-00000001" or "1").
  v_ref_seq := nullif(regexp_replace(coalesce(p_ref, ''), '[^0-9]', '', 'g'), '')::bigint;
  if v_ref_seq is not null then
    select * into v_ref_row from public.mars_citizens where seq = v_ref_seq;
    if not found then v_ref_seq := null; end if;
  end if;
  select count(*) into v_count from public.mars_citizens;
  v_grant := case when v_count < 100 then 1000 when v_count < 1000 then 500
                  when v_count < 10000 then 250 when v_count < 100000 then 100 else 50 end;
  if v_ref_seq is not null then v_ref_bonus := 100; end if;
  insert into public.mars_citizens(name, email, nation, photo, coins, pw_hash, referred_by)
  values (p_name, lower(trim(p_email)), coalesce(p_nation, ''), coalesce(p_photo, ''), v_grant + v_ref_bonus, coalesce(p_pw_hash, ''), v_ref_seq)
  returning * into v_row;
  if v_ref_seq is not null then
    update public.mars_citizens set coins = coins + 100 where seq = v_ref_seq;
  end if;
  return json_build_object('id', v_row.id, 'coins', v_row.coins, 'name', v_row.name,
    'nation', v_row.nation, 'dob', '', 'root', '', 'passCountry', '', 'passMask', '',
    'verified', false, 'photo', v_row.photo, 'existing', false, 'pwSet', v_row.pw_hash <> '',
    'refCount', 0, 'refBonus', v_ref_bonus);
end $$;

-- GET v2: include referral count.
create or replace function public.mars_get(p_email text)
returns json language plpgsql security definer set search_path = public as $$
declare v_row public.mars_citizens; v_ref_count bigint;
begin
  select * into v_row from public.mars_citizens where email = lower(trim(p_email));
  if not found then return json_build_object('found', false); end if;
  select count(*) into v_ref_count from public.mars_citizens where referred_by = v_row.seq;
  return json_build_object('found', true, 'id', v_row.id, 'coins', v_row.coins, 'name', v_row.name,
    'nation', v_row.nation, 'dob', v_row.dob, 'root', v_row.root,
    'passCountry', v_row.pass_country, 'passMask', v_row.pass_mask,
    'verified', v_row.pass_hash <> '', 'photo', v_row.photo, 'refCount', v_ref_count);
end $$;

-- LOGIN v2: include referral count.
create or replace function public.mars_login(p_email text, p_pw_hash text)
returns json language plpgsql security definer set search_path = public as $$
declare v_row public.mars_citizens; v_ref_count bigint;
begin
  select * into v_row from public.mars_citizens where email = lower(trim(p_email));
  if not found then return json_build_object('found', false); end if;
  if v_row.pw_hash = '' then return json_build_object('found', true, 'needPw', true); end if;
  if v_row.pw_hash <> p_pw_hash then return json_build_object('found', true, 'ok', false); end if;
  select count(*) into v_ref_count from public.mars_citizens where referred_by = v_row.seq;
  return json_build_object('found', true, 'ok', true, 'id', v_row.id, 'coins', v_row.coins,
    'name', v_row.name, 'nation', v_row.nation, 'dob', v_row.dob, 'root', v_row.root,
    'passCountry', v_row.pass_country, 'passMask', v_row.pass_mask,
    'verified', v_row.pass_hash <> '', 'photo', v_row.photo, 'date', to_char(v_row.created_at, 'YYYY-MM-DD'),
    'refCount', v_ref_count);
end $$;

grant execute on function public.mars_join(text, text, text, text, text, text) to anon;
grant execute on function public.mars_get(text) to anon;
grant execute on function public.mars_login(text, text) to anon;
