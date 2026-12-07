CREATE OR REPLACE FUNCTION public.catalog_filter_summary(p_setup integer, p_year integer DEFAULT NULL::integer, p_label text DEFAULT NULL::text, p_f jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
 select jsonb_build_object('n', count(*), 'gap', avg(coalesce(c.gap, (e.extra->>'_g')::float)), 'r20', avg(e.ret_20), 'r60', avg(e.ret_60),
   'med60', percentile_cont(0.5) within group (order by e.ret_60), 'win', avg((e.ret_60>0)::int))
 from catalog_events e left join pead_c c on e.src_table='pead_c' and c.id=e.src_id
 where e.setup_id=p_setup and (p_year is null or e.year=p_year) and (p_label is null or e.label=p_label)
   and not exists (select 1 from jsonb_each_text(coalesce(p_f,'{}'::jsonb)) f where e.extra->>f.key is distinct from f.value)
$function$;
