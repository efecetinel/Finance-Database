CREATE OR REPLACE FUNCTION public.ds_yeniden_hazirla()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
-- tradelab #58: tam yeniden tarama için kuyruğu ve bugünkü çalışma kaydını sıfırlar
declare n int;
begin
  perform public.yonetim_sil('ds_calisma', $$gun=current_date$$);
  update ds_kuyruk set bitti=null where bitti is not null;
  get diagnostics n = row_count; return n;
end $function$;
