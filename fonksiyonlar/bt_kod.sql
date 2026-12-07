CREATE OR REPLACE FUNCTION public.bt_kod()
 RETURNS TABLE(permaticker bigint, kod text, ilk date, son date)
 LANGUAGE sql
 STABLE
AS $function$
  select t.permaticker,
         replace(case when t.isdelisted then regexp_replace(t.ticker,'[0-9]+$','') else t.ticker end, '.', '-') || '.US',
         t.firstpricedate - 31,
         case when t.isdelisted then t.lastpricedate + 10 else null end
  from (select distinct u.permaticker from public.us_univ u where u.year >= 2014) p
  join public.sh_tickers2 t on t.permaticker = p.permaticker
  where t.lastpricedate is null or t.lastpricedate >= '2015-01-01'
$function$;
