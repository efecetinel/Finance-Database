CREATE OR REPLACE FUNCTION public.intraday_session_bars1(_from date, _to date)
 RETURNS TABLE(session_date date, session_code text, bars jsonb)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  select sd.session_date, sd.session_code, x.bars from intraday_session_days sd
  cross join lateral (select coalesce(jsonb_agg(jsonb_build_array(extract(epoch from b.ts)::bigint, intraday_px(b.high), intraday_px(b.low), intraday_px(b.close)) order by b.ts), '[]'::jsonb) bars
    from minute_bars b where b.symbol_id = 1335 and b.ts >= sd.start_utc and b.ts < sd.end_utc and intraday_fx_open(b.ts)) x
  where sd.session_date between _from and _to order by sd.session_date, sd.session_code $function$;
