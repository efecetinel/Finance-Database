CREATE OR REPLACE FUNCTION public.eu_hacim_yeniden()
 RETURNS void
 LANGUAGE plpgsql
AS $function$
begin
  perform eu_qa_hacim_kur();
  perform eu_buyukluk_kur();
end $function$;
