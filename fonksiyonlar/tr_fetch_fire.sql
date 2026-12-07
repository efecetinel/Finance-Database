CREATE OR REPLACE FUNCTION public.tr_fetch_fire(p_kind text, p_ids bigint[], p_from text DEFAULT '2010-01-01'::text)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare k text; s record; rid bigint; n int := 0; u text;
begin
  select value into k from runner_settings where key='eodhd_api_key';
  if not eodhd_reserve(coalesce(array_length(p_ids,1),0)) then raise exception 'EODHD günlük kota dolu'; end if;
  for s in select id, code, exchange from symbols where id = any(p_ids) loop
    if p_kind='eod' then u := format('https://eodhd.com/api/eod/%s.%s?from=%s&fmt=json&api_token=%s', s.code, s.exchange, p_from, k);
    elsif p_kind='splits' then u := format('https://eodhd.com/api/splits/%s.%s?from=%s&fmt=json&api_token=%s', s.code, s.exchange, p_from, k);
    elsif p_kind='divs' then u := format('https://eodhd.com/api/div/%s.%s?from=%s&fmt=json&api_token=%s', s.code, s.exchange, p_from, k);
    end if;
    rid := net.http_get(url := u, timeout_milliseconds := 120000);
    insert into tr_fetch(req_id, symbol_id, kind) values (rid, s.id, p_kind)
    on conflict (req_id) do update set symbol_id = excluded.symbol_id, kind = excluded.kind, fired_at = now(), status = 'gönderildi', n = null, err = null;
    n := n + 1;
  end loop;
  return n;
end $function$;
