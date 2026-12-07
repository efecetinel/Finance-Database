CREATE OR REPLACE FUNCTION public.pe_set_ct_buildn(sn text)
 RETURNS integer
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
begin
 delete from pe_set_ctn where sname=sn;
 insert into pe_set_ctn
 select sn, h.tier, h.dec, a.arin, s.date, sum(s.dv)/sum(s.vp), count(*)
 from (select e.permaticker, e.tier, e.dec, (e.dw=e.drift) keep, (select date from pe_td where i=e.t0+1) d1, e.dp61 from pe_setn e where e.sname=sn and e.dec in (1,10)) h
 cross join lateral (select x.date, (x.closeadj - lag(x.closeadj) over w)/first_value(x.closeadj) over w dv, lag(x.closeadj) over w / first_value(x.closeadj) over w vp
   from sh_sep x where x.permaticker=h.permaticker and x.date between h.d1 and h.dp61 window w as (order by x.date)) s
 cross join (values (false),(true)) a(arin)
 where s.dv is not null and (not a.arin or h.keep)
 group by 1,2,3,4,5;
 insert into runner_settings(key,value) values ('pe_set_ct_'||sn, now()::text) on conflict (key) do update set value=excluded.value;
 return 1;
end $function$;
