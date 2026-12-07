CREATE OR REPLACE FUNCTION public.pe_ct2_build()
 RETURNS integer
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
begin
 -- Takvim zamanlı portföy, günlük yeniden dengeleme YOK: her olay girişte eşit tutar, sonra kendi fiyatıyla büyür (buy & hold ağırlık).
 create table if not exists pe_ctd2 as
 select h.tier, h.dec, s.date, sum(s.dv)/sum(s.vp) r, count(*) n
 from (select e.permaticker, e.tier, e.dec, (select date from pe_td where i=e.t0+1) d1, e.dp61 from pe_r4 e where e.dec in (1,10)) h
 cross join lateral (select x.date, (x.closeadj - lag(x.closeadj) over w)/first_value(x.closeadj) over w dv, lag(x.closeadj) over w / first_value(x.closeadj) over w vp
   from sh_sep x where x.permaticker=h.permaticker and x.date between h.d1 and h.dp61 window w as (order by x.date)) s
 where s.dv is not null group by 1,2,3;
 -- Aylık yeniden dengelenen grup endeksi (benchmark): her ay başı eşit ağırlık, ay içinde buy & hold
 create table if not exists pe_mb as
 with m as (select tier, permaticker, date_trunc('month',date)::date mo, exp(sum(ln(1+r)))-1 mr from pe_dr group by 1,2,3)
 select tier, mo, avg(mr) r, count(*) n from m group by 1,2;
 insert into runner_settings(key,value) values ('pe_ct2_done', now()::text) on conflict (key) do update set value=excluded.value;
 return 1;
end $function$;
