CREATE OR REPLACE FUNCTION public.ms_mret_once()
 RETURNS void
 LANGUAGE plpgsql
AS $function$
begin
  if exists (select 1 from runner_settings where key='ms_mret_done' and value='1') then return; end if;
  perform ms_mret_build();
  insert into runner_settings(key,value,updated_at) values ('ms_mret_done','1',now()) on conflict (key) do update set value='1', updated_at=now();
end $function$;
