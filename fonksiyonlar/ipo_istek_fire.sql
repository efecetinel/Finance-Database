CREATE OR REPLACE PROCEDURE public.ipo_istek_fire(IN p_n integer, IN p_bekle numeric DEFAULT 1.5)
 LANGUAGE plpgsql
AS $procedure$
declare r record;
begin
  for r in select ay, kaynak from public.ipo_istek where durum='bekliyor' order by (kaynak='halkarz_detay'), ay limit p_n loop
    update public.ipo_istek set req = case r.kaynak
        when 'nasdaq' then net.http_get('https://api.nasdaq.com/api/ipo/calendar?date='||substr(r.ay,4), headers := '{"User-Agent":"Mozilla/5.0 (Windows NT 10.0; Win64; x64)","Accept":"application/json"}'::jsonb, timeout_milliseconds := 60000)
        when 'halkarz_yil' then net.http_get('https://halkarz.com/k/halka-arz/'||substr(r.ay,4)||'/', timeout_milliseconds := 60000)
        else net.http_get('https://halkarz.com/'||substr(r.ay,5)||'/', timeout_milliseconds := 60000) end,
      at = now(), durum = 'gonderildi' where ay = r.ay;
    commit;
    perform pg_sleep(p_bekle);
  end loop;
end $procedure$;
