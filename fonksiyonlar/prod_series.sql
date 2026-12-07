CREATE OR REPLACE FUNCTION public.prod_series(p_symbol bigint, p_from date, p_to date)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
-- Katalog AR_URUN grafiği: düzeltilmiş günlük fiyat + 50 MA. [tarih, açılış, yüksek, düşük, kapanış, MA50]
with b as (select date, open*adj_factor o, high*adj_factor h, low*adj_factor l, close*adj_factor c, avg(close*adj_factor) over (order by date rows 49 preceding) ma, count(*) over (order by date rows 49 preceding) n
  from daily_bars where symbol_id=p_symbol and close>0 and adj_factor>0 and date between p_from-100 and p_to)
select coalesce(jsonb_agg(jsonb_build_array(date, round(o::numeric,4), round(h::numeric,4), round(l::numeric,4), round(c::numeric,4), case when n=50 then round(ma::numeric,4) end) order by date), '[]'::jsonb) from b where date>=p_from
$function$;
