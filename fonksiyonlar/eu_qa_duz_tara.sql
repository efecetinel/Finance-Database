CREATE OR REPLACE FUNCTION public.eu_qa_duz_tara()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare n int;
begin
  insert into public.eu_qa_sicrama(symbol_id, date, pc, c, oran, tur)
  select symbol_id, date, pa, a, a/pa, 'duz'
  from (select b.symbol_id, b.date, b.close*b.adj_factor a, lag(b.close*b.adj_factor) over (partition by b.symbol_id order by b.date) pa
        from public.daily_bars b join public.symbols s on s.id=b.symbol_id
        where s.market in ('UK hisse','Avrupa hisse') and coalesce((s.extra->>'evren')::boolean, true)) x
  where pa > 0 and (a/pa > 1.5 or a/pa < 0.5);
  get diagnostics n = row_count; return n;
end $function$;
