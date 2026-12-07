CREATE OR REPLACE FUNCTION public.kb_pead_ekle(p_bas date DEFAULT NULL::date, p_esik numeric DEFAULT 6)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
-- ATHunter pead_yenile() kuralının kopyası: US_MICRO evreni, çeyrekte ilk 2.02 8-K, tepki günü t, RVOL = hacim(t) / önceki 20 işlem günü ort. (en az 10 gün) >= p_esik
declare yr int := case when extract(month from current_date) >= 6 then extract(year from current_date)::int else extract(year from current_date)::int - 1 end;
  d_bas date := coalesce(p_bas, current_date - 30); ids bigint[]; n_olay int; n_yeni int; n_bul int; n_tekrar int;
begin
  create temp table _u on commit drop as
  select distinct u.permaticker from us_univ u join sirket_bilgi sb on sb.pazar = 'US' and sb.permaticker = u.permaticker
  where u.year = yr and u.cikis is null and u.tier = 'micro' and sb.code is not null;
  select array_agg(permaticker) into ids from _u;
  if ids is null then raise exception 'kb_pead_ekle: US_MICRO evreni boş'; end if;

  create temp table _px on commit drop as
  select permaticker, date, volume from sh_sep where permaticker = any(ids) and date >= d_bas - 45 and closeadj > 0;
  create index on _px (permaticker, date);
  create temp table _gun on commit drop as select date, row_number() over (order by date) rn from (select distinct date from _px) x;

  create temp table _ev on commit drop as
  select distinct on (k.permaticker, date_trunc('quarter', k.kabul at time zone 'America/New_York'))
    k.permaticker, k.cik, k.acc, (k.kabul at time zone 'America/New_York') kabul_ny
  from kazanc_8k k join _u u on u.permaticker = k.permaticker
  where (k.kabul at time zone 'America/New_York') >= date_trunc('quarter', d_bas::timestamp) and k.maddeler like '%2.02%'
  order by k.permaticker, date_trunc('quarter', k.kabul at time zone 'America/New_York'), k.kabul;

  create temp table _y on commit drop as
  select e.permaticker, e.cik, e.acc, e.kabul_ny, g.date t, p0.volume / nullif(v.v20, 0) rvol
  from _ev e
  join lateral (select date, rn from _gun where date >= case when e.kabul_ny::time >= time '16:00' then e.kabul_ny::date + 1 else e.kabul_ny::date end order by date limit 1) g on true
  join _px p0 on p0.permaticker = e.permaticker and p0.date = g.date
  join lateral (select avg(x.volume) v20, count(*) n from _px x join _gun gx on gx.date = x.date where x.permaticker = e.permaticker and gx.rn between g.rn - 20 and g.rn - 1) v on true
  where v.n >= 10 and g.date >= d_bas;
  select count(*) into n_olay from _y where rvol >= p_esik;

  insert into kazanc_bulten_istek(permaticker, d0d, cik, et, accession, asama, adim, url, durum, deneme)
  select y.permaticker, y.t, y.cik, y.kabul_ny, y.acc, 3, 'index',
         'https://www.sec.gov/Archives/edgar/data/'||y.cik||'/'||replace(y.acc,'-','')||'/'||y.acc||'-index.htm', 'bekliyor', 0
  from _y y where y.rvol >= p_esik
    and not exists (select 1 from kazanc_bulten b where b.accession = y.acc)
  on conflict (permaticker, d0d) do nothing;
  get diagnostics n_yeni = row_count;

  -- yeniden deneme: hatalı istekler olaydan sonraki 6 gün boyunca her gece baştan; sonra 'bulunamadi'
  update kazanc_bulten_istek set durum = 'bekliyor', deneme = 0, req = null, hata = null
  where asama = 3 and durum = 'hata' and current_date - d0d <= 6;
  get diagnostics n_tekrar = row_count;
  with b as (update kazanc_bulten_istek q set adim = 'bitti', durum = 'bulunamadi'
             where q.asama = 3 and q.durum = 'hata' and current_date - q.d0d > 6 returning q.*)
  insert into kazanc_bulten(accession, cik, permaticker, d0d, durum, indirildi)
  select accession, cik, permaticker, d0d, 'bulunamadi', now() from b
  on conflict (accession) do update set durum = 'bulunamadi', indirildi = now() where kazanc_bulten.durum <> 'tamam';
  get diagnostics n_bul = row_count;

  if n_yeni > 0 or n_bul > 0 then
    insert into veri_log(at, kapsam, code, sorun, kanit, islem, gerekce, durum)
    values (now(), 'kazanc_bulten', 'gece', 'PEAD olayları için bülten kuyruğu',
            jsonb_build_object('olay', n_olay, 'kuyruga', n_yeni, 'tekrar', n_tekrar, 'bulunamadi', n_bul, 'bas', d_bas),
            'kazanc_bulten_istek asama 3', 'gece işi', 'tamam');
  end if;
  return jsonb_build_object('olay', n_olay, 'kuyruga', n_yeni, 'tekrar', n_tekrar, 'bulunamadi', n_bul);
end $function$;
