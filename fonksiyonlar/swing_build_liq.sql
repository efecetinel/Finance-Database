CREATE OR REPLACE FUNCTION public.swing_build_liq(p_year integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
 SET statement_timeout TO '1800s'
AS $function$
declare n int;
begin
  delete from swing_liq where year = p_year;
  insert into swing_liq(symbol_id, year, exchange, median_turnover, return_pct, turnover_rank)
  select q.symbol_id, p_year, q.exchange, q.mt, q.ret,
         percent_rank() over (partition by q.exchange order by q.mt asc nulls first)
  from (select d.symbol_id, s.exchange,
          percentile_cont(0.5) within group (order by d.close * d.volume) mt,
          ((array_agg(d.adj_close order by d.date desc))[1] / nullif((array_agg(d.adj_close order by d.date))[1], 0) - 1) * 100 ret
        from daily_bars d join symbols s on s.id = d.symbol_id
        where s.exchange in ('US','IS') and s.type = 'hisse' and d.date between make_date(p_year,1,1) and make_date(p_year,12,31)
        group by 1, 2) q
  where q.ret is not null;
  get diagnostics n = row_count;
  return jsonb_build_object('year', p_year, 'rows', n);
end $function$;
