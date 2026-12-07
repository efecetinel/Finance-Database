CREATE OR REPLACE FUNCTION public.cons_list()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
 -- Katalog: yatay bantlar 60/4/2 (S&P), yalnız yukarı kırılanlar (Efe, 2026-11-11); kırılım günü RVOL (adet hacim / önceki 50 gün ortalaması)
 -- ve bilanço: sabah açıklaması kırılım günü ya da akşam açıklaması bir önceki işlem günü
 select coalesce(jsonb_agg(jsonb_build_object('symbol_id',e.symbol_id,'code',y.code,'start',e.start_d,'end',e.break_d,'a',e.days,
   'rvol', v.rvol, 'earn', er.j, 'label',l.label,'note',l.note) order by e.break_d desc),'[]'::jsonb)
 from cat_cons_ev e join symbols y on y.id=e.symbol_id
 left join catalog_label l on l.code='AR_KONS' and l.symbol_id=e.symbol_id and l.start_d=e.start_d
 left join lateral (
   select b.volume*coalesce(b.vol_factor,1) / nullif((select avg(p.volume*coalesce(p.vol_factor,1)) from (select volume, vol_factor from daily_bars p where p.symbol_id=e.symbol_id and p.date<e.break_d order by p.date desc limit 50) p),0) rvol
   from daily_bars b where b.symbol_id=e.symbol_id and b.date=e.break_d) v on true
 left join lateral (
   select jsonb_build_object('d',h.report_date,'t',h.timing,'act',h.eps_actual,'est',h.eps_estimate,'sur',h.surprise_pct) j
   from eps_hist h where h.symbol_id=e.symbol_id and (
     (h.report_date=e.break_d and coalesce(h.timing,'BeforeMarket')<>'AfterMarket')
     or (h.timing='AfterMarket' and h.report_date=(select max(p.date) from daily_bars p where p.symbol_id=e.symbol_id and p.date<e.break_d)))
   limit 1) er on true
 where e.dir='up' $function$;
