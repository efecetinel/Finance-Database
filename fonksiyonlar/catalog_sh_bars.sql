CREATE OR REPLACE FUNCTION public.catalog_sh_bars(p_perma bigint, p_day date)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
select jsonb_build_object(
 'before', coalesce((select jsonb_agg(to_jsonb(b) order by b.date desc) from (select date, open, high, low, close, closeadj adj_close, volume from sh_sep where permaticker=p_perma and date<p_day order by date desc limit 320) b),'[]'),
 'after', coalesce((select jsonb_agg(to_jsonb(a) order by a.date) from (select date, open, high, low, close, closeadj adj_close, volume from sh_sep where permaticker=p_perma and date>=p_day order by date limit 81) a),'[]')) $function$;
