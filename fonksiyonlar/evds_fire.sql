CREATE OR REPLACE FUNCTION public.evds_fire(p_bas date DEFAULT NULL::date)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare v_key text; r record; n int := 0; d0 date; d date;
begin
  select value into v_key from runner_settings where key = 'evds_api_key';
  update evds_istek set durum = 'eski' where durum in ('ok') ;
  for r in select i.series_code sc from macro_series_info i where i.source like '%EVDS%' loop
    select coalesce(p_bas, max(m.date) - 90, date '2010-01-01') into d0 from macro_series m where m.series_code = r.sc;
    d := d0;
    while d <= current_date loop
      insert into evds_istek(series_code, bas, req, at, durum)
      values (r.sc, d, net.http_get('https://evds3.tcmb.gov.tr/igmevdsms-dis/series='||r.sc||'&startDate='||to_char(d,'DD-MM-YYYY')||'&endDate='||to_char(least(d + 899, current_date),'DD-MM-YYYY')||'&type=json',
              headers := jsonb_build_object('key', v_key), timeout_milliseconds := 120000), now(), 'gonderildi')
      on conflict (series_code, bas) do update set req = excluded.req, at = excluded.at, durum = 'gonderildi', n = null;
      n := n + 1;
      d := d + 900;
    end loop;
  end loop;
  return n;
end $function$;
