CREATE OR REPLACE FUNCTION public.adj_compute(p_symbol bigint)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare b record; sf float8 := 1; tf float8 := 1; vf float8 := 1; n int := 0;
begin
  perform splits_verify(p_symbol); perform split_realign(p_symbol); perform divs_verify(p_symbol);
  drop table if exists _adj; create temp table _adj(date date primary key, sf float8, tf float8, vf float8) on commit drop;
  for b in
    select d.date, d.close,
      coalesce((select exp(sum(ln(s.factor))) from corp_splits s where s.symbol_id=p_symbol and s.date > d.date and s.date <= d.next_date and s.kind='split' and s.in_price), 1) s_split,
      coalesce((select exp(sum(ln(s.factor))) from corp_splits s where s.symbol_id=p_symbol and s.date > d.date and s.date <= d.next_date and s.kind='split' and s.in_price and s.vol_raw), 1) s_vol,
      coalesce((select exp(sum(ln(s.factor))) from corp_splits s where s.symbol_id=p_symbol and s.date > d.date and s.date <= d.next_date and s.kind<>'split' and s.in_price), 1) s_spin,
      -- 2026-11-18: elle doğrulanmış düzeltmeler (corp_fix, gerekçe veri_log)
      coalesce((select exp(sum(ln(x.factor))) from corp_fix x where x.symbol_id=p_symbol and x.date > d.date and x.date <= d.next_date), 1) s_fix,
      coalesce((select sum(v.value) from corp_divs v where v.symbol_id=p_symbol and not v.ignored and v.date > d.date and v.date <= d.next_date), 0) d_next
    from (select date, close, lead(date) over (order by date) next_date from daily_bars where symbol_id=p_symbol) d
    order by d.date desc
  loop
    if b.s_split <> 1 then sf := sf / b.s_split; tf := tf / b.s_split; end if;
    if b.s_vol <> 1 then vf := vf * b.s_vol; end if;
    if b.s_spin <> 1 then tf := tf / b.s_spin; end if;
    if b.s_fix <> 1 then tf := tf / b.s_fix; end if;
    -- 2026-11-12: kapanışın yarısından büyük temettü fiyatla uyuşmuyor (katsayı eksiye düşüyordu, ör. WAST); uygulanmaz
    if b.d_next > 0 and b.close > 0 and b.d_next / b.close <= 0.5 then tf := tf * (1 - b.d_next / b.close); end if;
    insert into _adj values (b.date, sf, tf, vf);
    n := n + 1;
  end loop;
  update daily_bars d set split_factor = a.sf, adj_factor = a.tf, vol_factor = a.vf from _adj a where d.symbol_id=p_symbol and d.date=a.date;
  return n;
end $function$;
