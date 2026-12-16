CREATE OR REPLACE FUNCTION public.ipo_ad_duzelt(t text)
 RETURNS text
 LANGUAGE plpgsql
 IMMUTABLE
AS $function$ begin
  if t ~ 'Ã|Ä|Å' then return convert_from(convert_to(t, 'LATIN1'), 'UTF8'); end if;
  return t;
exception when others then return t;
end $function$;
