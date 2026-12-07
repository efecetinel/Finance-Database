CREATE OR REPLACE FUNCTION public.intraday_build_bars(_from timestamp with time zone, _to timestamp with time zone)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare lim timestamptz; n1 int; n2 int;
begin
  select max(ts) + interval '1 minute' into lim from minute_bars where symbol_id = 1335;
  if lim is null then return 0; end if;
  insert into intraday_bars_15m (ts, open, high, low, close, volume)
  select b, (array_agg(open order by ts))[1], max(high), min(low), (array_agg(close order by ts desc))[1], sum(volume)
  from (select date_bin('15 minutes', ts, '2000-01-01 00:00+00') b, ts, intraday_px(open) open, intraday_px(high) high, intraday_px(low) low, intraday_px(close) close, volume
        from minute_bars where symbol_id = 1335 and ts >= _from and ts < _to and intraday_fx_open(ts)) x
  group by b having b + interval '15 minutes' <= lim
  on conflict (ts) do update set open=excluded.open, high=excluded.high, low=excluded.low, close=excluded.close, volume=excluded.volume;
  get diagnostics n1 = row_count;
  insert into intraday_bars_4h (ts, open, high, low, close, volume)
  select b, (array_agg(open order by ts))[1], max(high), min(low), (array_agg(close order by ts desc))[1], sum(volume)
  from (select date_bin('4 hours', ts, '2000-01-01 00:00+00') b, ts, intraday_px(open) open, intraday_px(high) high, intraday_px(low) low, intraday_px(close) close, volume
        from minute_bars where symbol_id = 1335 and ts >= _from and ts < _to and intraday_fx_open(ts)) x
  group by b having b + interval '4 hours' <= lim
  on conflict (ts) do update set open=excluded.open, high=excluded.high, low=excluded.low, close=excluded.close, volume=excluded.volume;
  get diagnostics n2 = row_count;
  return n1 + n2;
end $function$;
