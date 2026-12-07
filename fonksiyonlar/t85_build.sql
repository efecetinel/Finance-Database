CREATE OR REPLACE FUNCTION public.t85_build(p_thr numeric)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
-- Test 85 motoru. Sinyal: (C/SMA50-1)/(ATR14/C) >= p_thr (ATR Wilder). Giriş +1 açılış, çıkış +21 kapanış; pozisyon açıkken yeni giriş yok.
declare s record; d date[]; o float8[]; h float8[]; l float8[]; c float8[]; n int; i int; j int; k int;
  atr float8; sma float8; tr float8; m float8; busy_until int; mx float8; cnt int := 0;
begin
  perform set_config('statement_timeout','0',true);
  delete from t85_trades where thr=p_thr;
  for s in select distinct symbol_id from sp500_periods loop
    select array_agg(date order by date), array_agg(open*adj_factor order by date), array_agg(high*adj_factor order by date),
           array_agg(low*adj_factor order by date), array_agg(close*adj_factor order by date)
      into d,o,h,l,c from daily_bars where symbol_id=s.symbol_id and close>0 and adj_factor>0;
    n := coalesce(array_length(d,1),0);
    if n < 80 then continue; end if;
    atr := null; busy_until := 0;
    for i in 2..n loop
      tr := greatest(h[i]-l[i], abs(h[i]-c[i-1]), abs(l[i]-c[i-1]));
      if i <= 15 then atr := coalesce(atr,0) + tr/14.0; continue; end if;
      atr := (atr*13 + tr)/14.0;
      if i < 50 or i <= busy_until or i+1 > n then continue; end if;
      select avg(x) into sma from unnest(c[i-49:i]) x;
      if atr <= 0 or sma <= 0 then continue; end if;
      m := (c[i]/sma - 1) / (atr/c[i]);
      if m < p_thr then continue; end if;
      if not exists (select 1 from sp500_periods p where p.symbol_id=s.symbol_id and p.date_from<=d[i] and coalesce(p.date_to,'2100-01-01')>=d[i]) then continue; end if;
      k := least(i+21, n);
      select max(abs(c[t]/c[t-1]-1)) into mx from generate_series(i+1, k) t;
      insert into t85_trades values (p_thr, s.symbol_id, d[i], m, d[i+1], o[i+1],
        d[least(i+5,n)], c[least(i+5,n)], d[least(i+10,n)], c[least(i+10,n)], d[k], c[k], k-i, mx);
      cnt := cnt+1; busy_until := k;
    end loop;
  end loop;
  return cnt;
end $function$;
