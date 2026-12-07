CREATE OR REPLACE FUNCTION public.ias_fn1()
 RETURNS void
 LANGUAGE plpgsql
AS $function$
begin
insert into ias_flags(k,v) values('fn1','start') on conflict (k) do update set v='start', t=now();
create table ias_m as
select v.permaticker, v.ticker, v.ed, v.ny, v.i0, c0.d d0,
 (select closeadj from sh_sep s join ias_cal c on c.d=s.date where s.permaticker=v.permaticker and c.i=v.i0-2) p_m2,
 (select closeadj from sh_sep s join ias_cal c on c.d=s.date where s.permaticker=v.permaticker and c.i=v.i0+1) p_p1,
 (select volume from sh_sep s where s.permaticker=v.permaticker and s.date=c0.d) vol0,
 (select avg(s.volume) from sh_sep s join ias_cal c on c.d=s.date where s.permaticker=v.permaticker and c.i between v.i0-20 and v.i0-1) avgv,
 (select count(*) from sh_sep s join ias_cal c on c.d=s.date where s.permaticker=v.permaticker and c.i between v.i0-20 and v.i0-1) navg,
 (select exp(sum(ln(1+c.r))) from ias_cal c where c.i between v.i0-1 and v.i0+1) b_ear,
 (select s.closeadj||'|'||s.date from sh_sep s where s.permaticker=v.permaticker and s.date > c0.d and s.date <= coalesce((select d from ias_cal where i=v.i0+61),'2100-01-01') order by s.date desc limit 1) p61x
from ias_ev3 v join ias_cal c0 on c0.i=v.i0;
insert into ias_flags(k,v) values('fn1','done') on conflict (k) do update set v='done', t=now();
end $function$;
