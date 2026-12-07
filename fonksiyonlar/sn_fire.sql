CREATE OR REPLACE PROCEDURE public.sn_fire(IN p_max integer DEFAULT 100)
 LANGUAGE plpgsql
AS $procedure$
-- StockNews: olay başına sırayla aday ticker + sayfa; saniyede ~2 istek
declare v_key text; r record; i int := 0;
begin
  select value into v_key from runner_settings where key = 'stocknews_api_key';
  if v_key is null then raise exception 'stocknews_api_key yok'; end if;
  for r in select eid, adaylar[aday_i] t, d0d, sayfa from stocknews_istek where durum = 'bekliyor' order by d0d desc, eid limit p_max loop
    update stocknews_istek set
      req = net.http_get('https://stocknewsapi.com/api/v1?tickers='||r.t||'&date='||to_char(r.d0d-30,'MMDDYYYY')||'-'||to_char(r.d0d+20,'MMDDYYYY')
                         ||'&items=100&page='||r.sayfa||'&token='||v_key, timeout_milliseconds := 60000),
      at = now(), durum = 'gonderildi', hata = null, deneme = deneme + 1
    where eid = r.eid;
    i := i + 1;
    if i % 2 = 0 then commit; perform pg_sleep(1.05); end if;
  end loop;
  commit;
end $procedure$;
