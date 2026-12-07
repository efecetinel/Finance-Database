CREATE OR REPLACE FUNCTION public.catalog_fill_swing(p_setup integer, p_from date, p_to date)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare f jsonb; bid bigint; n int;
begin
 select src_filter into f from catalog_setups where id=p_setup;
 select id into bid from symbols where (f->>'exchange'='US' and code='SPY' and exchange='US') or (f->>'exchange'='IS' and code='XU100' and exchange='INDX') limit 1;
 insert into catalog_events(setup_id, src_table, src_id, symbol_id, code, exchange, event_time, trigger_time, entry, stop, ret_5, ret_20, ret_60, bench_20, bench_60, range60, score_20, score_60, win, year, extra)
 select p_setup, 'swing_events', e.id, e.symbol_id, e.code, e.exchange, e.event_date::timestamptz, coalesce(e.trigger_date,e.event_date)::timestamptz,
   en.close, nullif(e.params->>'stop_price','')::float8,
   f5.a/en.adj-1, f20.a/en.adj-1, f60.a/en.adj-1,
   catalog_bench_px(bid,f20.d)/catalog_bench_px(bid,en.d)-1, catalog_bench_px(bid,f60.d)/catalog_bench_px(bid,en.d)-1,
   rg.r, null, null, null, extract(year from e.event_date)::int, e.params
 from swing_events e
 cross join lateral (select date d, adj_close adj, close from daily_bars b where b.symbol_id=e.symbol_id and b.date>=coalesce(e.trigger_date,e.event_date) order by date limit 1) en
 left join lateral (select date d, adj_close a from daily_bars b where b.symbol_id=e.symbol_id and b.date>en.d order by date offset 4 limit 1) f5 on true
 left join lateral (select date d, adj_close a from daily_bars b where b.symbol_id=e.symbol_id and b.date>en.d order by date offset 19 limit 1) f20 on true
 left join lateral (select date d, adj_close a from daily_bars b where b.symbol_id=e.symbol_id and b.date>en.d order by date offset 59 limit 1) f60 on true
 left join lateral (select avg((high-low)/nullif(close,0)) r from (select high, low, close from daily_bars b where b.symbol_id=e.symbol_id and b.date<e.event_date order by date desc limit 60) z) rg on true
 where e.setup=f->>'setup' and e.exchange=f->>'exchange' and e.event_date between p_from and p_to
 on conflict (setup_id, src_id) do nothing;
 get diagnostics n = row_count; return n;
end $function$;
