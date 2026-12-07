CREATE OR REPLACE FUNCTION public.wk_build()
 RETURNS integer
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
declare r record;
begin
 for r in select we from wk_we order by we loop
   insert into wk_mem select r.we, permaticker from sh_sp_members(r.we) on conflict do nothing;
 end loop;
 insert into wk_px
 select s.permaticker, date_trunc('week', s.date)::date, (array_agg(s.closeadj order by s.date desc))[1]
 from sh_sep s where s.permaticker in (select distinct permaticker from wk_mem) and s.date>='2003-08-18' and s.date<='2026-11-08'
 group by 1,2 on conflict do nothing;
 insert into runner_settings(key,value) values ('wk_build_done', now()::text) on conflict (key) do update set value=excluded.value;
 return 1;
end $function$;
