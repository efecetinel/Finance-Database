CREATE OR REPLACE FUNCTION public.ias_fn3()
 RETURNS void
 LANGUAGE plpgsql
AS $function$
begin
create table ias_pd2 as
with base as (
  select e.permaticker, e.ed, e.i0, e.g, e.p_p1, c.i, c.d, s.closeadj p
  from ias_pos e
  join ias_cal2 c on c.i between e.i0+1 and e.i0+61
  left join sh_sep s on s.permaticker=e.permaticker and s.date=c.d
  where e.g in (1,10)),
b2 as (select *, count(p) over (partition by permaticker,ed order by i) grp from base),
b3 as (select *, max(p) over (partition by permaticker,ed,grp) pf from b2),
b4 as (select *, lag(pf) over (partition by permaticker,ed order by i) pprev from b3)
select permaticker,ed,i0,g,i,d, pprev/p_p1 vprev, pf/p_p1 vcur from b4 where i>i0+1;
create index on ias_pd2(g,d);
insert into ias_flags(k,v) values('fn3','done') on conflict (k) do update set v='done', t=now();
end $function$;
