CREATE OR REPLACE PROCEDURE public.pcr_fire(IN p_n integer DEFAULT 90, IN p_bekle numeric DEFAULT 1.05)
 LANGUAGE plpgsql
AS $procedure$
declare r record; v_key text; v_id bigint;
begin
  select value into v_key from public.runner_settings where key='av_key';
  for r in select tarih from public.pcr_istek where durum='bekliyor' order by hafta_sonu desc, tarih limit p_n loop
    v_id := net.http_get('https://www.alphavantage.co/query?function=HISTORICAL_PUT_CALL_RATIO&symbol=SPY&date='||r.tarih||'&apikey='||v_key, timeout_milliseconds := 60000);
    update public.pcr_istek set req=v_id, at=now(), durum='gonderildi', deneme=deneme+1 where tarih=r.tarih;
    commit;
    perform pg_sleep(p_bekle);
  end loop;
end $procedure$;
