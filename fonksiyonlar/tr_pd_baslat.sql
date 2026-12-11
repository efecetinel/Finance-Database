CREATE OR REPLACE FUNCTION public.tr_pd_baslat()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare v_n int;
begin
  insert into public.tr_pd_istek(code,durum,deneme) select code,'bekliyor',0 from public.sirket_bilgi where pazar='TR'
  on conflict (code) do update set durum='bekliyor', deneme=0, hata=null, req=null, veri_tarihi=null;
  get diagnostics v_n = row_count; return v_n;
end $function$;
