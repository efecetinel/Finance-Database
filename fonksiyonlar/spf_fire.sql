CREATE OR REPLACE PROCEDURE public.spf_fire(IN p_max integer DEFAULT 400, IN p_hata boolean DEFAULT false)
 LANGUAGE plpgsql
AS $procedure$
-- SEC dei/EntityPublicFloat indirme; saniyede en çok 4 istek
declare v_ua text; r record; i int := 0;
begin
  select value into v_ua from runner_settings where key = 'sec_ua';
  if v_ua is null then raise exception 'sec_ua yok'; end if;
  for r in select cik from sec_public_float_istek
           where durum = case when p_hata then 'hata' else 'bekliyor' end and deneme < 4
           order by cik limit p_max loop
    update sec_public_float_istek set
      req = net.http_get('https://data.sec.gov/api/xbrl/companyconcept/CIK'||lpad(r.cik::text,10,'0')||'/dei/EntityPublicFloat.json',
            headers := jsonb_build_object('User-Agent', v_ua), timeout_milliseconds := 30000),
      at = now(), durum = 'gonderildi', hata = null, deneme = deneme + 1
    where cik = r.cik;
    i := i + 1;
    if i % 4 = 0 then commit; perform pg_sleep(1.05); end if;
  end loop;
  commit;
end $procedure$;
