CREATE OR REPLACE FUNCTION public.pe_sue_build()
 RETURNS integer
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
begin
 drop table if exists pe_sue;
 create table pe_sue as
 with q as (select permaticker, ticker, calendardate, reportperiod, fdate, ea, eps from pe_q where eps is not null),
 d as (select a.*, b.eps eps4, a.eps - b.eps de from q a left join q b on b.permaticker=a.permaticker and b.calendardate=(a.calendardate - interval '1 year')::date),
 w as (select d.*, stddev_samp(de) over w8 sd, count(de) over w8 nsd from d window w8 as (partition by permaticker order by calendardate rows between 8 preceding and 1 preceding))
 select * from w where ea is not null and calendardate >= '2004-06-30';
 insert into runner_settings(key,value) values ('pe_sue_done', now()::text) on conflict (key) do update set value=excluded.value;
 return 1;
end $function$;
