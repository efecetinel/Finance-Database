CREATE OR REPLACE FUNCTION public.run_jobs_tick()
 RETURNS bigint
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select net.http_post('https://tradelabb.lovable.app/api/public/run-jobs', '{}'::jsonb,
    headers:=jsonb_build_object('Content-Type','application/json','Authorization','Bearer '||(select value from runner_settings where key='runner_token')),
    timeout_milliseconds:=60000) $function$;
