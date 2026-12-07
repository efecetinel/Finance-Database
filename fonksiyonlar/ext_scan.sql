CREATE OR REPLACE FUNCTION public.ext_scan(p_year integer)
 RETURNS integer
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
declare n int; nd date;
begin
  select min(rank_date) into nd from universe_ms2 where year = p_year + 1;
  delete from ext_ret e using universe_ms2 u where u.year=p_year and e.symbol_id=u.symbol_id and e.date > u.rank_date and e.date <= coalesce(nd, u.rank_date + 400);
  insert into ext_ret
  select x.symbol_id, x.date, x.tier, x.r, x.r_next, x.close, x.pc, x.vr,
    case when x.r_next is not null and abs(ln((1+x.r)*(1+x.r_next))) < 0.15 then 'iğne' else 'kalıcı' end
  from (
    select b.symbol_id, b.date, u.tier, b.close,
      lag(b.close) over w pc,
      b.adj_close / nullif(lag(b.adj_close) over w,0) - 1 r,
      lead(b.adj_close) over w / nullif(b.adj_close,0) - 1 r_next,
      b.volume::float8 / nullif(avg(b.volume) over (partition by b.symbol_id order by b.date rows between 21 preceding and 1 preceding),0) vr
    from universe_ms2 u join daily_bars b on b.symbol_id=u.symbol_id and b.date > u.rank_date - 40 and b.date <= least(coalesce(nd, u.rank_date+400), coalesce(u.cikis, '9999-12-31'))
    where u.year = p_year
    window w as (partition by b.symbol_id order by b.date)) x
  join universe_ms2 u2 on u2.year=p_year and u2.symbol_id=x.symbol_id and x.date > u2.rank_date
  where x.r > 1 or x.r < -0.5
  on conflict do nothing;
  get diagnostics n = row_count; return n;
end $function$;
