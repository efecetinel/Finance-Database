CREATE OR REPLACE FUNCTION public.eu_sicrama_onar_hepsi()
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
declare r record; n int := 0; t int := 0;
begin
  for r in select distinct symbol_id from public.eu_qa_sicrama where abs(abs(ln(oran)) - ln(100)) < 0.25 loop
    t := t + public.eu_sicrama_onar(r.symbol_id); n := n + 1;
  end loop;
  return jsonb_build_object('hisse', n, 'onarim', t);
end $function$;
