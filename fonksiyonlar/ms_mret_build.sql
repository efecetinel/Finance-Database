CREATE OR REPLACE FUNCTION public.ms_mret_build()
 RETURNS void
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
begin
  drop table if exists ms_mret;
  create table ms_mret as
  with u as (select year, tier, symbol_id, make_date(year,7,1) d0, least(make_date(year+1,6,30), coalesce(cikis, '2999-12-31')) d1 from universe_ms2),
  me as (select u.year, u.tier, u.symbol_id, date_trunc('month', b.date)::date m,
            (array_agg(b.close*coalesce(b.adj_factor,1) order by b.date desc))[1] p, max(b.date) last_d
         from u join daily_bars b on b.symbol_id=u.symbol_id and b.date between u.d0 - 40 and u.d1
         group by 1,2,3,4)
  select year, tier, symbol_id, m, p, last_d, p/nullif(lag(p) over (partition by year, symbol_id order by m),0) - 1 r from me;
end $function$;
