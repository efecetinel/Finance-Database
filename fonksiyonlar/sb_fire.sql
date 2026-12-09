CREATE OR REPLACE FUNCTION public.sb_fire(p_n integer DEFAULT 250)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare r record; v_e text; v_s text; v_id bigint; v_n int := 0;
begin
  select value into v_e from public.runner_settings where key='eodhd_api_key';
  select value into v_s from public.runner_settings where key='sharadar_key';
  for r in select pazar, code from public.sirket_bilgi_istek where durum='bekliyor' order by pazar desc, code limit p_n for update skip locked loop
    if r.pazar='US' then
      v_id := net.http_get('https://api.sharadar.com/v1.0/data/daily?date='||(select max(date) from public.sh_sep where date > current_date-10)||'&fields=ticker,date,marketcap&limit=10000&api_key='||v_s, timeout_milliseconds := 120000);
    else
      v_id := net.http_get('https://eodhd.com/api/fundamentals/'||r.code||'.IS?filter=Highlights::MarketCapitalization&fmt=json&api_token='||v_e, timeout_milliseconds := 60000);
    end if;
    update public.sirket_bilgi_istek set req=v_id, at=now(), durum='gonderildi', deneme=deneme+1 where pazar=r.pazar and code=r.code;
    v_n := v_n+1;
  end loop;
  return v_n;
end $function$;
