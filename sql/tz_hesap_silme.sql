-- Hesap silme: analitik ve sıralama kayıtları da silinir; 90 günü geçen şikâyetler temizlenir (22 Aralık 2026, Supabase'de çalıştırıldı)
create or replace function public.delete_my_account() returns void language plpgsql security definer set search_path to '' as $function$
declare u uuid := auth.uid();
begin
  if u is null then raise exception 'not signed in'; end if;
  delete from public.an_days   where did in (select did from public.an_devices where uid = u);
  delete from public.an_events where uid = u;
  delete from public.an_devices where uid = u;
  delete from public.pr_scores where uid = u;
  delete from public.gifts where user_id = u;
  delete from public.bans where user_id = u;
  delete from public.admin_msgs where user_id = u;
  delete from public.name_locks where user_id = u;
  delete from public.name_renames where user_id = u;
  delete from public.reports where created_at < now() - interval '90 days';
  delete from public.players where id = u;
  delete from auth.users where id = u;
end; $function$;
