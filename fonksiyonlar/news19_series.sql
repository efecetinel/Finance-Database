CREATE OR REPLACE FUNCTION public.news19_series(p_symbol bigint)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
-- Katalog AR_HABER19 grafiği: 2019 başından son haberin 3 ay sonrasına kadar düzeltilmiş günlük fiyat + 50 günlük basit ortalama.
-- Çıktı: [tarih, açılış, yüksek, düşük, kapanış, MA50]
with lim as (select greatest('2019-12-31'::date, coalesce((select max(x.d) from news_events e cross join lateral (select b.date d from daily_bars b where b.symbol_id=e.symbol_id and b.date>e.date order by b.date offset 62 limit 1) x where e.symbol_id=p_symbol and e.ntype_final is not null and e.date<='2019-12-31'),'2019-12-31')) d),
b as (select date, open*adj_factor o, high*adj_factor h, low*adj_factor l, close*adj_factor c,
  avg(close*adj_factor) over (order by date rows 49 preceding) ma, count(*) over (order by date rows 49 preceding) n
  from daily_bars where symbol_id=p_symbol and close>0 and adj_factor>0 and date between '2018-09-01' and (select d from lim))
select coalesce(jsonb_agg(jsonb_build_array(date, round(o::numeric,4), round(h::numeric,4), round(l::numeric,4), round(c::numeric,4), case when n=50 then round(ma::numeric,4) end) order by date), '[]'::jsonb)
from b where date>='2019-01-01'
$function$;
