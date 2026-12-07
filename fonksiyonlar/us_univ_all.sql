CREATE OR REPLACE FUNCTION public.us_univ_all()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare y int;
begin
  for y in 1999..2026 loop perform us_univ_build(y); end loop;
  insert into runner_settings(key,value,updated_at) values ('us_univ_done', now()::text, now()) on conflict (key) do update set value=excluded.value, updated_at=now();
  return 1;
end $function$;
