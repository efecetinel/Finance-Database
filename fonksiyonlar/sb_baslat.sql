CREATE OR REPLACE FUNCTION public.sb_baslat()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare v_n int;
begin
  insert into public.sirket_bilgi_istek(pazar,code,durum,deneme)
  select 'US','*','bekliyor',0 union all select 'TR',code,'bekliyor',0 from public.sirket_bilgi where pazar='TR'
  on conflict (pazar,code) do update set durum='bekliyor', deneme=0, hata=null, req=null;
  get diagnostics v_n = row_count; return v_n;
end $function$;
