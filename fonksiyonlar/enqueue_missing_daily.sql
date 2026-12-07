CREATE OR REPLACE FUNCTION public.enqueue_missing_daily(p_exchange text)
 RETURNS integer
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  with x as (
    insert into jobs(kind, params, status)
    select 'daily_bars', jsonb_build_object('symbol_id', s.id), 'bekliyor'
    from symbols s
    left join (select distinct (params->>'symbol_id')::bigint sid from jobs where kind='daily_bars') j on j.sid = s.id
    where s.exchange = p_exchange and s.first_date is null and j.sid is null
    returning 1)
  select count(*)::int from x;
$function$;
