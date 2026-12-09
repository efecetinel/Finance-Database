CREATE OR REPLACE FUNCTION public.fiyat_ek_fire()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare r record; v_key text; v_id bigint; v_n int := 0;
begin
  select value into v_key from public.runner_settings where key='eodhd_api_key';
  for r in select i.symbol_id, i.code, i.exchange, (select max(b.date) from public.daily_bars b where b.symbol_id=i.symbol_id) son from public.fiyat_ek_istek i loop
    v_id := net.http_get('https://eodhd.com/api/eod/'||r.code||'.'||r.exchange||'?from='||(least(r.son,current_date)-30)||'&fmt=json&api_token='||v_key, timeout_milliseconds := 60000);
    update public.fiyat_ek_istek set req=v_id, at=now(), durum='gonderildi', yeni=null, hata=null where symbol_id=r.symbol_id;
    v_n := v_n+1;
  end loop;
  return v_n;
end $function$;
