CREATE OR REPLACE FUNCTION public.intraday_session_slices(_from date, _to date, _period integer, _ib integer)
 RETURNS TABLE(session_date date, session_code text, slices jsonb, ib_high numeric, ib_low numeric)
 LANGUAGE sql
 STABLE
 SET search_path TO 'public'
AS $function$
  select sd.session_date, sd.session_code,
    (select jsonb_agg(jsonb_build_array(h, l) order by k) from (
       select floor(extract(epoch from b.ts - sd.start_utc) / (60 * _period))::int k, intraday_px(max(b.high)) h, intraday_px(min(b.low)) l
       from minute_bars b where b.symbol_id = 1335 and b.ts >= sd.start_utc and b.ts < sd.end_utc and intraday_fx_open(b.ts) group by 1) s),
    (select intraday_px(max(b.high)) from minute_bars b where b.symbol_id = 1335 and b.ts >= sd.start_utc and b.ts < least(sd.end_utc, sd.start_utc + make_interval(mins => _ib)) and intraday_fx_open(b.ts)),
    (select intraday_px(min(b.low)) from minute_bars b where b.symbol_id = 1335 and b.ts >= sd.start_utc and b.ts < least(sd.end_utc, sd.start_utc + make_interval(mins => _ib)) and intraday_fx_open(b.ts))
  from intraday_session_days sd where sd.session_date between _from and _to order by sd.session_date, sd.session_code $function$;
