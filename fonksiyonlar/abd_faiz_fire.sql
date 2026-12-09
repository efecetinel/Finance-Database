CREATE OR REPLACE FUNCTION public.abd_faiz_fire()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare v_yillar int[]; v_y int; v_key text; v_bas text; r record; v_n int := 0;
begin
  v_yillar := case when extract(month from current_date) = 1 then array[extract(year from current_date)::int - 1, extract(year from current_date)::int] else array[extract(year from current_date)::int] end;
  foreach v_y in array v_yillar loop
    insert into public.abd_faiz_istek (kaynak, url) values
      ('hazine_nominal', 'https://home.treasury.gov/resource-center/data-chart-center/interest-rates/daily-treasury-rates.csv/' || v_y || '/all?type=daily_treasury_yield_curve&field_tdr_date_value=' || v_y || '&page&_format=csv'),
      ('hazine_reel', 'https://home.treasury.gov/resource-center/data-chart-center/interest-rates/daily-treasury-rates.csv/' || v_y || '/all?type=daily_treasury_real_yield_curve&field_tdr_date_value=' || v_y || '&page&_format=csv');
  end loop;
  insert into public.abd_faiz_istek (kaynak, url) values ('nyfed_effr', 'https://markets.newyorkfed.org/api/rates/unsecured/effr/last/10.json');
  v_bas := to_char(current_date - 150, 'YYYY-MM-DD');
  insert into public.abd_faiz_istek (kaynak, url)
    select 'fred:' || s, 'https://api.stlouisfed.org/fred/series/observations?series_id=' || s || '&file_type=json&observation_start=' || v_bas
      from unnest(array['BAA10Y','BAA','AAA','DRTSCILM','DRIWCIL','MICH','EXPINF1YR','T10YIE','CPILFESL','LOANS','BUSLOANS','CPIAUCSL','MTSDS133FMS','GDP','FGDEF','A822RY2Q224SBEA','A823RY2Q224SBEA','A829RY2Q224SBEA','PERMIT','UNRATE','SAHMREALTIME','ICSA']) s;
  select value into v_key from public.runner_settings where key = 'fred_api_key';
  for r in select id, kaynak, url from public.abd_faiz_istek where durum = 'bekliyor' and kaynak <> 'fed_ebp' order by id for update skip locked loop
    update public.abd_faiz_istek
       set req = net.http_get(r.url || case when r.kaynak like 'fred:%' then '&api_key=' || v_key else '' end,
                              headers := '{"User-Agent":"Mozilla/5.0"}'::jsonb, timeout_milliseconds := 120000),
           at = now(), durum = 'gonderildi'
     where id = r.id;
    v_n := v_n + 1;
  end loop;
  return v_n;
end $function$;
