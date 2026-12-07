CREATE OR REPLACE FUNCTION public.orb_tab(p_tier text, p_dir text, p_cost text)
 RETURNS jsonb
 LANGUAGE sql
AS $function$
 select jsonb_build_object('tables', jsonb_agg(jsonb_build_object('title', case p when 'ana' then 'Tem 2013–2019 (ana dönem)' else '2020–Kas 2026 (kontrol dönemi)' end,
  'cols', jsonb_build_array('Seri','Yıllık getiri (Sharpe)','Max düşüş','Yatırımda'), 'rows', rows) order by p))
 from (select p, jsonb_agg(jsonb_build_array(
   case when k like '%_f_60_%' then 'Strateji, 60 gün' when k like '%_f_20_%' then 'Strateji, 20 gün' when k like '%_u_60_%' then 'Filtresiz, 60 gün' when k like '%_u_20_%' then 'Filtresiz, 20 gün' else k end,
   '%'||replace(yillik::text,'.',',')||' ('||replace(round(sharpe,2)::text,'.',',')||')', '%'||replace(maxdd::text,'.',','), '%'||yatirim) order by case when k like '%_f_60%' then 1 when k like '%_f_20%' then 2 when k like '%_u_60%' then 3 when k like '%_u_20%' then 4 when k='IWM' then 5 else 6 end) rows
  from orb_metrics(p_tier||'_') where k like p_tier||'_'||p_dir||'_%' or k in ('IWM','SPY') group by p) z $function$;
