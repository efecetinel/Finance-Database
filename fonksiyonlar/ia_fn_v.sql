CREATE OR REPLACE FUNCTION public.ia_fn_v()
 RETURNS void
 LANGUAGE plpgsql
AS $function$
begin
create table ia_v as
select p.permaticker, p.ed, p.g, j k, t.d,
 (select s.closeadj from sh_sep s where s.permaticker=p.permaticker and s.date<=t.d and s.date>=p.d0 order by s.date desc limit 1)/p.pp1 v
from ia_p p cross join generate_series(p.k0+1, p.k0+61) j join ia_td t on t.k=j
where p.g in (1,10);
create index on ia_v(permaticker, ed, k);
insert into ia_flags(k,v) values ('v','done');
end $function$;
