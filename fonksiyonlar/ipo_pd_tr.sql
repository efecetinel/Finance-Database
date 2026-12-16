CREATE OR REPLACE FUNCTION public.ipo_pd_tr()
 RETURNS integer
 LANGUAGE sql
AS $function$ with u as (update public.ipo i set piyasa_degeri=x.pd, pd_tarihi=x.date
   from (select distinct on (code) code, date, round(pd::numeric) pd from public.tr_isy where date >= current_date-14 and pd > 0 order by code, date desc) x
   where i.pazar='TR' and i.kod=x.code and (i.pd_tarihi is distinct from x.date) returning 1) select count(*)::int from u $function$;
