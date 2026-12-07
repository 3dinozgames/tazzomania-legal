-- Tazzomania · Yasaklı isimler 3: yanlış eşleşme düzeltmeleri (Spin Gladiators ile aynı)
-- Tekrar çalıştırılabilir. tz_isimler_2.sql'den sonra çalıştırılır.
-- 1) 3 harf ve altındaki tam eşleşmeli kelimelerde harf tekrarı birleştirilmez (XIII, SSG, as12311 gibi isimler takılmaz)
-- 2) "Babaca" sadece tam eşleşmede yasak ("Babacan" serbest)
create or replace function public._reserved_name(p_name text) returns boolean
language plpgsql stable security definer set search_path to 'public' as $$
declare raw text := lower(coalesce(p_name, '')); l text := public._norm_letters(p_name);
  sq text := regexp_replace(public._norm_letters(p_name), '(.)\1+', '\1', 'g');
  l2 text := public._norm_letters(regexp_replace(btrim(coalesce(p_name, '')), '[\s._\-]*[0-9]+$', ''));
begin
  if btrim(raw) = '' then return false; end if;
  return exists (select 1 from public.name_blocklist b where
    (b.word ~ '^[a-z]+$' and l <> '' and (
      (b.exact and (l = b.word or l2 = b.word or (length(b.word) > 3 and (
          sq = regexp_replace(b.word, '(.)\1+', '\1', 'g')
          or regexp_replace(l2, '(.)\1+', '\1', 'g') = regexp_replace(b.word, '(.)\1+', '\1', 'g')))))
      or (not b.exact and (position(b.word in l) > 0 or position(regexp_replace(b.word, '(.)\1+', '\1', 'g') in sq) > 0))))
    or (b.word !~ '^[a-z]+$' and position(b.word in raw) > 0));
end $$;

update public.name_blocklist set exact = true where word = 'babaca';

-- Kontrol: hepsi false olmalı, son ikisi true
select public._bad_name('XIII') xiii, public._bad_name('SSG') ssg, public._bad_name('as12311') as_num,
       public._bad_name('Babacan') babacan, public._bad_name('G0D') god, public._bad_name('Satan99') satan;
