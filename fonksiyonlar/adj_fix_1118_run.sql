CREATE OR REPLACE FUNCTION public.adj_fix_1118_run()
 RETURNS void
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
declare r record;
begin
 for r in select symbol_id from adj_fix_1118 where not done loop
   perform adj_compute(r.symbol_id);
   update adj_fix_1118 set done=true where symbol_id=r.symbol_id;
 end loop;
 insert into runner_settings(key,value,updated_at) values('adj_fix_1118_done',now()::text,now()) on conflict (key) do update set value=excluded.value, updated_at=now();
end $function$;
