CREATE OR REPLACE FUNCTION public.orb_sim_tier(p_tier text, p_cost double precision)
 RETURNS void
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
declare d text; k text; h int;
begin
 foreach d in array array['L','S'] loop foreach k in array array['f','u'] loop foreach h in array array[60,20] loop
   perform orb_sim(p_tier,d,k,h,p_cost);
 end loop; end loop; end loop;
 insert into runner_settings(key,value,updated_at) values('orb_sim_'||p_tier,now()::text,now()) on conflict (key) do update set value=excluded.value, updated_at=now();
end $function$;
