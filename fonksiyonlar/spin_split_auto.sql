CREATE OR REPLACE FUNCTION public.spin_split_auto(p_symbol bigint)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare e record; r float8; nid bigint; s record; n int := 0; ncode text;
begin
  select * into s from symbols where id=p_symbol;
  for e in select * from corp_splits where symbol_id=p_symbol and kind='spin-off' and in_price order by date desc loop
    select ((select close*adj_factor from daily_bars where symbol_id=p_symbol and date>=e.date order by date limit 1) /
            nullif((select close*adj_factor from daily_bars where symbol_id=p_symbol and date<e.date order by date desc limit 1),0) - 1)
      into r;
    if r is null or abs(r) <= 0.10 then continue; end if;
    ncode := s.code || '_pre' || to_char(e.date,'YYYY');
    insert into symbols(code, exchange, name, market, type, currency, is_delisted, extra)
    values (ncode, s.exchange, coalesce(s.name,'') || ' (spin-off öncesi)', s.market, s.type, s.currency, true,
            jsonb_build_object('spin_off', jsonb_build_object('date', e.date, 'devam', s.code, 'oran', e.ratio, 'getiri', round(r::numeric,4))))
    on conflict (code, exchange) do update set extra = excluded.extra returning id into nid;
    -- 2026-11-12: seri yeniden indirildiyse _pre sembolünde aynı günler zaten var; çakışanlar yeni indirilenle değiştirilir
    delete from daily_bars d where d.symbol_id=nid and d.date in (select date from daily_bars where symbol_id=p_symbol and date < e.date);
    update daily_bars set symbol_id=nid where symbol_id=p_symbol and date < e.date;
    delete from corp_divs d where d.symbol_id=nid and exists (select 1 from corp_divs x where x.symbol_id=p_symbol and x.date=d.date and x.date < e.date);
    update corp_divs set symbol_id=nid where symbol_id=p_symbol and date < e.date;
    delete from corp_splits d where d.symbol_id=nid and exists (select 1 from corp_splits x where x.symbol_id=p_symbol and x.date=d.date and x.date < e.date);
    update corp_splits set symbol_id=nid where symbol_id=p_symbol and date < e.date;
    delete from corp_splits where symbol_id=p_symbol and date=e.date;
    update symbols set extra = coalesce(extra,'{}'::jsonb) || jsonb_build_object('spin_off', jsonb_build_object('date', e.date, 'onceki', ncode)) where id=p_symbol;
    if not exists (select 1 from sp500_periods where symbol_id=nid) then
      insert into sp500_periods select rid, ticker, ncode, nid, date_from, e.date - 1, 'spin-off: seri bölündü'
        from sp500_periods where symbol_id=p_symbol and date_from < e.date;
    end if;
    update sp500_periods set date_from = e.date, kural='spin-off: seri bölündü' where symbol_id=p_symbol and date_from < e.date and coalesce(date_to,'2999-01-01') >= e.date;
    delete from sp500_periods where symbol_id=p_symbol and date_to < e.date;
    insert into load_batches(symbol_id, batch, processed_at) select nid, batch, now() from load_batches where symbol_id=p_symbol on conflict do nothing;
    perform adj_compute(nid); perform dq_run_all(nid::int);
    perform adj_compute(p_symbol);
    n := n + 1;
  end loop;
  return n;
end $function$;
