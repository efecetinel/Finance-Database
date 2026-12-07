CREATE OR REPLACE PROCEDURE public.ins_fire(IN p_max integer DEFAULT 300)
 LANGUAGE plpgsql
AS $procedure$
-- EODHD insider-transactions (10 API çağrısı/istek); saniyede ~5 istek
declare v_key text; r record; i int := 0;
begin
  select value into v_key from runner_settings where key = 'eodhd_api_key';
  for r in select eid, adaylar[aday_i] t, d0d from insider_istek where durum = 'bekliyor' order by d0d desc, eid limit p_max loop
    update insider_istek set
      req = net.http_get('https://eodhd.com/api/insider-transactions?code='||r.t||'.US&from='||to_char(r.d0d-90,'YYYY-MM-DD')
                         ||'&to='||to_char(r.d0d+60,'YYYY-MM-DD')||'&limit=1000&fmt=json&api_token='||v_key, timeout_milliseconds := 60000),
      at = now(), durum = 'gonderildi', hata = null, deneme = deneme + 1
    where eid = r.eid;
    i := i + 1;
    if i % 5 = 0 then commit; perform pg_sleep(1.05); end if;
  end loop;
  commit;
end $procedure$;
