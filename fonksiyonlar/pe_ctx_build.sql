CREATE OR REPLACE FUNCTION public.pe_ctx_build()
 RETURNS integer
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
begin
 -- Uç değerlerden arındırılmış portföy: 60 günlük grup üstü getirisi her grubun en üst ve en alt %1'inde olan olaylar çıkarılır (dw<>drift).
 create table if not exists pe_ctd2x as
 select h.tier, h.dec, s.date, sum(s.dv)/sum(s.vp) r, count(*) n
 from (select e.permaticker, e.tier, e.dec, (select date from pe_td where i=e.t0+1) d1, e.dp61 from pe_r4 e where e.dec in (1,10) and e.dw = e.drift) h
 cross join lateral (select x.date, (x.closeadj - lag(x.closeadj) over w)/first_value(x.closeadj) over w dv, lag(x.closeadj) over w / first_value(x.closeadj) over w vp
   from sh_sep x where x.permaticker=h.permaticker and x.date between h.d1 and h.dp61 window w as (order by x.date)) s
 where s.dv is not null group by 1,2,3;
 insert into runner_settings(key,value) values ('pe_ctx_done', now()::text) on conflict (key) do update set value=excluded.value;
 return 1;
end $function$;
