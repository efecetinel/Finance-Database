CREATE OR REPLACE FUNCTION public.ms_review_events(p_tier text)
 RETURNS TABLE(symbol_id bigint, code text, start date, end_d date, year integer, mcap numeric, adv numeric, yr_ret double precision, suspect text, exited boolean)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select r.symbol_id, y.code, r.start_d, r.end_d, r.year, r.mcap, r.adv, r.yr_ret, r.suspect, u.cikis is not null
  from ms_review r join symbols y on y.id=r.symbol_id left join universe_ms2 u on u.year=r.year and u.symbol_id=r.symbol_id
  where r.tier = p_tier order by r.suspect nulls last, r.year
$function$;
