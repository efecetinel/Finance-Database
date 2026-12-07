CREATE OR REPLACE FUNCTION public.uni_russell_year(y integer)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare rd date; k numeric; n int; cap numeric := case when y<2018 then 1.2e12 when y<2023 then 3.5e12 else 6e12 end;
begin
 delete from uni_russell where yr=y;
 select max(date) into rd from daily_bars where symbol_id=50659 and date between make_date(y,5,1) and make_date(y,5,31);
 drop table if exists _c;
 create temp table _c as
 select u.symbol_id, b.close px,
   (select h.shares from shares_history h where h.symbol_id=u.symbol_id and h.date<=rd and h.date>rd-730 order by h.date desc limit 1)
     / coalesce((select exp(sum(ln(sp.ratio))) from swing_splits sp where sp.symbol_id=u.symbol_id and sp.split_date>rd and sp.ratio>0),1) sh,
   (select l.med_nom from us_liq_year l where l.symbol_id=u.symbol_id and l.yr=y-1) nom
 from us_universe u join daily_bars b on b.symbol_id=u.symbol_id and b.date=rd
 where (u.sinif like 'ABD şirketi%' or u.sinif in ('yabancı (ISIN)','yabancı (isim)')) and b.close>=1 and b.close<100000;
 delete from _c c using us_dup_pairs p, _c c2 where p.keep and ((p.a=c.symbol_id and p.b=c2.symbol_id) or (p.b=c.symbol_id and p.a=c2.symbol_id)) and coalesce(c.nom,0) < coalesce(c2.nom,0);
 delete from _c where sh>0 and (px*sh > cap or px*sh < 1e6);
 select percentile_cont(0.5) within group (order by px*sh/nom) into k from _c where sh>0 and nom>0;
 insert into uni_russell(symbol_id,yr,rdate,px,mcap,imputed,rnk,grp)
 select symbol_id, y, rd, px, m, imp, r, case when r<=1000 then 'R1000' when r<=3000 then 'R2000' else 'disi' end from (
   select symbol_id, px, m, imp, row_number() over (order by m desc nulls last) r from (
     select symbol_id, px, case when sh>0 then px*sh else least(nom*k, 2e11) end m, not coalesce(sh>0,false) imp from _c where sh>0 or nom>0) q) z;
 get diagnostics n=row_count; return n;
end $function$;
