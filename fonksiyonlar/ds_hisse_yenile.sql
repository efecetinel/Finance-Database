CREATE OR REPLACE FUNCTION public.ds_hisse_yenile(v bigint)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
begin
  perform public.yonetim_sil('ds_ham', format('permaticker=%s', v));
  return ds_hisse(v);
end $function$;
