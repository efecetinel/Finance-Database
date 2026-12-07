CREATE OR REPLACE FUNCTION public.us_univ_build(p_year integer)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
-- 19 Kasım 2026: Sharadar ile ABD evreni. Kurallar eski rank_ms2 ile aynı (Efe: "şu an kullandığımız neyse aynısı"):
-- rd = mayıs son işlem günü; 1 Temmuz–30 Haziran geçerli. S&P 500 = gerçek üyelik (tier 'sp500').
-- Mid/small/micro: o gün S&P 500 üyesi olmayan, Domestic Common Stock (+Primary/Secondary) hisseler; SPAC (SIC 6770), fon/BDC (6726), emtia/ABS (6221, 6189), LP/MLP hariç.
-- Aynı şirketten (CIK) tek hisse: en yüksek nominal hacim. Mid 800 + small 2000: ham fiyat > $5, 20 gün ort. nominal hacim ≥ 1M$. Micro: sonraki 2000, nominal hacim ≥ 250 bin $, piyasa değeri < 300M$.
-- Çıkış: yıl içinde ham kapanışın ilk $0,10 altına düştüğü gün ya da son fiyat günü.
declare rd date; n int;
begin
  select max(date) into rd from sh_mcap where extract(year from date)=p_year;
  if rd is null then return 0; end if;
  delete from us_univ where year=p_year;
  with sp as (select permaticker from sh_sp_members(rd)),
  cand as (select t.permaticker, t.ticker, coalesce(t.cik, -t.permaticker) cik from sh_tickers2 t
     where t.category in ('Domestic Common Stock','Domestic Common Stock Primary Class','Domestic Common Stock Secondary Class')
       and coalesce(t.siccode,'') not in ('6770','6726','6221','6189')
       and t.name !~* '(\mL\.?P\.?$|\mLP\M|limited partnership)'),
  px as (select c.*, s.closeunadj close, m.mcap,
          (select avg(q.close*q.volume) from (select z.close, z.volume from sh_sep z where z.permaticker=c.permaticker and z.date<=rd and z.date>rd-40 order by z.date desc limit 20) q) adv
        from cand c join sh_sep s on s.permaticker=c.permaticker and s.date=rd
        join sh_mcap m on m.permaticker=c.permaticker and m.date=rd
        where m.mcap > 0 and s.closeunadj > 0),
  sps as (insert into us_univ(year, rank_date, permaticker, ticker, cik, close, mcap, adv, tier, rk)
          select p_year, rd, px.permaticker, px.ticker, px.cik, px.close, px.mcap, px.adv, 'sp500', null from px where px.permaticker in (select permaticker from sp) returning 1),
  nonsp as (select * from px where permaticker not in (select permaticker from sp) and cik not in (select cik from px where permaticker in (select permaticker from sp))),
  one as (select distinct on (cik) * from nonsp order by cik, adv desc nulls last),
  ms as (select permaticker, row_number() over (order by mcap desc) rk from one where close>5 and adv>=1e6),
  top as (select permaticker, rk from ms where rk<=2800),
  mi as (select permaticker, (select count(*) from top) + row_number() over (order by mcap desc) rk from one where adv>=2.5e5 and mcap<3e8 and permaticker not in (select permaticker from top))
  insert into us_univ(year, rank_date, permaticker, ticker, cik, close, mcap, adv, tier, rk)
  select p_year, rd, one.permaticker, one.ticker, one.cik, one.close, one.mcap, one.adv,
    case when t.rk<=800 then 'mid' when t.rk is not null then 'small' else 'micro' end, coalesce(t.rk, mi.rk)
  from one left join top t on t.permaticker=one.permaticker left join mi on mi.permaticker=one.permaticker
  where t.permaticker is not null or mi.rk <= (select count(*) from top) + 2000;
  -- çıkış günü
  update us_univ u set cikis = least(
     (select min(z.date) from sh_sep z where z.permaticker=u.permaticker and z.date > rd and z.date <= make_date(p_year+1,6,30) and z.closeunadj < 0.10),
     (select max(z.date) from sh_sep z where z.permaticker=u.permaticker and z.date <= make_date(p_year+1,6,30)) )
   where u.year=p_year;
  update us_univ set cikis=null where year=p_year and cikis >= make_date(p_year+1,6,30) - 7 and cikis is not null and cikis = (select max(z.date) from sh_sep z where z.permaticker=us_univ.permaticker and z.date <= make_date(p_year+1,6,30)) and cikis >= make_date(p_year+1,6,23);
  select count(*) into n from us_univ where year=p_year;
  return n;
end $function$;
