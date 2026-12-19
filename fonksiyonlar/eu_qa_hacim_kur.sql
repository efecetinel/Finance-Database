CREATE OR REPLACE FUNCTION public.eu_qa_hacim_kur()
 RETURNS void
 LANGUAGE plpgsql
AS $function$
begin
  insert into eu_qa_hacim_sym (symbol_id, exchange, yil, para, nom_yerel, gun)
  select s.id, s.exchange, extract(year from b.date)::int, s.currency,
         sum(b.close*b.volume*coalesce(b.vol_factor,1)*coalesce(b.split_factor,1) / case when s.currency='GBX' then 100 else 1 end), count(*)
  from symbols s join daily_bars b on b.symbol_id=s.id
  where s.exchange in ('LSE','XETRA','PA','AS','MI','MC','SW','ST') and coalesce((s.extra->>'evren')::boolean,false)
    and b.date >= '2000-01-01' and b.date < '2026-01-01'
  group by 1,2,3,4
  on conflict (symbol_id,yil) do update set para=excluded.para, nom_yerel=excluded.nom_yerel, gun=excluded.gun;
end $function$;
