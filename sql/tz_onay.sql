-- Tazzomania: onay ekranı kayıtları (KVKK / reklam ölçümü rızası) — 22 Aralık 2026
-- Her onay ve her tercih değişikliği ayrı satır olarak saklanır (geçmiş korunur).
create table if not exists public.consent_log (
  id            bigint generated always as identity primary key,
  user_id       uuid not null references auth.users(id) on delete cascade,
  did           text,
  player_name   text,
  text_version  int  not null,
  ads           boolean not null,
  mode          text,
  app_ver       text,
  lang          text,
  platform      text,
  client_at     timestamptz,
  accepted_at   timestamptz not null default now()
);
create index if not exists consent_log_user_idx on public.consent_log(user_id, accepted_at desc);
alter table public.consent_log enable row level security;
-- Politika yok: oyuncular tabloyu okuyamaz/yazamaz; yalnızca aşağıdaki fonksiyon yazar.

create or replace function public.log_consent(
  p_did text, p_v int, p_ads boolean, p_mode text, p_ver text, p_lang text, p_pf text, p_name text, p_at bigint)
returns void language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'not authenticated'; end if;
  insert into public.consent_log(user_id, did, player_name, text_version, ads, mode, app_ver, lang, platform, client_at)
  values (auth.uid(), left(p_did,40), left(p_name,24), p_v, coalesce(p_ads,false), left(p_mode,8), left(p_ver,12), left(p_lang,5), left(p_pf,8),
          case when p_at is null then null else to_timestamp(p_at/1000.0) end);
end $$;
revoke all on function public.log_consent(text,int,boolean,text,text,text,text,text,bigint) from public, anon;
grant execute on function public.log_consent(text,int,boolean,text,text,text,text,text,bigint) to authenticated;
