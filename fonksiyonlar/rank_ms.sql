CREATE OR REPLACE FUNCTION public.rank_ms(p_year integer)
 RETURNS integer
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
declare rd date; n int;
begin
  -- Mid/small/micro yıllık sıralama (Efe onayı 2026-11-12): mayıs son işlem günü, 1 Temmuz–30 Haziran geçerli
  select max(date) into rd from daily_bars where symbol_id=50666 and date < make_date(p_year,6,1);
  delete from universe_ms where year=p_year;
  with cand as (
    select y.id, lpad(coalesce(c.cik, (select s.cik from sec_sic s where y.code = any(s.tickers) limit 1))::text,10,'0') cik
    from symbols y left join cik_lu c on c.symbol_id=y.id
    where ((y.extra->>'evren')::boolean or y.id in (select symbol_id from sp500_periods))
      and not exists (select 1 from sp500_periods p where p.symbol_id=y.id and rd >= p.date_from and rd <= coalesce(p.date_to,'9999-12-31'))),
  px as (select c.id, c.cik, b.close,
     (select avg(b2.close*b2.volume) from (select close, volume from daily_bars x where x.symbol_id=c.id and x.date<=rd order by x.date desc limit 20) b2) adv
    from cand c join daily_bars b on b.symbol_id=c.id and b.date=rd),
  sh as (select px.*, coalesce(
     (select s.shares from (select shares, filed, d from sec_cc_shares where cik=px.cik union all select shares, filed, d from sec_wa_shares where cik=px.cik) s
       where s.filed<=rd and s.d>=rd-400 order by s.filed desc, s.d desc limit 1),
     (select h.shares from shares_history h where h.symbol_id=px.id and h.date<=rd and h.date>=rd-400 order by h.date desc limit 1)) shares
    from px),
  m as (select *, close*shares mcap from sh where shares>0),
  ms as (select *, row_number() over (order by mcap desc) rk from m where close>5 and adv>=2e6)
  insert into universe_ms(year, rank_date, symbol_id, close, shares, mcap, adv, tier, rk)
  select p_year, rd, m.id, m.close, m.shares, m.mcap, m.adv,
    case when ms.rk<=800 then 'mid' when ms.rk<=2800 then 'small' when m.adv>=5e5 then 'micro' end, ms.rk
  from m left join ms on ms.id=m.id
  where ms.rk is not null or m.adv>=5e5;
  get diagnostics n=row_count; return n;
end $function$;
