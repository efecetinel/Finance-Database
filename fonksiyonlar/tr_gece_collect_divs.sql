CREATE OR REPLACE FUNCTION public.tr_gece_collect_divs()
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
declare r record; b jsonb; e jsonb; n_yeni int := 0; n_cevap int := 0; aff bigint[] := '{}';
begin
  for r in select f.req_id, f.symbol_id, h.status_code, h.content
           from tr_fetch f join net._http_response h on h.id = f.req_id and h.created >= f.fired_at - interval '2 minutes'
           where f.kind = 'divs' and f.fired_at >= now() - interval '6 hours' and f.status in ('gönderildi','bitti') and f.err is null and h.status_code = 200 loop
    begin
      b := r.content::jsonb; n_cevap := n_cevap + 1;
      if jsonb_typeof(b) = 'array' then
        for e in select * from jsonb_array_elements(b) loop
          if e->>'date' ~ '^\d{4}-\d{2}-\d{2}' and coalesce((e->>'value')::float8, 0) > 0
             and not exists (select 1 from corp_divs c where c.symbol_id = r.symbol_id and c.date = (e->>'date')::date) then
            insert into corp_divs(symbol_id, date, value, adj_value, currency, pay_date)
            values (r.symbol_id, (e->>'date')::date, coalesce((e->>'unadjustedValue')::float8, (e->>'value')::float8), (e->>'value')::float8, e->>'currency',
                    case when e->>'paymentDate' ~ '^\d{4}-\d{2}-\d{2}' then (e->>'paymentDate')::date end);
            aff := array_append(aff, r.symbol_id); n_yeni := n_yeni + 1;
          end if;
        end loop;
      end if;
      update tr_fetch set status = 'bitti', err = 'divs_islendi' where req_id = r.req_id;
    exception when others then
      update tr_fetch set status = 'hata', err = left(sqlerrm, 200) where req_id = r.req_id;
    end;
  end loop;
  for r in select distinct unnest(aff) sid loop
    begin perform adj_compute(r.sid);
    exception when others then
      insert into veri_log(kapsam, symbol_id, sorun, islem, durum) values ('TR', r.sid, 'gece işi: temettü sonrası adj_compute hata verdi', left(sqlerrm,300), 'acik');
    end;
  end loop;
  if n_yeni > 0 then
    insert into veri_log(kapsam, sorun, islem, gerekce, durum, kanit)
    values ('TR', 'Yeni temettü kaydı (gece işi)', n_yeni||' temettü corp_divs''e eklendi, '||coalesce(array_length(aff,1),0)||' kayıt için adj_compute çalıştı', 'Otomatik (EODHD).', 'bitti',
            jsonb_build_object('hisseler', (select jsonb_agg(distinct s.code) from symbols s where s.id = any(aff))));
  end if;
  return jsonb_build_object('cevap', n_cevap, 'yeni_temettu', n_yeni);
end $function$;
