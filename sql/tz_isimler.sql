-- Tazzomania · Yasaklı isimler ve isim değiştirme (Spin Gladiators v55 uyarlaması)
-- Tekrar çalıştırılabilir (idempotent).

-- 1) Tablolar ----------------------------------------------------------------
create table if not exists public.name_blocklist (
  word text primary key,
  label text,
  exact boolean not null default false,
  added_at timestamptz not null default now()
);
create table if not exists public.name_locks (
  user_id uuid not null,
  name_key text not null,
  old_name text,
  at timestamptz not null default now(),
  primary key (user_id, name_key)
);
-- Oyuna "ismin değiştirildi" bilgisini taşır (oyun my_status ile okur, ack_rename ile kapatır)
create table if not exists public.name_renames (
  user_id uuid primary key,
  new_name text not null,
  at timestamptz not null default now(),
  acked_at timestamptz
);
alter table public.name_blocklist enable row level security;
alter table public.name_locks enable row level security;
alter table public.name_renames enable row level security;

-- 2) Yardımcılar -------------------------------------------------------------
create or replace function public._norm_letters(p text) returns text language sql immutable as $$
  select regexp_replace(translate(lower(coalesce(p, '')),
    'çğıöşüâîûäëïñáéíóúàèìòùаеорсухкмтнвіј013457@$€!|',
    'cgiosuaiuaeinaeiouaeiouaeopcyxkmthbijoieastaseii'), '[^a-z]', '', 'g');
$$;

create or replace function public._name_key(p text) returns text language sql immutable as $$
  select regexp_replace(lower(translate(coalesce(p, ''), 'İIıŞşĞğÜüÖöÇçÂâÎîÛû', 'iiissgguuooccaaiiuu')), '[^a-z0-9]', '', 'g');
$$;

-- Çok dilli küfür / hakaret filtresi (Spin Gladiators ile aynı liste)
create or replace function public._bad_word(p_name text) returns boolean language plpgsql immutable as $$
declare raw text := lower(coalesce(p_name, '')); n text; letters text; sq text; w text;
long_words text[] := array[
 'orospu','orosbu','orspu','siktir','sikis','siker','sikim','sikik','sikic','yarrak','yarak','amcik','amcuk','aminako','aminakoy','amk','amq',
 'pezevenk','ananisik','ananiskm','ananiskim','anasini','anasinisik','annenisik','bacinisik','bacini','avradini','avradinisik','sulaleni','ecdadini','babanisik','kardesinisik','ananin','ananizi','yourmom','urmom','yomama','pezo','kahpe','yavsak','dalyarak','dallama','gavat','serefsiz','ibne','ipne','pust','kaltak','surtuk','fahise','gotveren','gotlek','kerhane','kevase',
 'fuck','fck','phuck','shit','bitch','biatch','cunt','pussy','nigger','nigga','faggot','whore','slut','asshole','arsehole','bastard','rapist','hitler',
 'penis','vagina','dildo','porn','motherf','cocksuck','dickhead','jizz','cumshot','blowjob','handjob','twat','retard',
 'fotze','wichser','hurensohn','schlampe','arschloch','ficken','fick',
 'putain','salope','encule','connard','connasse','merde','niquetamere','batard',
 'mierda','cabron','pendejo','gilipollas','maricon','culero','chinga','caralho','buceta','viado','putamadre','hijodeputa',
 'cazzo','vaffanculo','stronzo','puttana','minchia','coglione',
 'blyat','blyad','pizda','pizdec','huilo','yebat','pidor','pidar','mudak','zalupa',
 'sharmuta','charmuta','chinko','manko','caonima','tamade'];
short_words text[] := array['anan','anani','anana','ananzi','bacin','avradin','nazi','amk','aq','oc','pic','sik','got','am','dick','cock','fag','sex','xxx','ass','puta','puto','pute','suka','hui','huy','cum','kys'];
script_words text[] := array['блят','бляд','сука','хуй','хуе','пизд','ебат','ебал','пидор','мудак','залуп','шлюх',
 '操你','草你','傻逼','妈的','他妈','屌','鸡巴','婊子','ちんこ','まんこ','ちんぽ','씨발','시발','병신','좆','شرموط','قحبة','كس امك'];
begin
  foreach w in array script_words loop if position(w in raw) > 0 then return true; end if; end loop;
  n := translate(raw, 'çğıöşüâîûäëïñáéíóúàèìòùаеорсухкмтнвіј013457@$€!|', 'cgiosuaiuaeinaeiouaeiouaeopcyxkmthbijoieastaseii');
  letters := regexp_replace(n, '[^a-z]', '', 'g');
  sq := regexp_replace(letters, '(.)\1+', '\1', 'g');
  foreach w in array long_words loop if position(w in letters) > 0 or position(w in sq) > 0 then return true; end if; end loop;
  foreach w in array short_words loop if letters = w or sq = w or n ~ ('(^|[^a-z])' || w || '([^a-z]|$)') then return true; end if; end loop;
  return false;
end $$;

create or replace function public._reserved_name(p_name text) returns boolean
language plpgsql stable security definer set search_path to 'public' as $$
declare l text := public._norm_letters(p_name); sq text;
begin
  if l = '' then return false; end if;
  sq := regexp_replace(l, '(.)\1+', '\1', 'g');
  return exists (select 1 from public.name_blocklist b where
    (b.exact and (l = b.word or sq = regexp_replace(b.word, '(.)\1+', '\1', 'g'))) or
    (not b.exact and (position(b.word in l) > 0 or position(regexp_replace(b.word, '(.)\1+', '\1', 'g') in sq) > 0)));
end $$;

create or replace function public._bad_name(p_name text) returns boolean
language sql stable security definer set search_path to 'public' as $$
  select public._bad_word(p_name) or public._reserved_name(p_name);
$$;

-- Kurallara aykırı isim yerine verilen isim: Oyuncu + 4 rakam (oyuncuya göre sabit)
create or replace function public._tz_name(p_uid uuid) returns text language sql immutable as $$
  select 'Oyuncu' || ((('x' || substr(md5(p_uid::text), 1, 8))::bit(32)::int & 2147483647) % 9000 + 1000)::text;
$$;

create or replace function public._name_locked(p_name text, p_uid uuid) returns boolean
language sql stable security definer set search_path to 'public' as $$
  select exists (select 1 from public.name_locks k where k.user_id = p_uid
    and k.name_key = public._name_key(p_name) and k.name_key <> '');
$$;

-- 3) Kayıt bekçisi: yasaklı ya da kilitli isim sunucuya hiçbir şekilde yazılamaz ----------
create or replace function public.tz_players_name_guard() returns trigger
language plpgsql security definer set search_path to 'public' as $$
declare nn text;
begin
  if coalesce(btrim(new.name), '') = '' then return new; end if;
  if public._bad_name(new.name) or public._name_locked(new.name, new.id) then
    nn := public._tz_name(new.id);
    if public._name_key(new.name) <> '' then
      insert into public.name_locks (user_id, name_key, old_name) values (new.id, public._name_key(new.name), new.name)
      on conflict (user_id, name_key) do nothing;
    end if;
    new.name := nn;
    if new.save is not null and jsonb_typeof(new.save->'me') = 'object' then
      new.save := jsonb_set(new.save, '{me,name}', to_jsonb(nn));
    end if;
    insert into public.name_renames (user_id, new_name, at, acked_at) values (new.id, nn, now(), null)
    on conflict (user_id) do update set new_name = excluded.new_name, at = now(), acked_at = null;
  end if;
  return new;
end $$;
drop trigger if exists tz_players_name_guard on public.players;
create trigger tz_players_name_guard before insert or update of name, save on public.players
  for each row execute function public.tz_players_name_guard();

-- 4) Zorla isim değiştirme (panel) ----------------------------------------------------
create or replace function public._adm_force_rename(p_uid uuid, p_note text) returns text
language plpgsql security definer set search_path to 'public' as $$
declare old text; nn text := public._tz_name(p_uid);
begin
  select name into old from public.players where id = p_uid;
  if old is null then return null; end if;
  if public._name_key(old) <> '' then
    insert into public.name_locks (user_id, name_key, old_name) values (p_uid, public._name_key(old), old)
    on conflict (user_id, name_key) do update set old_name = coalesce(public.name_locks.old_name, excluded.old_name);
  end if;
  update public.players set name = nn,
    save = case when save is not null and jsonb_typeof(save->'me') = 'object' then jsonb_set(save, '{me,name}', to_jsonb(nn)) else save end,
    updated_at = now()
  where id = p_uid;
  insert into public.name_renames (user_id, new_name, at, acked_at) values (p_uid, nn, now(), null)
  on conflict (user_id) do update set new_name = excluded.new_name, at = now(), acked_at = null;
  insert into public.admin_msgs (user_id, kind, body) values (p_uid, 'warn',
    coalesce(nullif(trim(p_note), ''), 'Kullanıcı adın oyun kurallarına uymadığı için değiştirildi. Yeni bir isim seçebilirsin.'));
  return old;
end $$;

create or replace function public.adm_rename(p_key text, p_target text, p_note text default null) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare s text := public._adm(p_key); uid uuid; old text;
begin
  if s <> 'ok' then return jsonb_build_object('ok', false, 'err', s); end if;
  uid := public._adm_uid(p_target);
  if uid is null then return jsonb_build_object('ok', false, 'err', 'Oyuncu bulunamadı: ' || coalesce(p_target, '')); end if;
  if (select name from public.players where id = uid) = public._tz_name(uid) then
    return jsonb_build_object('ok', false, 'err', 'Bu oyuncunun ismi zaten ' || public._tz_name(uid));
  end if;
  old := public._adm_force_rename(uid, p_note);
  insert into public.adm_log (action, target, detail) values ('rename', old, (select name from public.players where id = uid));
  return jsonb_build_object('ok', true, 'msg', format('%s → %s yapıldı, oyuncuya uyarı gitti', old, (select name from public.players where id = uid)));
end $$;

create or replace function public.adm_names(p_key text) returns jsonb
language plpgsql stable security definer set search_path to 'public' as $$
declare s text := public._adm(p_key);
begin
  if s <> 'ok' then return jsonb_build_object('ok', false, 'err', s); end if;
  return jsonb_build_object('ok', true, 'rows', coalesce((select jsonb_agg(jsonb_build_object(
    'word', b.word, 'label', coalesce(b.label, b.word), 'exact', b.exact, 'at', b.added_at)
    order by b.added_at desc, b.word) from public.name_blocklist b), '[]'::jsonb));
end $$;

create or replace function public.adm_name_add(p_key text, p_word text, p_exact boolean default false) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare s text := public._adm(p_key); w text := public._norm_letters(p_word); r record; n int := 0; old text; lst text[] := '{}';
begin
  if s <> 'ok' then return jsonb_build_object('ok', false, 'err', s); end if;
  if length(w) < 3 then return jsonb_build_object('ok', false, 'err', 'En az 3 harf yazın'); end if;
  insert into public.name_blocklist (word, label, exact) values (w, left(trim(p_word), 40), coalesce(p_exact, false))
  on conflict (word) do update set label = excluded.label, exact = excluded.exact;
  insert into public.adm_log (action, target, detail) values ('nameadd', left(trim(p_word), 40), null);
  for r in select p.id from public.players p
           where coalesce(btrim(p.name), '') <> '' and p.name <> public._tz_name(p.id) and public._bad_name(p.name) loop
    old := public._adm_force_rename(r.id, null);
    n := n + 1;
    lst := lst || (old || ' → ' || (select name from public.players where id = r.id));
    insert into public.adm_log (action, target, detail)
      values ('rename', old, (select name from public.players where id = r.id) || ' · "' || left(trim(p_word), 40) || '" yasağı');
  end loop;
  return jsonb_build_object('ok', true, 'msg', format('"%s" yasaklandı%s', trim(p_word),
    case when n > 0 then ' · ismi değişenler: ' || array_to_string(lst, ', ') else ' · şu an bu ismi kullanan yok' end));
end $$;

create or replace function public.adm_name_del(p_key text, p_word text) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare s text := public._adm(p_key); lb text;
begin
  if s <> 'ok' then return jsonb_build_object('ok', false, 'err', s); end if;
  delete from public.name_blocklist where word = public._norm_letters(p_word) returning label into lb;
  if lb is null then return jsonb_build_object('ok', false, 'err', 'Listede yok'); end if;
  insert into public.adm_log (action, target, detail) values ('namedel', lb, null);
  return jsonb_build_object('ok', true, 'msg', format('"%s" listeden çıkarıldı', lb));
end $$;

-- 5) Oyun tarafı --------------------------------------------------------------------
-- İsim kontrolü: 'ok' | 'short' | 'bad' | 'locked'
create or replace function public.check_name(p_name text) returns text
language sql stable security definer set search_path to 'public' as $$
  select case when length(public._name_key(p_name)) < 2 then 'short'
              when public._bad_name(p_name) then 'bad'
              when auth.uid() is not null and public._name_locked(p_name, auth.uid()) then 'locked'
              else 'ok' end;
$$;
grant execute on function public.check_name(text) to anon, authenticated;

create or replace function public.ack_rename() returns void
language sql security definer set search_path to 'public' as $$
  update public.name_renames set acked_at = now() where user_id = auth.uid() and acked_at is null;
$$;
grant execute on function public.ack_rename() to authenticated;

-- my_status: bekleyen zorunlu isim değişikliğini de döndürür (rename)
create or replace function public.my_status() returns jsonb
language plpgsql stable security definer set search_path to 'public' as $$
declare uid uuid := auth.uid(); b public.bans%rowtype;
begin
  if uid is null then return jsonb_build_object('ban', null, 'msgs', '[]'::jsonb, 'gifts', '[]'::jsonb); end if;
  select * into b from public.bans where user_id = uid;
  return jsonb_build_object(
    'ban', case when b.user_id is null then null else jsonb_build_object('reason', b.reason, 'at', b.at) end,
    'msgs', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'kind', m.kind, 'body', m.body, 'at', m.created_at) order by m.created_at)
              from (select * from public.admin_msgs where user_id = uid and seen_at is null order by created_at limit 5) m), '[]'::jsonb),
    'gifts', coalesce((select jsonb_agg(jsonb_build_object('id', g.id) order by g.created_at)
              from (select id, created_at from public.gifts where user_id = uid and claimed_at is null order by created_at limit 20) g), '[]'::jsonb),
    'rename', (select jsonb_build_object('name', r.new_name, 'at', r.at) from public.name_renames r where r.user_id = uid and r.acked_at is null));
end $$;

-- Admin fonksiyonları yalnızca panel anahtarıyla çalışır; doğrudan erişim kapalı
revoke all on function public.adm_rename(text, text, text) from public;
revoke all on function public.adm_names(text) from public;
revoke all on function public.adm_name_add(text, text, boolean) from public;
revoke all on function public.adm_name_del(text, text) from public;
grant execute on function public.adm_rename(text, text, text) to anon, authenticated;
grant execute on function public.adm_names(text) to anon, authenticated;
grant execute on function public.adm_name_add(text, text, boolean) to anon, authenticated;
grant execute on function public.adm_name_del(text, text) to anon, authenticated;
revoke all on function public._adm_force_rename(uuid, text) from public, anon, authenticated;
