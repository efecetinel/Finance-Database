CREATE OR REPLACE FUNCTION public.sb_baslat()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
-- 11 Aralık 2026: EODHD EOD+Intraday paketinde fundamentals yok (403) → BIST piyasa değeri EODHD'den çekilmez; yalnız ABD (Sharadar) kuyruğa girer.
declare v_n int;
begin
  insert into public.sirket_bilgi_istek(pazar,code,durum,deneme) values('US','*','bekliyor',0)
  on conflict (pazar,code) do update set durum='bekliyor', deneme=0, hata=null, req=null;
  get diagnostics v_n = row_count; return v_n;
end $function$;
