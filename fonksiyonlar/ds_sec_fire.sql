CREATE OR REPLACE PROCEDURE public.ds_sec_fire(IN p_max integer DEFAULT 400)
 LANGUAGE plpgsql
AS $procedure$
declare ua text; r record; i int := 0;
begin
  select value into ua from runner_settings where key = 'sec_ua';
  for r in select cik from ds_sec_istek where durum in ('bekliyor','tekrar') order by cik limit p_max loop
    update ds_sec_istek set req = net.http_get('https://data.sec.gov/submissions/CIK'||lpad(r.cik::text,10,'0')||'.json',
        headers := jsonb_build_object('User-Agent', ua), timeout_milliseconds := 30000), at = now(), durum = 'gonderildi', hata = null where cik = r.cik;
    i := i + 1;
    if i % 8 = 0 then commit; perform pg_sleep(1.1); end if;
  end loop;
  commit;
end $procedure$;
