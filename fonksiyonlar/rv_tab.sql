CREATE OR REPLACE FUNCTION public.rv_tab(p_tier text)
 RETURNS jsonb
 LANGUAGE sql
AS $function$
 select jsonb_build_object('tables', jsonb_agg(jsonb_build_object('title', case p when 'ana' then 'Tem 2013–2019 (ana dönem)' else '2020–Kas 2026 (kontrol dönemi)' end,
  'cols', jsonb_build_array('Seri','Yıllık getiri (Sharpe)','Max düşüş','Yatırımda'), 'rows', rows) order by p))
 from (select p, jsonb_agg(jsonb_build_array(
   case when k like '%_r2_60_%' then 'Gap↑ + RVOL ≥ 2, 60 gün' when k like '%_r2_20_%' then 'Gap↑ + RVOL ≥ 2, 20 gün'
        when k like '%_r1_60_%' then 'Gap↑ + RVOL < 2, 60 gün' when k like '%_r1_20_%' then 'Gap↑ + RVOL < 2, 20 gün'
        when k like '%_ru_60_%' then 'Filtresiz, 60 gün' when k like '%_ru_20_%' then 'Filtresiz, 20 gün' else k end,
   '%'||replace(yillik::text,'.',',')||' ('||replace(round(sharpe,2)::text,'.',',')||')', '%'||replace(maxdd::text,'.',','), '%'||yatirim)
   order by case when k like '%_r2_60%' then 1 when k like '%_r2_20%' then 2 when k like '%_r1_60%' then 3 when k like '%_r1_20%' then 4 when k like '%_ru_60%' then 5 when k like '%_ru_20%' then 6 when k='IWM' then 7 else 8 end) rows
  from orb_metrics(p_tier||'_L_r') group by p) z $function$;
