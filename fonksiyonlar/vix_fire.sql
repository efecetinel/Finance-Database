CREATE OR REPLACE FUNCTION public.vix_fire()
 RETURNS bigint
 LANGUAGE plpgsql
AS $function$
declare v_id bigint;
begin
  v_id := net.http_get('https://eodhd.com/api/eod/VIX.INDX?from='||(current_date - 10)||'&fmt=json&api_token='||(select value from runner_settings where key='eodhd_api_key'), timeout_milliseconds := 60000);
  insert into vix_istek(id, req, at, durum) values (1, v_id, now(), 'gonderildi')
  on conflict (id) do update set req = excluded.req, at = excluded.at, durum = 'gonderildi';
  return v_id;
end $function$;
