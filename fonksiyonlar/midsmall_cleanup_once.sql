CREATE OR REPLACE FUNCTION public.midsmall_cleanup_once()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if exists (select 1 from runner_settings where key='ms_clean_done') then return; end if;
  if not pg_try_advisory_xact_lock(778899) then return; end if;
  perform midsmall_cleanup();
  insert into runner_settings(key, value) values ('ms_clean_done', now()::text);
end $function$;
