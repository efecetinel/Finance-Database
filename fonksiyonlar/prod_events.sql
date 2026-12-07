CREATE OR REPLACE FUNCTION public.prod_events()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
-- Katalog AR_URUN: yeni ürün teyidi olayları (test 90 / 92). Çıktı: [id, symbol_id, code, ürün, görüşme, giriş, +21, +63, +126, 1/3/6 ay ATR, yıl, cümle, konuşan, eps sürprizi, büyüklük]
with ev as (
  select k.id, k.symbol_id, s.code, k.product, k.size, k.reported, k.sent, k.title, t.d0, t.c0, t.atr, t.c21, t.c63, t.c126, t.surprise_pct
  from av19_cand k join symbols s on s.id=k.symbol_id
  join (select symbol_id, reported, d0, c0, atr, c21, c63, c126, surprise_pct from t90 where ev union all select symbol_id, reported, d0, c0, atr, c21, c63, c126, surprise_pct from t92 where ev) t on t.symbol_id=k.symbol_id and t.reported=k.reported
  where k.keep)
select coalesce(jsonb_agg(jsonb_build_array(e.id, e.symbol_id, e.code, e.product, e.reported, e.d0,
  (select b.date from daily_bars b where b.symbol_id=e.symbol_id and b.date>e.d0 order by b.date offset 20 limit 1),
  (select b.date from daily_bars b where b.symbol_id=e.symbol_id and b.date>e.d0 order by b.date offset 62 limit 1),
  (select b.date from daily_bars b where b.symbol_id=e.symbol_id and b.date>e.d0 order by b.date offset 125 limit 1),
  round(((e.c21-e.c0)/nullif(e.atr,0))::numeric,2), round(((e.c63-e.c0)/nullif(e.atr,0))::numeric,2), round(((e.c126-e.c0)/nullif(e.atr,0))::numeric,2),
  extract(year from e.reported)::int, e.sent, e.title, e.surprise_pct, e.size) order by e.reported), '[]'::jsonb) from ev e
$function$;
