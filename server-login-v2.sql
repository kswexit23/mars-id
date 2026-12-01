-- Mars ID login v2: password column + login/set-password/admin-roster RPCs.
-- Admin roster is restricted to the founder account, authenticated by its password hash.

alter table public.mars_citizens add column if not exists pw_hash text not null default '';

-- JOIN v2: accepts an optional password hash. Existing-email joins claim the
-- password slot if it is still empty.
drop function if exists public.mars_join(text, text, text, text);
create or replace function public.mars_join(p_name text, p_email text, p_nation text, p_photo text, p_pw_hash text default '')
returns json language plpgsql security definer set search_path = public as $$
declare v_count bigint; v_grant bigint; v_row public.mars_citizens;
begin
  select * into v_row from public.mars_citizens where email = lower(trim(p_email));
  if found then
    if v_row.pw_hash = '' and coalesce(p_pw_hash, '') <> '' then
      update public.mars_citizens set pw_hash = p_pw_hash where seq = v_row.seq returning * into v_row;
    end if;
    return json_build_object('id', v_row.id, 'coins', v_row.coins, 'name', v_row.name,
      'nation', v_row.nation, 'dob', v_row.dob, 'root', v_row.root,
      'passCountry', v_row.pass_country, 'passMask', v_row.pass_mask,
      'verified', v_row.pass_hash <> '', 'photo', v_row.photo, 'existing', true,
      'pwSet', v_row.pw_hash <> '');
  end if;
  select count(*) into v_count from public.mars_citizens;
  v_grant := case when v_count < 100 then 1000 when v_count < 1000 then 500
                  when v_count < 10000 then 250 when v_count < 100000 then 100 else 50 end;
  insert into public.mars_citizens(name, email, nation, photo, coins, pw_hash)
  values (p_name, lower(trim(p_email)), coalesce(p_nation, ''), coalesce(p_photo, ''), v_grant, coalesce(p_pw_hash, ''))
  returning * into v_row;
  return json_build_object('id', v_row.id, 'coins', v_row.coins, 'name', v_row.name,
    'nation', v_row.nation, 'dob', '', 'root', '', 'passCountry', '', 'passMask', '',
    'verified', false, 'photo', v_row.photo, 'existing', false, 'pwSet', v_row.pw_hash <> '');
end $$;

-- LOGIN: verifies the password hash and returns the citizen's own record.
create or replace function public.mars_login(p_email text, p_pw_hash text)
returns json language plpgsql security definer set search_path = public as $$
declare v_row public.mars_citizens;
begin
  select * into v_row from public.mars_citizens where email = lower(trim(p_email));
  if not found then return json_build_object('found', false); end if;
  if v_row.pw_hash = '' then return json_build_object('found', true, 'needPw', true); end if;
  if v_row.pw_hash <> p_pw_hash then return json_build_object('found', true, 'ok', false); end if;
  return json_build_object('found', true, 'ok', true, 'id', v_row.id, 'coins', v_row.coins,
    'name', v_row.name, 'nation', v_row.nation, 'dob', v_row.dob, 'root', v_row.root,
    'passCountry', v_row.pass_country, 'passMask', v_row.pass_mask,
    'verified', v_row.pass_hash <> '', 'photo', v_row.photo, 'date', to_char(v_row.created_at, 'YYYY-MM-DD'));
end $$;

-- SET PASSWORD: claims the slot when empty, otherwise requires the old hash.
create or replace function public.mars_set_pw(p_email text, p_old_hash text, p_new_hash text)
returns json language plpgsql security definer set search_path = public as $$
declare v_row public.mars_citizens;
begin
  select * into v_row from public.mars_citizens where email = lower(trim(p_email));
  if not found then return json_build_object('ok', false, 'reason', 'notfound'); end if;
  if coalesce(p_new_hash, '') = '' then return json_build_object('ok', false, 'reason', 'empty'); end if;
  if v_row.pw_hash = '' or v_row.pw_hash = p_old_hash then
    update public.mars_citizens set pw_hash = p_new_hash where seq = v_row.seq;
    return json_build_object('ok', true);
  end if;
  return json_build_object('ok', false, 'reason', 'mismatch');
end $$;

-- ADMIN ROSTER: full citizen list, founder account only (email + password hash).
create or replace function public.mars_admin_list(p_email text, p_pw_hash text)
returns json language plpgsql security definer set search_path = public as $$
declare v json;
begin
  if lower(trim(p_email)) <> 'kswexit23@gmail.com' then return json_build_object('ok', false); end if;
  if not exists (select 1 from public.mars_citizens
                 where email = lower(trim(p_email)) and pw_hash = p_pw_hash and pw_hash <> '') then
    return json_build_object('ok', false);
  end if;
  select coalesce(json_agg(x), '[]'::json) into v from (
    select seq, id, name, email, nation, dob, coins, (pass_hash <> '') as verified,
           to_char(created_at, 'YYYY-MM-DD') as date
    from public.mars_citizens order by seq asc
  ) x;
  return json_build_object('ok', true, 'rows', v);
end $$;

grant execute on function public.mars_join(text, text, text, text, text) to anon;
grant execute on function public.mars_login(text, text) to anon;
grant execute on function public.mars_set_pw(text, text, text) to anon;
grant execute on function public.mars_admin_list(text, text) to anon;
