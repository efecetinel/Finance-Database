CREATE OR REPLACE FUNCTION public.catalog_refresh_cache()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare n int; begin
 insert into catalog_cache(setup_id, stats, summary, refreshed_at)
 select s.id, catalog_setup_stats_calc(s.id), to_jsonb(v), now() from catalog_setups s join catalog_setup_summary_calc v on v.id=s.id
 on conflict (setup_id) do update set stats=excluded.stats, summary=excluded.summary, refreshed_at=now();
 get diagnostics n = row_count; return n; end $function$;
