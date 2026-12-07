CREATE OR REPLACE FUNCTION public.intraday_build_session_days(_from date, _to date)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare lim timestamptz; n int;
begin
  select max(ts) + interval '1 minute' into lim from minute_bars where symbol_id = 1335;
  if lim is null then return 0; end if;
  insert into intraday_session_days (session_date, session_code, start_utc, end_utc, open, high, low, close, volume, bar_count, expected_bars)
  select w.d, w.code, w.s, w.e, x.o, x.h, x.l, x.c, x.v, x.n, (extract(epoch from w.e - w.s) / 60)::int
  from (select d::date d, s.code,
          ((d::date + s.start_local)::timestamp at time zone s.start_tz) s,
          ((d::date + s.end_local)::timestamp at time zone s.end_tz) e
        from generate_series(_from, _to, interval '1 day') d cross join intraday_sessions s
        where extract(isodow from d) between 1 and 5) w
  cross join lateral (
    select intraday_px((array_agg(b.open order by b.ts))[1]) o, intraday_px(max(b.high)) h, intraday_px(min(b.low)) l,
      intraday_px((array_agg(b.close order by b.ts desc))[1]) c, sum(b.volume) v, count(*)::int n
    from minute_bars b where b.symbol_id = 1335 and b.ts >= w.s and b.ts < w.e and intraday_fx_open(b.ts)) x
  where w.e <= lim and x.n > 0
  on conflict (session_date, session_code) do update set start_utc=excluded.start_utc, end_utc=excluded.end_utc,
    open=excluded.open, high=excluded.high, low=excluded.low, close=excluded.close, volume=excluded.volume,
    bar_count=excluded.bar_count, expected_bars=excluded.expected_bars;
  get diagnostics n = row_count;
  return n;
end $function$;
