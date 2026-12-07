CREATE OR REPLACE FUNCTION public.kap_get(path text)
 RETURNS bigint
 LANGUAGE sql
AS $function$
select net.http_get(url:='https://apigwdev.mkk.com.tr/api/vyk'||path, headers:=jsonb_build_object('Accept','application/json','Authorization','Basic '||replace(encode(convert_to((select value from runner_settings where key='kap_api_key')||':'||(select value from runner_settings where key='kap_api_secret'),'UTF8'),'base64'),E'\n','')), timeout_milliseconds:=60000) $function$;
