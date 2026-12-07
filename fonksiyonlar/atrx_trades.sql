CREATE OR REPLACE FUNCTION public.atrx_trades(p_thr numeric DEFAULT 10)
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
-- Test 85 işlemleri: [hisse, symbol_id, sinyal, çarpan, giriş tarihi, giriş, çıkış tarihi, çıkış, short getirisi (maliyet sonrası), SPY getirisi, dönem, max günlük |r|]
select coalesce(jsonb_agg(jsonb_build_array(code, symbol_id, sig_date, round(mult::numeric,2), entry_date, round(entry::numeric,4), exit_date, round(exitp::numeric,4),
  round(r21::numeric,5), round(spy21::numeric,5), per, round(maxabs::numeric,4)) order by sig_date desc), '[]'::jsonb)
from t85_res where thr=p_thr
$function$;
