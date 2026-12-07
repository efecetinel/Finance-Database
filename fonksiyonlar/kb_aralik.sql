CREATE OR REPLACE FUNCTION public.kb_aralik(s text)
 RETURNS numeric[]
 LANGUAGE plpgsql
 IMMUTABLE
AS $function$
declare m text[]; v numeric[] := '{}'; a numeric; b numeric;
begin
  for m in select regexp_matches(s, '\$?\s?(\d[\d,]*\.?\d*)\s*(million|billion|%)?\s*(?:to|-|–|and)\s*\$?\s?(\d[\d,]*\.?\d*)\s*(million|billion|%)?', 'gi') loop
    begin a := replace(m[1], ',', '')::numeric; b := replace(m[3], ',', '')::numeric; exception when others then continue; end;
    if b < a or b > a * 3 then continue; end if;
    v := v || a || b;
    exit when array_length(v,1) >= 4;
  end loop;
  return v;
end $function$;
