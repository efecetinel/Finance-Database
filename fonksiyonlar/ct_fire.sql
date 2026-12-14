CREATE OR REPLACE PROCEDURE public.ct_fire(IN p_n integer, IN p_bekle numeric DEFAULT 1.2)
 LANGUAGE plpgsql
AS $procedure$
declare r record; v_key text;
begin
  select value into v_key from public.runner_settings where key='av_key';
  for r in select eid, adaylar[aday_i] t, ceyrek_adaylari[ceyrek_i] q from public.call_transcript_istek where durum='bekliyor' order by eid limit p_n loop
    update public.call_transcript_istek set req = net.http_get('https://www.alphavantage.co/query?function=EARNINGS_CALL_TRANSCRIPT&symbol='||replace(r.t,'.','-')||'&quarter='||r.q||'&apikey='||v_key, timeout_milliseconds := 60000),
      at=now(), durum='gonderildi', deneme=deneme+1 where eid=r.eid;
    commit;
    perform pg_sleep(p_bekle);
  end loop;
end $procedure$;
