CREATE OR REPLACE PROCEDURE public.kazanc_fire2(IN p_hata boolean DEFAULT false, IN p_max integer DEFAULT 600, IN p_sifirla boolean DEFAULT false)
 LANGUAGE plpgsql
AS $procedure$
-- kazanc_fire'ın parçalı hali: her çağrı en çok p_max istek (cron 2 dk zaman aşımı); p_sifirla yalnız ilk çağrıda
declare ua text; r record; i int := 0;
begin
  select value into ua from runner_settings where key = 'sec_ua';
  if ua is null then raise exception 'runner_settings.sec_ua tanımlı değil'; end if;
  if p_sifirla then
    insert into kazanc_istek(cik, permaticker, durum)
    select distinct on (u.cik) u.cik, u.permaticker, 'bekliyor' from us_univ u
    where u.year = (select max(year) from us_univ) and u.cikis is null and u.tier in ('micro','small','mid','sp500') and u.cik is not null
    order by u.cik
    on conflict (cik) do update set permaticker = excluded.permaticker, durum = 'bekliyor', req = null, hata = null;
    commit;
  end if;
  for r in select cik from kazanc_istek where durum = case when p_hata then 'hata' else 'bekliyor' end order by cik limit p_max loop
    update kazanc_istek set req = net.http_get('https://data.sec.gov/submissions/CIK'||lpad(r.cik::text,10,'0')||'.json',
        headers := jsonb_build_object('User-Agent', ua), timeout_milliseconds := 30000), at = now(), durum = 'gonderildi', hata = null
    where cik = r.cik;
    i := i + 1;
    if i % 8 = 0 then commit; perform pg_sleep(1.1); end if;
  end loop;
  commit;
end $procedure$;
