CREATE OR REPLACE FUNCTION public.ia_fn_m()
 RETURNS void
 LANGUAGE plpgsql
AS $function$
begin
create table ia_m as
select e.permaticker, e.ed, e.ny, e.src, e.k0, t0.d d0,
 (select closeadj from sh_sep s where s.permaticker=e.permaticker and s.date=tm2.d) pm2,
 (select closeadj from sh_sep s where s.permaticker=e.permaticker and s.date=tp1.d) pp1,
 (select volume from sh_sep s where s.permaticker=e.permaticker and s.date=t0.d) v0,
 (select avg(volume) from sh_sep s where s.permaticker=e.permaticker and s.date between tm20.d and tm1.d) vavg,
 (select count(*) from sh_sep s where s.permaticker=e.permaticker and s.date between tm20.d and tm1.d) nv,
 (select closeadj from sh_sep s where s.permaticker=e.permaticker and s.date> tp1.d and s.date<=tp61.d order by s.date desc limit 1) p61,
 exp(tp1.lc-tm2.lc)-1 bear, exp(tp61.lc-tp1.lc)-1 b60, tp61.d d61
from ia_ev2 e
join ia_td t0 on t0.k=e.k0
join ia_td tm2 on tm2.k=e.k0-2 join ia_td tm1 on tm1.k=e.k0-1 join ia_td tm20 on tm20.k=e.k0-20
join ia_td tp1 on tp1.k=e.k0+1 left join ia_td tp61 on tp61.k=e.k0+61;
insert into ia_flags(k,v) values ('m','done');
end $function$;
