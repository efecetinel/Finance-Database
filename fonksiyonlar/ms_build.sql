CREATE OR REPLACE FUNCTION public.ms_build(y0 integer DEFAULT 2003, y1 integer DEFAULT 2025)
 RETURNS void
 LANGUAGE plpgsql
AS $function$
-- Yıllık mid/small listeleri (Efe onayı 2026-11-06, seçenek 1): aday = symbols.extra.aday='midsmall', ms_excl() boş (ADR, varant, unit, SPAC, fon, imtiyazlı dışarıda),
-- yıl sonunda S&P 500 üyesi değil (aynı CIK/ISIN/isimli bir hat S&P üyesiyse de dışarıda: hisse sınıfı, ticker değişikliği kopyası),
-- Aralık ham kapanış >= $5, yıl içinde >= 6 ay nominal hacim. Aynı şirket (CIK, yoksa ISIN) için tek hat: önceki yıl üyesi, sonra en likit.
-- Sıralama 12 ay medyan nominal hacim (piyasa değeri yalnız kontrol için). İlk 1.000 = mid, sonraki 2.000 = small.
-- Her kümeden sektör payları korunarak en likit 500; yapışkan tampon: önceki yıl aynı kümede üye ve küme içi sıra <= 750 ise kalır.
declare y int; d date;
begin
  drop table if exists ms_ok;
  create temp table ms_ok as
    select s.id symbol_id, coalesce(nullif(f.cik,''), nullif(s.extra->>'isin',''), 'id'||s.id) ckey,
           nullif(f.cik,'') cik, nullif(s.extra->>'isin','') isin, lower(s.name) nm
    from symbols s left join fund_snapshot f on f.symbol_id = s.id
    where s.extra->>'aday'='midsmall' and ms_excl(s.id) is null;
  drop table if exists ms_sp;
  create temp table ms_sp as
    select p.date_from, coalesce(p.date_to,'2100-01-01'::date) date_to, nullif(f.cik,'') cik, nullif(s.extra->>'isin','') isin, lower(s.name) nm
    from sp500_periods p join symbols s on s.id = p.symbol_id left join fund_snapshot f on f.symbol_id = p.symbol_id;
  for y in y0..y1 loop
    d := make_date(y,12,31);
    delete from ms_members where year = y;
    with c0 as (
      select m.symbol_id, o.ckey, coalesce(nullif(f.gic_sector,''), nullif(f.sector,''), 'Bilinmiyor') sector,
        (select percentile_cont(0.5) within group (order by n.nv) from monthly_nv n
          where n.symbol_id = m.symbol_id and n.m between make_date(y,1,1) and make_date(y,12,1) and n.nv > 0) nv12,
        (select count(*) from monthly_nv n where n.symbol_id = m.symbol_id and n.m between make_date(y,1,1) and make_date(y,12,1) and n.nv > 0) nm,
        exists (select 1 from ms_members p where p.year = y-1 and p.symbol_id = m.symbol_id) prev
      from monthly_nv m
      join ms_ok o on o.symbol_id = m.symbol_id
      left join fund_snapshot f on f.symbol_id = m.symbol_id
      where m.m = make_date(y,12,1) and m.close >= 5
        and not exists (select 1 from sp500_periods p where p.symbol_id = m.symbol_id and p.date_from <= d and coalesce(p.date_to,'2100-01-01') >= d)
        and not exists (select 1 from ms_sp q where q.date_from <= d and q.date_to >= d and ((o.cik is not null and q.cik = o.cik) or (o.isin is not null and q.isin = o.isin) or (o.nm is not null and q.nm = o.nm)))
    ), c as (
      select * from (select c0.*, row_number() over (partition by ckey order by prev desc, nm desc, nv12 desc nulls last, symbol_id) dk from c0 where nm >= 6) z where dk = 1
    ), r as (
      select c.*, row_number() over (order by nv12 desc, symbol_id) rk from c
    ), k as (
      select r.*, case when rk <= 1000 then 'mid' else 'small' end cl,
             case when rk <= 1000 then rk else rk - 1000 end crk
      from r where rk <= 3000
    ), k2 as (
      select k.*, exists (select 1 from ms_members p where p.year = y-1 and p.symbol_id = k.symbol_id and p.cluster = k.cl) and k.crk <= 750 kept,
             count(*) over (partition by cl) ncl, count(*) over (partition by cl, sector) nsec
      from k
    ), q0 as (
      select cl, sector, nsec, ncl, 500.0 * nsec / ncl raw from (select distinct cl, sector, nsec, ncl from k2) z
    ), q1 as (
      select q0.*, floor(raw)::int fl, row_number() over (partition by cl order by raw - floor(raw) desc, sector) rr,
             500 - sum(floor(raw)::int) over (partition by cl) rem from q0
    ), q as (
      select cl, sector, fl + case when rr <= rem then 1 else 0 end quota from q1
    ), ks as (
      select cl, sector, count(*) filter (where kept) kk from k2 group by cl, sector
    ), nk as (
      select k2.*, row_number() over (partition by k2.cl, k2.sector order by k2.crk) srk,
             greatest(q.quota - coalesce(ks.kk,0), 0) need
      from k2 join q using (cl, sector) left join ks using (cl, sector) where not k2.kept
    ), nk2 as (
      select nk.*, row_number() over (partition by cl order by (srk <= need) desc, crk) pick,
             500 - (select count(*) from k2 x where x.cl = nk.cl and x.kept) fill
      from nk
    )
    insert into ms_members(year, symbol_id, cluster, nv12, sector, kept, crk)
    select y, symbol_id, cl, nv12, sector, true, crk from k2 where kept
    union all
    select y, symbol_id, cl, nv12, sector, false, crk from nk2 where pick <= fill;
  end loop;
end $function$;
