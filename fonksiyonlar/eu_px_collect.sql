CREATE OR REPLACE FUNCTION public.eu_px_collect(p_max integer DEFAULT 300)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
-- tradelab#56: gelen yanıtları daily_bars / corp_splits / corp_divs'e yazar (yalnız yeni satır; mevcut veriye dokunmaz).
declare r record; b jsonb; m int; n_ok int := 0; n_err int := 0; bugun date := current_date;
begin
  for r in select f.symbol_id, f.kind, f.req_id, h.status_code, h.content, h.timed_out, h.error_msg
           from public.eu_fetch f join net._http_response h on h.id = f.req_id and h.created >= f.fired_at - interval '2 minutes'
           where f.durum = 'gonderildi' limit p_max loop
    begin
      if r.status_code = 200 and r.content ~ '^\s*\[' then
        b := r.content::jsonb; m := 0;
        if r.kind = 'eod' then
          insert into public.daily_bars(symbol_id, date, open, high, low, close, adj_close, volume, split_factor, adj_factor, vol_factor)
          select r.symbol_id, (x->>'date')::date, (x->>'open')::float8, (x->>'high')::float8, (x->>'low')::float8, (x->>'close')::float8,
                 (x->>'adjusted_close')::float8, round(coalesce((x->>'volume')::numeric,0))::bigint, 1, 1, 1
          from jsonb_array_elements(b) x
          where x->>'date' ~ '^\d{4}-\d{2}-\d{2}$' and (x->>'date')::date <= bugun and extract(isodow from (x->>'date')::date) < 6
            and (x->>'close')::float8 > 0
          on conflict (symbol_id, date) do nothing;
          get diagnostics m = row_count;
          update public.symbols s set first_date = x.f, last_date = x.l
            from (select min(date) f, max(date) l from public.daily_bars where symbol_id = r.symbol_id) x where s.id = r.symbol_id;
        elsif r.kind = 'splits' then
          insert into public.corp_splits(symbol_id, date, ratio, factor, kind, vol_raw)
          select r.symbol_id, (e->>'date')::date, e->>'split',
                 split_part(e->>'split','/',1)::float8 / nullif(split_part(e->>'split','/',2)::float8,0), public.split_kind(e->>'split'), false
          from jsonb_array_elements(b) e
          where e->>'date' ~ '^\d{4}-\d{2}-\d{2}$' and e->>'split' ~ '^[0-9.]+/[0-9.]+$'
            and split_part(e->>'split','/',1)::float8 > 0 and split_part(e->>'split','/',2)::float8 > 0
          on conflict (symbol_id, date) do nothing;
          get diagnostics m = row_count;
        else
          insert into public.corp_divs(symbol_id, date, value, adj_value, currency, pay_date)
          select r.symbol_id, (e->>'date')::date, coalesce((e->>'unadjustedValue')::float8, (e->>'value')::float8), (e->>'value')::float8, e->>'currency',
                 case when e->>'paymentDate' ~ '^\d{4}-\d{2}-\d{2}$' then (e->>'paymentDate')::date end
          from jsonb_array_elements(b) e
          where e->>'date' ~ '^\d{4}-\d{2}-\d{2}$' and coalesce((e->>'value')::float8, 0) > 0
          on conflict (symbol_id, date) do nothing;
          get diagnostics m = row_count;
        end if;
        update public.eu_fetch set durum = 'bitti', n = m where symbol_id = r.symbol_id and kind = r.kind;
        update net._http_response set content = null where id = r.req_id;  -- işlenen ham yanıt yer kaplamasın
        n_ok := n_ok + 1;
      else
        update public.eu_fetch set durum = case when r.status_code in (429,500,502,503,504) or r.timed_out then 'tekrar' else 'hata' end,
          err = coalesce(r.status_code::text,'')||' '||left(coalesce(r.error_msg, r.content, ''),120)
          where symbol_id = r.symbol_id and kind = r.kind;
        n_err := n_err + 1;
      end if;
    exception when others then
      update public.eu_fetch set durum = 'hata', err = left(sqlerrm, 150) where symbol_id = r.symbol_id and kind = r.kind;
      n_err := n_err + 1;
    end;
  end loop;
  update public.eu_fetch f set durum = 'tekrar' where f.durum = 'gonderildi' and f.fired_at < now() - interval '30 minutes'
    and not exists (select 1 from net._http_response h where h.id = f.req_id);
  return jsonb_build_object('ok', n_ok, 'hata', n_err,
    'kalan', (select count(*) from public.eu_fetch where durum in ('bekliyor','tekrar','gonderildi')));
end $function$;
