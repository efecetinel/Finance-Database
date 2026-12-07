CREATE OR REPLACE FUNCTION public.news19_events()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
-- Katalog AR_HABER19: 2019 haberli sert günler (S&P 500). Çıktı: [id, symbol_id, code, tarih, günün getirisi, z, grup, tür, piyasa günü, 1 ay ATR, 3 ay ATR, +21 gün tarihi, +63 gün tarihi, başlık]
-- 1 ay / 3 ay = (21 / 63 işlem günü sonraki kapanış − haber günü kapanışı) / ATR14 (bir önceki gün). Artı = fiyat yükseldi.
select coalesce(jsonb_agg(jsonb_build_array(e.id, e.symbol_id, e.code, e.date, round(e.r::numeric,4), round(e.z::numeric,2),
  case when e.market_day then 'Piyasa günü' else e.ntype_final end, e.ntype_final, e.market_day,
  round(((t.c21-t.c0)/nullif(t.atr,0))::numeric,2), round(((t.c63-t.c0)/nullif(t.atr,0))::numeric,2),
  (select b.date from daily_bars b where b.symbol_id=e.symbol_id and b.date>e.date order by b.date offset 20 limit 1),
  (select b.date from daily_bars b where b.symbol_id=e.symbol_id and b.date>e.date order by b.date offset 62 limit 1),
  e.items->0->>'title') order by e.date, e.code), '[]'::jsonb)
from news_events e join t89 t on t.id=e.id
where e.ntype_final is not null and e.date between '2019-01-01' and '2019-12-31'
$function$;
