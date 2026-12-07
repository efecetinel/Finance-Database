CREATE OR REPLACE FUNCTION public.rv_scan2(p_year integer)
 RETURNS void
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
declare nd date;
begin
  select min(rank_date) into nd from universe_ms2 where year = p_year + 1;
  create temp table _b on commit drop as
    select b.symbol_id, b.date, u.tier, u.rank_date, b.close,
      b.adj_close / nullif(lag(b.adj_close) over w,0) - 1 r,
      b.volume*coalesce(b.vol_factor,1) v,
      b.volume*coalesce(b.vol_factor,1) / nullif(avg(b.volume*coalesce(b.vol_factor,1)) over (partition by b.symbol_id order by b.date rows between 20 preceding and 1 preceding),0) vr
    from universe_ms2 u join daily_bars b on b.symbol_id=u.symbol_id and b.date > u.rank_date - 40 and b.date <= least(coalesce(nd, u.rank_date+400), coalesce(u.cikis, '9999-12-31'))
    where u.year = p_year
    window w as (partition by b.symbol_id order by b.date);
  insert into rv_spk2 select symbol_id, date, tier, p_year, r, vr, v, close from _b where date > rank_date and vr > 50 and abs(r) < 0.05 on conflict do nothing;
  insert into rv_zero2 select p_year, symbol_id, min(tier), count(*), count(*) filter (where v=0 or v is null), count(*) filter (where (v=0 or v is null) and abs(r) > 0.001)
    from _b where date > rank_date group by symbol_id on conflict do nothing;
end $function$;
