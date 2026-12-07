CREATE OR REPLACE FUNCTION public.bb_build()
 RETURNS integer
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
declare r record;
begin
 for r in select me from bb_me order by me loop
   insert into bb_mem select r.me, permaticker from sh_sp_members(r.me) on conflict do nothing;
 end loop;
 insert into bb_px
 select s.permaticker, date_trunc('month', s.date)::date, (array_agg(s.closeadj order by s.date desc))[1]
 from sh_sep s where s.permaticker in (select distinct permaticker from bb_mem) and s.date>='1998-01-01'
 group by 1,2 on conflict do nothing;
 insert into runner_settings(key,value) values ('bb_build_done', now()::text) on conflict (key) do update set value=excluded.value;
 return 1;
end $function$;
