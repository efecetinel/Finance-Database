CREATE OR REPLACE FUNCTION public.atrx_list()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
 -- Katalog: test 85 sinyalleri (çarpan ≥ 10); bilanço günü ve bilanço sonrası uzaklaşmalar çıkarılır (Efe, 2026-11-11):
 -- sinyalden önceki 20 işlem günü içinde (sinyal günü dahil) bilanço açıklaması olanlar listelenmez
 select coalesce(jsonb_agg(jsonb_build_object('symbol_id',t.symbol_id,'code',t.code,'start',t.sig_date,'mult',round(t.mult::numeric,2),'entryDate',t.entry_date,'exitDate',t.exit_date) order by t.sig_date desc),'[]'::jsonb)
 from t85_res t
 where t.thr=10 and not exists (
   select 1 from eps_hist h where h.symbol_id=t.symbol_id and h.report_date <= t.sig_date
     and h.report_date >= (select min(d.date) from (select date from daily_bars b where b.symbol_id=t.symbol_id and b.date<=t.sig_date order by b.date desc limit 21) d)) $function$;
