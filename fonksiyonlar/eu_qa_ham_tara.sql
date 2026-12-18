CREATE OR REPLACE FUNCTION public.eu_qa_ham_tara()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare n int;
begin
  insert into public.eu_qa_sicrama(symbol_id, date, pc, c, oran, tur)
  select symbol_id, date, pc, close, close/pc, 'ham'
  from (select b.symbol_id, b.date, b.close, lag(b.close) over (partition by b.symbol_id order by b.date) pc
        from public.daily_bars b join public.symbols s on s.id=b.symbol_id where s.market in ('UK hisse','Avrupa hisse')) x
  where pc > 0 and (close/pc > 1.5 or close/pc < 1/1.5);
  get diagnostics n = row_count; return n;
end $function$;
