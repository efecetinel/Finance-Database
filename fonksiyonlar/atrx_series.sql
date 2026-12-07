CREATE OR REPLACE FUNCTION public.atrx_series(p_symbol bigint, p_thr numeric DEFAULT 10)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
-- Test 85 motoru (Katalog): hissenin düzeltilmiş günlük fiyatı + sinyal (down = short girişi sinyal günü) ve çıkış (up) işaretleri.
-- Çıktı: [tarih, açılış, yüksek, düşük, kapanış, olay]
select coalesce(jsonb_agg(jsonb_build_array(b.date, round((b.open*b.adj_factor)::numeric,4), round((b.high*b.adj_factor)::numeric,4), round((b.low*b.adj_factor)::numeric,4), round((b.close*b.adj_factor)::numeric,4),
  case when exists (select 1 from t85_trades t where t.thr=p_thr and t.symbol_id=p_symbol and t.sig_date=b.date) then 'down'
       when exists (select 1 from t85_trades t where t.thr=p_thr and t.symbol_id=p_symbol and t.exit_date=b.date) then 'up' end) order by b.date), '[]'::jsonb)
from daily_bars b where b.symbol_id=p_symbol and b.close>0 and b.adj_factor>0
$function$;
