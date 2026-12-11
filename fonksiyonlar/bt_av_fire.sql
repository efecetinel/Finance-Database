CREATE OR REPLACE PROCEDURE public.bt_av_fire(IN p_n integer DEFAULT 170, IN p_bekle numeric DEFAULT 0.55)
 LANGUAGE plpgsql
AS $procedure$
declare r record; v_key text; v_id bigint;
begin
  select value into v_key from public.runner_settings where key='av_key';
  for r in select id, tur, sym from public.bilanco_takvim_av_istek where durum='bekliyor' order by (tur='takvim') desc, id limit p_n loop
    v_id := net.http_get('https://www.alphavantage.co/query?function='||case when r.tur='takvim' then 'EARNINGS_CALENDAR&horizon=3month' else 'EARNINGS&symbol='||r.sym end||'&apikey='||v_key, timeout_milliseconds := 60000);
    update public.bilanco_takvim_av_istek set req=v_id, at=now(), durum='gonderildi', deneme=deneme+1 where id=r.id;
    commit;
    perform pg_sleep(p_bekle);
  end loop;
end $procedure$;
