CREATE OR REPLACE FUNCTION public.t59_summ()
 RETURNS void
 LANGUAGE plpgsql
AS $function$
begin
 drop table if exists t59_q;
 create table t59_q as select a.stop, case when a.d<'1996-01-01' then 'ana' else 'kontrol' end per, a.d, a.ret, a.ret-b.ret df, a.hit,
   row_number() over(partition by a.stop, case when a.d<'1996-01-01' then 'ana' else 'kontrol' end order by a.d) i
 from t59_res a join t59_res b on b.d=a.d and b.stop='yok';
 create index on t59_q(stop, per, i);
 drop table if exists t59_sum;
 create table t59_sum as
 with m as (select stop, per, count(*) n, avg(ret) ort, avg(df) md, avg((hit is not null)::int) stp from t59_q group by 1,2),
 g as (select q1.stop, q1.per, k, sum((q1.df-m.md)*(q2.df-m.md)) gk from t59_q q1 join m using(stop,per) cross join generate_series(0,20) k join t59_q q2 on q2.stop=q1.stop and q2.per=q1.per and q2.i=q1.i-k group by 1,2,3),
 v as (select stop, per, sum(case when k=0 then gk else 2*(1-k/21.0)*gk end) s from g group by 1,2),
 w as (select stop, per, avg(ret) w1 from (select stop, per, ret, percent_rank() over(partition by stop, per order by ret) pr from t59_q) z where pr<=0.01 group by 1,2)
 select m.*, m.md/nullif(sqrt(greatest(v.s,0))/m.n,0) t, w.w1 from m join v using(stop,per) join w using(stop,per);
end $function$;
