CREATE OR REPLACE FUNCTION public.av_all_build()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$ declare n int; begin
truncate av_all;
insert into av_all select av_code, (e->>'effective_date')::date, (e->>'split_factor')::float8 from (
  select av_code, data from sp_full_q where status='ok' union all select av_code, data from pilot_q where status='ok' union all select av_code, data from av_split_q where status='ok') q,
  jsonb_array_elements(case when jsonb_typeof(data)='array' then data else '[]'::jsonb end) e
where (e->>'split_factor')::float8 > 0 on conflict do nothing;
get diagnostics n=row_count; return n; end $function$;
