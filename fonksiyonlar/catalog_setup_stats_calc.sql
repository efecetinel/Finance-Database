CREATE OR REPLACE FUNCTION public.catalog_setup_stats_calc(p_setup integer)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
AS $function$
with e as (select *, ret_pct x from catalog_events where setup_id=p_setup and ret_pct is not null),
agg as (select k, grp, count(*) n, avg((x>0)::int) win, percentile_cont(0.5) within group (order by x) med,
   avg(x) filter (where x>0) avg_win, avg(x) filter (where x<=0) avg_loss,
   sum(x) filter (where x>0) / nullif(abs(sum(x) filter (where x<0)),0) profit_factor, avg(x) expectancy
 from (select 'genel' k, 'Tümü' grp, * from e union all select 'yil', year::text, * from e union all select 'buyukluk', coalesce(size_bucket,'Bilinmiyor'), * from e union all select 'yon', side, * from e) z group by k, grp)
select jsonb_build_object('genel', (select jsonb_agg(to_jsonb(a)) from agg a where k='genel'),
 'yil', (select jsonb_agg(to_jsonb(a) order by grp) from agg a where k='yil'),
 'buyukluk', (select jsonb_agg(to_jsonb(a) order by grp) from agg a where k='buyukluk'),
 'yon', (select jsonb_agg(to_jsonb(a) order by grp) from agg a where k='yon')) $function$;
