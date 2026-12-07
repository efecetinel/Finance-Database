CREATE OR REPLACE FUNCTION public.bb_sig_build()
 RETURNS integer
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
begin
 delete from bb_sig where true;
 insert into bb_sig
 select m.me, m.permaticker, c.cd, c.s, p.s, c.s/nullif(p.s,0)-1,
   (select bool_or(abs(q.s/nullif(lag_s,0)-1) > 0.5) from (
      select qq.s, lag(qq.s) over (order by qq.cd) lag_s from (
        select distinct on (f.calendardate) f.calendardate cd, f.sharesbas s from sh_fund f
        where f.permaticker=m.permaticker and f.date<=m.me and f.calendardate between (c.cd - interval '1 year')::date and c.cd
        order by f.calendardate, f.date desc) qq) q)
 from bb_mem m
 cross join lateral (select f.calendardate cd, f.sharesbas s from sh_fund f where f.permaticker=m.permaticker and f.date<=m.me
                     order by f.calendardate desc, f.date desc limit 1) c
 left join lateral (select f.sharesbas s from sh_fund f where f.permaticker=m.permaticker and f.date<=m.me
                    and f.calendardate=(c.cd - interval '1 year')::date order by f.date desc limit 1) p on true
 where m.me between '1998-12-01' and '2026-09-30' and c.cd >= (m.me - interval '6 months')::date;
 insert into runner_settings(key,value) values ('bb_sig_done', now()::text) on conflict (key) do update set value=excluded.value;
 return 1;
end $function$;
