CREATE OR REPLACE FUNCTION public.eu_fund_fire(p_n integer DEFAULT 100)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
-- Kart tradelab#56: Avrupa adaylarının EODHD fundamentals isteğini gönderir (hisse başı 10 çağrı). Geçici iş.
declare k text; n int := 0; r record;
begin
  select value into k from public.runner_settings where key='eodhd_api_key';
  for r in select ticker from public.eu_aday where durum in ('bekliyor','tekrar') order by ticker limit p_n loop
    update public.eu_aday set req_id = net.http_get('https://eodhd.com/api/fundamentals/'||r.ticker
      ||'?filter=General::Code,General::Name,General::ISIN,General::CountryISO,General::Type,General::Sector,General::Industry,General::GicSector,General::GicIndustry,General::CurrencyCode,General::IPODate,General::IsDelisted,Earnings::History,outstandingShares&fmt=json&api_token='||k,
      timeout_milliseconds => 60000),
      fired_at = now(), durum = 'gonderildi', hata = null
    where ticker = r.ticker;
    n := n + 1;
  end loop;
  return n;
end $function$;
