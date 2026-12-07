CREATE OR REPLACE FUNCTION public.pe_q_build()
 RETURNS integer
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
begin
 drop table if exists pe_q;
 create table pe_q as
 with f as (select distinct on (permaticker, calendardate) permaticker, ticker, calendardate, reportperiod, date fdate, eps, epsdil, netinccmn, sharesbas, shareswa, price
   from sh_fund where permaticker is not null and calendardate >= '2003-03-31' order by permaticker, calendardate, date asc)
 select f.*, (select min(e.date) from sh_ea e where e.permaticker=f.permaticker and e.date > f.reportperiod and e.date <= f.fdate + 5) ea from f;
 insert into runner_settings(key,value) values ('pe_q_done', now()::text) on conflict (key) do update set value=excluded.value;
 return 1;
end $function$;
