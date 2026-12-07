CREATE OR REPLACE FUNCTION public.os_run()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare r record; v_left int := 0; v_n int := 0;
begin
 drop table if exists os_w; create table os_w (date date primary key, w numeric, r numeric, sig boolean);
 for r in select * from os_d order by date loop
   insert into os_w values (r.date, case when v_left>0 then 1.5 else 1.0 end, r.r, false);
   if v_left>0 then v_left := v_left-1; end if;
   if v_left=0 and r.mult <= -5 then v_left := 21; v_n := v_n+1; update os_w set sig=true where date=r.date; end if;
 end loop;
 return v_n;
end $function$;
