CREATE OR REPLACE PROCEDURE public.ol_fire(IN p_n integer DEFAULT 80)
 LANGUAGE plpgsql
AS $procedure$
declare r record; v_key text; v_id bigint;
begin
  select value into v_key from public.runner_settings where key='av_key';
  for r in select permaticker, ticker from public.opsiyon_leaps_istek where durum='bekliyor' order by permaticker limit p_n loop
    v_id := net.http_get('https://www.alphavantage.co/query?function=HISTORICAL_OPTIONS&symbol='||replace(r.ticker,'.','-')||'&apikey='||v_key, timeout_milliseconds := 60000);
    update public.opsiyon_leaps_istek set req=v_id, at=now(), durum='gonderildi', deneme=deneme+1 where permaticker=r.permaticker;
    commit;
    perform pg_sleep(1.05);
  end loop;
end $procedure$;
