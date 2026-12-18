CREATE OR REPLACE FUNCTION public.eu_px_fire(p_n integer DEFAULT 120)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
-- tradelab#56: kuyruktan p_n istek gönderir (eod / splits / divs, 2000-01-01'den). Hisse başı 1 çağrı.
declare k text; r record; n int := 0; u text;
begin
  select value into k from public.runner_settings where key='eodhd_api_key';
  for r in select f.symbol_id, f.kind, s.code, s.exchange from public.eu_fetch f join public.symbols s on s.id=f.symbol_id
           where f.durum in ('bekliyor','tekrar') order by (f.kind='eod') desc, f.symbol_id limit p_n loop
    u := format('https://eodhd.com/api/%s/%s.%s?from=2000-01-01&fmt=json&api_token=%s',
                case r.kind when 'eod' then 'eod' when 'splits' then 'splits' else 'div' end, r.code, r.exchange, k);
    update public.eu_fetch set req_id = net.http_get(url := u, timeout_milliseconds := 120000), fired_at = now(), durum = 'gonderildi', err = null
      where symbol_id = r.symbol_id and kind = r.kind;
    n := n + 1;
  end loop;
  return n;
end $function$;
