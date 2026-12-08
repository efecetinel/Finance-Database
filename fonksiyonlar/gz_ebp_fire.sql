CREATE OR REPLACE FUNCTION public.gz_ebp_fire()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare v_isgunu int; v_ay text := to_char(current_date, 'YYYY-MM');
begin
  select count(*) into v_isgunu from generate_series(date_trunc('month', current_date)::date, current_date, '1 day') d where extract(isodow from d) < 6;
  if v_isgunu < 6 or v_isgunu > 8 then return 0; end if;
  if (select value from public.runner_settings where key = 'gz_ebp_son_ay') = v_ay then return 0; end if;
  insert into public.abd_faiz_istek (kaynak, url, req, at, durum)
  values ('fed_ebp', 'https://www.federalreserve.gov/econres/notes/feds-notes/ebp_csv.csv',
          net.http_get('https://www.federalreserve.gov/econres/notes/feds-notes/ebp_csv.csv', headers := '{"User-Agent":"Mozilla/5.0"}'::jsonb, timeout_milliseconds := 120000),
          now(), 'gonderildi');
  return 1;
end $function$;
