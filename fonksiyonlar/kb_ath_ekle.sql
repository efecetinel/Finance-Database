CREATE OR REPLACE FUNCTION public.kb_ath_ekle(p_gun integer DEFAULT 14)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
-- ATH + bilanço: small/mid/S&P 500 (us_univ güncel yıl), 8-K (not /A) madde 2.02, bilanço günü t (NY 16:00+ → ertesi işlem günü),
-- t..t+3 işlem gününde ATH kırılımı: close > önceki tüm kapanışların en yükseği, önceki zirve >= 63 işlem günü önce, >= 252 gün geçmiş.
declare yr int := case when extract(month from current_date) >= 6 then extract(year from current_date)::int else extract(year from current_date)::int - 1 end;
  n_olay int; n_yeni int; n_bul int; n_tekrar int;
begin
  create temp table _ev on commit drop as
  select distinct k.permaticker, k.cik, k.acc, (k.kabul at time zone 'America/New_York') kabul_ny
  from kazanc_8k k
  where k.form = '8-K' and k.maddeler like '%2.02%' and k.kabul >= now() - make_interval(days => p_gun)
    and exists (select 1 from us_univ u where u.permaticker = k.permaticker and u.year = yr and u.cikis is null and u.tier in ('small','mid','sp500'));

  create temp table _t on commit drop as
  select e.*, t.date t
  from _ev e
  join lateral (select s.date from sh_sep s where s.permaticker = e.permaticker and s.close > 0
                and s.date >= case when e.kabul_ny::time >= time '16:00' then e.kabul_ny::date + 1 else e.kabul_ny::date end
                order by s.date limit 1) t on true;
  -- t öncesi zirve (m), zirve günü (zd) ve geçmiş gün sayısı (n)
  create temp table _m on commit drop as
  select t.*, m.m, m.n, (select s.date from sh_sep s where s.permaticker = t.permaticker and s.date < t.t and s.close = m.m order by s.date desc limit 1) zd
  from _t t join lateral (select max(s.close) m, count(*) n from sh_sep s where s.permaticker = t.permaticker and s.date < t.t and s.close > 0) m on true;
  -- t..t+3 arasında zirveyi ilk geçen gün
  create temp table _y on commit drop as
  select m.permaticker, m.cik, m.acc, m.kabul_ny, m.t, b.date kirilim
  from _m m
  join lateral (select c.date, c.close from (select s.date, s.close from sh_sep s where s.permaticker = m.permaticker and s.date >= m.t and s.close > 0 order by s.date limit 4) c
                where c.close > m.m order by c.date limit 1) b on true
  where m.m is not null
    and m.n + (select count(*) from sh_sep s where s.permaticker = m.permaticker and s.date >= m.t and s.date < b.date and s.close > 0) >= 252
    and (select count(*) from sh_sep s where s.permaticker = m.permaticker and s.date > m.zd and s.date <= b.date and s.close > 0) >= 63;
  select count(*) into n_olay from _y;

  insert into kazanc_bulten_istek(permaticker, d0d, cik, et, accession, asama, adim, url, durum, deneme)
  select y.permaticker, y.t, y.cik, y.kabul_ny, y.acc, 6, 'index',
         'https://www.sec.gov/Archives/edgar/data/'||y.cik||'/'||replace(y.acc,'-','')||'/'||y.acc||'-index.htm', 'bekliyor', 0
  from _y y where not exists (select 1 from kazanc_bulten b where b.accession = y.acc)
  on conflict (permaticker, d0d) do nothing;
  get diagnostics n_yeni = row_count;

  update kazanc_bulten_istek set durum = 'bekliyor', deneme = 0, req = null, hata = null
  where asama = 6 and durum = 'hata' and current_date - d0d <= 6;
  get diagnostics n_tekrar = row_count;
  with b as (update kazanc_bulten_istek q set adim = 'bitti', durum = 'bulunamadi'
             where q.asama = 6 and q.durum = 'hata' and current_date - q.d0d > 6 returning q.*)
  insert into kazanc_bulten(accession, cik, permaticker, d0d, durum, indirildi)
  select accession, cik, permaticker, d0d, 'bulunamadi', now() from b
  on conflict (accession) do update set durum = 'bulunamadi', indirildi = now() where kazanc_bulten.durum <> 'tamam';
  get diagnostics n_bul = row_count;

  if n_yeni > 0 or n_bul > 0 then
    insert into veri_log(at, kapsam, code, sorun, kanit, islem, gerekce, durum)
    values (now(), 'kazanc_bulten', 'ath_gece', 'ATH + bilanço olayları için bülten kuyruğu',
            jsonb_build_object('olay', n_olay, 'kuyruga', n_yeni, 'tekrar', n_tekrar, 'bulunamadi', n_bul), 'kazanc_bulten_istek asama 6', 'gece işi', 'tamam');
  end if;
  return jsonb_build_object('olay', n_olay, 'kuyruga', n_yeni, 'tekrar', n_tekrar, 'bulunamadi', n_bul);
end $function$;
