CREATE OR REPLACE FUNCTION public.enqueue_missing_fund()
 RETURNS integer
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  with x as (
    insert into jobs(kind, params, status)
    select 'fundamentals', jsonb_build_object('symbol_id', s.id), 'bekliyor'
    from symbols s
    left join (select distinct (params->>'symbol_id')::bigint sid from jobs where kind='fundamentals') j on j.sid = s.id
    where s.type = 'hisse' and s.exchange in ('US','IS') and s.first_date is not null
      and not coalesce((s.extra->>'illiquid')::boolean, false) and j.sid is null
    returning 1)
  select count(*)::int from x;
$function$;
