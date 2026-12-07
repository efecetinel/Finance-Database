CREATE OR REPLACE FUNCTION public.tv_fill(p_symbol bigint, p_t bigint[], p_o double precision[], p_h double precision[], p_l double precision[], p_c double precision[], p_v double precision[], p_split_adj boolean DEFAULT true, p_k double precision DEFAULT NULL::double precision, p_ref date DEFAULT NULL::date)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
-- TradingView (yalnız split düzeltmeli) barlarıyla EODHD'nin bayat (0 hacim) dönemini doldurur (Efe onayı 2026-11-08).
-- Ölçek: penceredeki TV ile bizim ham fiyatın 0 hacimli olmayan ortak günündeki oranı (yoksa pencereden sonraki ilk ortak gün);
-- pencere içindeki split'ler için o tarihten öncesi split oranıyla çarpılır. Hacim TV'den (split düzeltmeli, EODHD ile aynı ölçek).
declare d0 date; d1 date; ref date; k float8; del int; n int;
begin
  drop table if exists _tv; create temp table _tv as
    select (to_timestamp(t) at time zone 'UTC')::date d, o, h, l, c, v from unnest(p_t, p_o, p_h, p_l, p_c, p_v) x(t, o, h, l, c, v);
  select min(d), max(d) into d0, d1 from _tv;
  -- referans gün: TV'de ve bizde (hacimli) olan, pencere içindeki son gün ya da pencereden sonraki ilk gün
  select b.date, b.close / t.c into ref, k from daily_bars b join _tv t on t.d = b.date
    where b.symbol_id = p_symbol and coalesce(b.volume,0) > 0 order by b.date desc limit 1;
  if ref is null and p_k is not null then ref := p_ref; k := p_k; end if;
  if ref is null then raise exception 'ortak hacimli gün yok (%)', p_symbol; end if;
  with dd as (delete from daily_bars b using _tv t where b.symbol_id = p_symbol and b.date = t.d and coalesce(b.volume,0) = 0 returning b.*)
  insert into daily_bars_deleted select dd.*, now(), 'TradingView ile değiştirildi (bayat 0 hacim bar)' from dd;
  get diagnostics del = row_count;
  insert into daily_bars(symbol_id, date, open, high, low, close, adj_close, volume)
  select p_symbol, t.d, t.o*k*f.m, t.h*k*f.m, t.l*k*f.m, t.c*k*f.m, null, round(t.v)::bigint
  from _tv t cross join lateral (select coalesce(exp(sum(ln(c.factor))),1) m from corp_splits c where c.symbol_id = p_symbol and c.date > t.d and c.date <= ref and c.in_price and p_split_adj) f
  where not exists (select 1 from daily_bars b where b.symbol_id = p_symbol and b.date = t.d);
  get diagnostics n = row_count;
  insert into tv_fill_log(symbol_id, d0, d1, n, ref_date, k, deleted) values (p_symbol, d0, d1, n, ref, k, del);
  return format('eklendi %s, silindi %s, ref %s, k %s', n, del, ref, round(k::numeric,4));
end $function$;
