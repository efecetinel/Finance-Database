CREATE OR REPLACE FUNCTION public.av_get(p_label text, p_q text)
 RETURNS bigint
 LANGUAGE sql
AS $function$
insert into av_raw(fn,symbol,quarter,rid) values (split_part(p_q,'&',1), p_label, '', net.http_get('https://www.alphavantage.co/query?function='||p_q||'&apikey='||(select value from runner_settings where key='alphavantage_api_key'))) returning id $function$;
