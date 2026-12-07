CREATE OR REPLACE FUNCTION public.sharp_series(p_symbol bigint, p_z double precision DEFAULT 2)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
-- Sert günler motoru (Katalog, test 70): z = günlük getiri / ortalama aralık (önceki 60 gün, (yüksek−düşük)/önceki kapanış). |z| ≥ p_z sert gün.
-- Çıktı: [tarih, açılış, yüksek, düşük, kapanış (düzeltilmiş), getiri, ortalama aralık, z, olay up/down, 5 gün sonraki getiri, 5 gün getiri / ortalama aralık]
with b as (
  select date d, open*adj_close/close o, high*adj_close/close h, low*adj_close/close l, adj_close c,
         lag(adj_close) over w pc, (high-low)/nullif(lag(close) over w,0) rg, lead(adj_close,5) over w c5
  from daily_bars where symbol_id=p_symbol and close>0 window w as (order by date)),
x as (select *, c/pc-1 r, avg(rg) over (order by d rows between 60 preceding and 1 preceding) a, count(rg) over (order by d rows between 60 preceding and 1 preceding) na from b)
select coalesce(jsonb_agg(jsonb_build_array(d, round(o::numeric,4), round(h::numeric,4), round(l::numeric,4), round(c::numeric,4),
  round(r::numeric,5), round(a::numeric,5), round((r/a)::numeric,2),
  case when na>=60 and r/a >= p_z then 'up' when na>=60 and r/a <= -p_z then 'down' end,
  round((c5/c-1)::numeric,5), round(((c5/c-1)/a)::numeric,2)) order by d), '[]'::jsonb)
from x where pc is not null
$function$;
