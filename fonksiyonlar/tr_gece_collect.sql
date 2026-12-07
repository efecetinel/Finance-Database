CREATE OR REPLACE FUNCTION public.tr_gece_collect(p_refire boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
AS $function$
declare r record; b jsonb; m int; e jsonb; n_ok int := 0; n_err int := 0; n_bar int := 0; n_split int := 0; n_tatil int := 0; n_re int := 0;
        bugun date := (now() at time zone 'Europe/Istanbul')::date; aff bigint[] := '{}'; d date; ids bigint[];
begin
  for r in select f.req_id, f.symbol_id, f.kind as k, h.status_code, h.content, h.error_msg, h.timed_out
           from tr_fetch f join net._http_response h on h.id = f.req_id and h.created >= f.fired_at - interval '2 minutes'
           where f.status='gönderildi' and f.fired_at >= now() - interval '6 hours' loop
    begin
      if r.status_code = 200 then
        b := r.content::jsonb; m := 0;
        if r.k = 'eod' and jsonb_typeof(b) = 'array' then
          insert into daily_bars as t (symbol_id, date, open, high, low, close, adj_close, volume, split_factor, adj_factor, vol_factor)
          select r.symbol_id, (x->>'date')::date, (x->>'open')::float8, (x->>'high')::float8, (x->>'low')::float8,
                 (x->>'close')::float8, (x->>'adjusted_close')::float8, round((x->>'volume')::numeric)::bigint, 1, 1, 1
          from jsonb_array_elements(b) x
          where jsonb_typeof(x)='object' and x->>'date' ~ '^\d{4}-\d{2}-\d{2}' and (x->>'date')::date <= bugun
            and extract(isodow from (x->>'date')::date) < 6 and (x->>'close')::float8 > 0
          on conflict (symbol_id, date) do update set open=excluded.open, high=excluded.high, low=excluded.low,
            close=excluded.close, adj_close=excluded.adj_close, volume=excluded.volume
            where (t.open, t.high, t.low, t.close, t.volume) is distinct from (excluded.open, excluded.high, excluded.low, excluded.close, excluded.volume);
          get diagnostics m = row_count;
          n_bar := n_bar + m;
          update symbols s set last_date = x.l from (select max(date) l from daily_bars where symbol_id = r.symbol_id) x
            where s.id = r.symbol_id and s.last_date is distinct from x.l;
        elsif r.k = 'splits' and jsonb_typeof(b) = 'array' then
          for e in select * from jsonb_array_elements(b) loop
            if e->>'date' ~ '^\d{4}-\d{2}-\d{2}' and e->>'split' like '%/%'
               and not exists (select 1 from corp_splits c where c.symbol_id = r.symbol_id and c.date = (e->>'date')::date) then
              insert into corp_splits(symbol_id, date, ratio, factor, kind, vol_raw)
              values (r.symbol_id, (e->>'date')::date, e->>'split',
                      split_part(e->>'split','/',1)::float8 / nullif(split_part(e->>'split','/',2)::float8,0), split_kind(e->>'split'), false);
              aff := array_append(aff, r.symbol_id); m := m + 1; n_split := n_split + 1;
              insert into veri_log(kapsam, symbol_id, date, sorun, islem, gerekce, durum, kanit)
              values ('TR', r.symbol_id, (e->>'date')::date, 'EODHD yeni split/bedelli kaydı (gece işi)', 'corp_splits''e eklendi, adj_compute çalıştırıldı',
                      'Otomatik. EODHD bedelli artırımları da split diye kaydedebiliyor; İş Yatırım/TradingView ile kontrol edilmeli.', 'kontrol', e);
            end if;
          end loop;
        end if;
        update tr_fetch set status='bitti', n=m where req_id = r.req_id;
        n_ok := n_ok + 1;
      else
        update tr_fetch set status='hata', err=coalesce(r.status_code::text,'')||' '||coalesce(left(r.error_msg,80),'')||case when r.timed_out then ' timeout' else '' end where req_id = r.req_id;
        n_err := n_err + 1;
      end if;
    exception when others then
      update tr_fetch set status='hata', err=left(sqlerrm,200) where req_id = r.req_id;
      n_err := n_err + 1;
    end;
  end loop;

  -- Yeni split kaydı olan hisselerde düzeltme katsayıları yeniden hesaplanır.
  for r in select distinct unnest(aff) sid loop
    begin perform adj_compute(r.sid);
    exception when others then
      insert into veri_log(kapsam, symbol_id, sorun, islem, durum) values ('TR', r.sid, 'gece işi: adj_compute hata verdi', left(sqlerrm,300), 'acik');
    end;
  end loop;

  -- Tatil sahte barı: son 7 günde barların en az %90'ı sıfır hacimliyse o gün silinir (EODHD tatillere bar yazıyor).
  for d in select b2.date from daily_bars b2 join symbols s on s.id=b2.symbol_id and s.market='BIST hisse'
           where b2.date >= bugun - 7 group by b2.date having count(*) >= 300 and avg((coalesce(b2.volume,0)=0)::int) >= 0.9 loop
    delete from daily_bars b3 using symbols s where s.id=b3.symbol_id and s.market='BIST hisse' and b3.date = d;
    get diagnostics m = row_count; n_tatil := n_tatil + m;
    insert into veri_log(kapsam, date, sorun, islem, gerekce, durum) values ('TR', d, 'Tatil sahte barı (gece işi)', m||' bar silindi', 'Barların ≥%90''ı sıfır hacimli.', 'bitti');
    update symbols s set last_date = x.l from (select symbol_id, max(date) l from daily_bars group by 1) x where s.id=x.symbol_id and s.market='BIST hisse' and s.last_date is distinct from x.l;
  end loop;

  -- 429 vb. hata alan istekler bir kez daha gönderilir (dakikada en çok 250).
  if p_refire then
    for r in select f.kind k, array_agg(distinct f.symbol_id) ids from tr_fetch f
             where f.fired_at >= now() - interval '2 hours' group by f.kind, f.symbol_id having bool_and(f.status='hata') loop
      null;
    end loop;
    for r in select k, array_agg(sid) ids from (
               select f.kind k, f.symbol_id sid, row_number() over (partition by f.kind order by f.symbol_id) rn
               from tr_fetch f where f.fired_at >= now() - interval '2 hours' group by f.kind, f.symbol_id having bool_and(f.status='hata')) z
             where rn <= 125 group by k loop
      n_re := n_re + tr_fetch_fire(r.k, r.ids, (current_date - case when r.k='splits' then 10 else 7 end)::text);
    end loop;
  end if;
  return jsonb_build_object('ok', n_ok, 'hata', n_err, 'bar', n_bar, 'yeni_split', n_split, 'tatil_silinen', n_tatil, 'yeniden', n_re,
    'son_gun', (select max(b4.date) from daily_bars b4 join symbols s on s.id=b4.symbol_id and s.market='BIST hisse' where b4.date >= bugun - 10));
end $function$;
