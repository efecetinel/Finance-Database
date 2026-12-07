CREATE OR REPLACE FUNCTION public.intraday_session_bars15(_from date, _to date)
 RETURNS TABLE(session_date date, session_code text, bars jsonb)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  select sd.session_date, sd.session_code, x.bars from intraday_session_days sd
  cross join lateral (select coalesce(jsonb_agg(jsonb_build_array(extract(epoch from b.ts)::bigint, b.open, b.high, b.low, b.close, b.volume) order by b.ts), '[]'::jsonb) bars
    from intraday_bars_15m b where b.ts >= sd.start_utc and b.ts + interval '15 minutes' <= sd.end_utc) x
  where sd.session_date between _from and _to order by sd.session_date, sd.session_code $function$;
