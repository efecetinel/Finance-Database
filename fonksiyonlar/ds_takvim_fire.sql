CREATE OR REPLACE FUNCTION public.ds_takvim_fire()
 RETURNS bigint
 LANGUAGE plpgsql
AS $function$
declare k text; r bigint;
begin
  select value into k from runner_settings where key='eodhd_api_key';
  r := net.http_get('https://eodhd.com/api/calendar/earnings?fmt=json&from='||current_date||'&to='||(current_date+45)||'&api_token='||k, timeout_milliseconds=>120000);
  insert into ds_istek (tur, req) values ('eodhd_takvim', r);
  return r;
end $function$;
