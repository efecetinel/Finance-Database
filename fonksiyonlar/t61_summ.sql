CREATE OR REPLACE FUNCTION public.t61_summ()
 RETURNS void
 LANGUAGE plpgsql
AS $function$
begin
 drop table if exists t61_tr;
 create table t61_tr as
 select symbol_id, (date_trunc('month',me) + interval '1 month')::date ym,
   sum(r_next) over (partition by symbol_id order by (extract(year from me)*12+extract(month from me))::int range between 12 preceding and 1 preceding) r12,
   count(r_next) over (partition by symbol_id order by (extract(year from me)*12+extract(month from me))::int range between 12 preceding and 1 preceding) n12
 from t51_m where me >= '2005-06-01';
 create index on t61_tr(symbol_id, ym);
 drop table if exists t61_m;
 create table t61_m as
 select r.ym, r.stop, case when tr.n12=12 then case when tr.r12<0 then 'düşüş' else 'yükseliş' end end trend, avg(r.r) r, count(*) n, avg((r.r>0)::int) kaz
 from t61_res r left join t61_tr tr on tr.symbol_id=r.symbol_id and tr.ym=r.ym
 group by r.ym, r.stop, 3;
end $function$;
