CREATE OR REPLACE FUNCTION public.bt_fire(p_n integer DEFAULT 50)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare v_key text; v_n int := 0; r record; v_id bigint;
begin
  select value into v_key from public.runner_settings where key = 'eodhd_api_key';
  for r in select id, kodlar, bas, bit from public.bilanco_takvim_istek where durum = 'bekliyor' order by id limit p_n for update skip locked loop
    v_id := net.http_get('https://eodhd.com/api/calendar/earnings?api_token=' || v_key || '&fmt=json&from=' || r.bas || '&to=' || r.bit
            || coalesce('&symbols=' || r.kodlar, ''), timeout_milliseconds := 120000);
    update public.bilanco_takvim_istek set durum = 'gonderildi', req = v_id, at = now(), deneme = deneme + 1 where id = r.id;
    v_n := v_n + 1;
  end loop;
  return v_n;
end $function$;
