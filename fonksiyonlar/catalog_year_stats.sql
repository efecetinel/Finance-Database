CREATE OR REPLACE FUNCTION public.catalog_year_stats(p_setup integer, p_f jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
with e as (select year, ret_60 x, ret_60 - bench_60 ex from catalog_events e
  where setup_id=p_setup and ret_60 is not null
    and not exists (select 1 from jsonb_each_text(coalesce(p_f,'{}'::jsonb)) f where e.extra->>f.key is distinct from f.value)),
g as (select year::text grp, 0 o, * from e union all select 'Toplam', 1, * from e),
a as (select grp, o, count(*) n, avg((x>0)::int) win, avg(x) avg, percentile_cont(0.5) within group (order by x) med,
  avg(x) filter (where x>0) avg_win, avg(x) filter (where x<=0) avg_loss,
  sum(x) filter (where x>0)/nullif(abs(sum(x) filter (where x<0)),0) pf, avg(ex) ex
  from g group by grp, o)
select coalesce(jsonb_agg(to_jsonb(a) - 'o' order by o, grp), '[]') from a $function$;
