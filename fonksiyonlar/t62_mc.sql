CREATE OR REPLACE FUNCTION public.t62_mc()
 RETURNS void
 LANGUAGE plpgsql
AS $function$
begin
 drop table if exists t62_pool;
 create table t62_pool as
 select case when d<'2016-01-01' then 'ana' else 'kontrol' end per,
   row_number() over (partition by case when d<'2016-01-01' then 'ana' else 'kontrol' end order by symbol_id, d) rn,
   max(ret) filter (where stop='yok') r0, max(ret) filter (where stop='-%5') r5, max(ret) filter (where stop='-%10') r10,
   max(ret) filter (where stop='-%15') r15, max(ret) filter (where stop='-%20') r20
 from t62_res group by symbol_id, d;
 create index on t62_pool(per, rn);
 perform setseed(0.42);
 drop table if exists t62_draw;
 create table t62_draw as
 select p.per, g.path, k.k, 1 + floor(random() * p.n)::int pick
 from (select per, count(*) n from t62_pool group by per) p cross join generate_series(1,10000) g(path) cross join generate_series(1,126) k(k);
 drop table if exists t62_paths;
 create table t62_paths as
 with j as (select d.per, d.path, d.k, p.r0, p.r5, p.r10, p.r15, p.r20 from t62_draw d join t62_pool p on p.per=d.per and p.rn=d.pick),
 c as (select per, path, k,
   sum(r0) over w c0, sum(r5) over w c5, sum(r10) over w c10, sum(r15) over w c15, sum(r20) over w c20
   from j window w as (partition by per, path order by k)),
 m as (select *, c0 - greatest(0, max(c0) over w) d0, c5 - greatest(0, max(c5) over w) d5, c10 - greatest(0, max(c10) over w) d10,
   c15 - greatest(0, max(c15) over w) d15, c20 - greatest(0, max(c20) over w) d20 from c window w as (partition by per, path order by k))
 select per, path,
  max(c0) filter (where k=126) f0, max(c5) filter (where k=126) f5, max(c10) filter (where k=126) f10, max(c15) filter (where k=126) f15, max(c20) filter (where k=126) f20,
  min(d0) dd0, min(d5) dd5, min(d10) dd10, min(d15) dd15, min(d20) dd20
 from m group by per, path;
end $function$;
