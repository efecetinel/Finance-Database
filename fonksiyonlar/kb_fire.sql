CREATE OR REPLACE PROCEDURE public.kb_fire(IN p_max integer DEFAULT 420)
 LANGUAGE plpgsql
AS $procedure$
declare ua text; r record; i int := 0; v_id bigint;
begin
  select value into ua from runner_settings where key = 'sec_ua';
  if ua is null then raise exception 'runner_settings.sec_ua tanımlı değil'; end if;
  for r in
    select * from (
      select 's' tur, cik, sayfa, null::bigint pt, null::date dd,
             case when sayfa = 'ana' then 'https://data.sec.gov/submissions/CIK'||lpad(cik::text,10,'0')||'.json'
                  else 'https://data.sec.gov/submissions/'||sayfa end u
      from kazanc_bulten_sub where durum = 'bekliyor'
      union all
      select 'i', cik, null, permaticker, d0d, url from kazanc_bulten_istek
      where durum = 'bekliyor' and adim in ('index','belge') and url is not null
    ) z order by tur desc limit p_max
  loop
    v_id := net.http_get(r.u, headers := jsonb_build_object('User-Agent', ua), timeout_milliseconds := 60000);
    if r.tur = 's' then
      update kazanc_bulten_sub set req = v_id, at = now(), durum = 'gonderildi' where cik = r.cik and sayfa = r.sayfa;
    else
      update kazanc_bulten_istek set req = v_id, at = now(), durum = 'gonderildi' where permaticker = r.pt and d0d = r.dd;
    end if;
    i := i + 1;
    if i % 8 = 0 then commit; perform pg_sleep(1.1); end if;
  end loop;
  commit;
end $procedure$;
