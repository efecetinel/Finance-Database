CREATE OR REPLACE FUNCTION public.bist_mali_fire(p_n integer DEFAULT 100, p_tickers text[] DEFAULT NULL::text[])
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare k text; r record; n int := 0;
begin
  select value into k from runner_settings where key='eodhd_api_key';
  for r in select symbol_id, ticker from bist_mali_ham where durum in ('bekliyor','tekrar') and (p_tickers is null or ticker = any(p_tickers)) order by symbol_id limit p_n loop
    update bist_mali_ham set req_id = net.http_get('https://eodhd.com/api/fundamentals/'||r.ticker
      ||'?filter=Financials::Balance_Sheet,Financials::Income_Statement,Financials::Cash_Flow&fmt=json&api_token='||k, timeout_milliseconds=>90000),
      fired_at=now(), durum='gonderildi', hata=null where symbol_id=r.symbol_id;
    n := n + 1;
  end loop;
  return n;
end $function$;
