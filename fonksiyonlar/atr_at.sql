CREATE OR REPLACE FUNCTION public.atr_at(p_symbol bigint, p_date date)
 RETURNS double precision
 LANGUAGE plpgsql
 STABLE
AS $function$
-- ATR14 (Wilder), p_date kapanışında, düzeltilmiş fiyat; son 400 gün üzerinden ısınma.
declare r record; pc float8; atr float8; n int := 0; tr float8;
begin
  for r in select high*adj_factor h, low*adj_factor l, close*adj_factor c from daily_bars where symbol_id=p_symbol and date<=p_date and date>p_date-600 and close>0 order by date loop
    n := n+1;
    if pc is not null then tr := greatest(r.h-r.l, abs(r.h-pc), abs(r.l-pc));
      if n <= 15 then atr := coalesce(atr,0) + tr/14.0; else atr := (atr*13+tr)/14.0; end if; end if;
    pc := r.c;
  end loop;
  return case when n >= 30 then atr end;
end $function$;
