CREATE OR REPLACE FUNCTION public.eu_qa_nom_sicrama_kur()
 RETURNS void
 LANGUAGE plpgsql
AS $function$
begin
insert into eu_qa_nom_sicrama
select c.symbol_id, c.date, c.kind, c.factor,
 (select percentile_cont(0.5) within group (order by x) from (select close*volume*coalesce(split_factor,1)*coalesce(vol_factor,1) x from daily_bars where symbol_id=c.symbol_id and date<c.date and volume>0 order by date desc limit 20) b),
 (select percentile_cont(0.5) within group (order by x) from (select close*volume*coalesce(split_factor,1)*coalesce(vol_factor,1) x from daily_bars where symbol_id=c.symbol_id and date>=c.date and volume>0 order by date limit 20) b)
from corp_splits c join symbols s on s.id=c.symbol_id
where s.exchange in ('LSE','XETRA','PA','AS','MI','MC','SW','ST')
on conflict (symbol_id,date) do update set kind=excluded.kind, factor=excluded.factor, nom_once=excluded.nom_once, nom_sonra=excluded.nom_sonra;
end $function$;
