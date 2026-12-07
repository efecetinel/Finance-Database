CREATE OR REPLACE FUNCTION public.atr_mult_at(p_symbol bigint, p_date date)
 RETURNS double precision
 LANGUAGE plpgsql
 STABLE
AS $function$
-- (C/SMA50-1)/(ATR14/C), ATR Wilder; p_date kapanışında (düzeltilmiş fiyat). Test 88 sınıflaması için.
declare r record; pc float8; atr float8; n int := 0; tr float8; c float8; sma float8;
begin
  for r in select high*adj_factor h, low*adj_factor l, close*adj_factor c from daily_bars where symbol_id=p_symbol and date<=p_date and close>0 order by date loop
    n := n+1;
    if pc is not null then
      tr := greatest(r.h-r.l, abs(r.h-pc), abs(r.l-pc));
      if n <= 15 then atr := coalesce(atr,0) + tr/14.0; else atr := (atr*13+tr)/14.0; end if;
    end if;
    pc := r.c;
  end loop;
  if n < 50 or atr is null or atr<=0 then return null; end if;
  select avg(x.c) into sma from (select close*adj_factor c from daily_bars where symbol_id=p_symbol and date<=p_date and close>0 order by date desc limit 50) x;
  return (pc/sma-1)/(atr/pc);
end $function$;
