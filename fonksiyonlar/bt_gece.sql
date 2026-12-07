CREATE OR REPLACE FUNCTION public.bt_gece()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
begin
  insert into public.bilanco_takvim_istek (kodlar, bas, bit) values (null, current_date - 7, current_date + 14);
  return public.bt_fire(5);
end $function$;
