CREATE OR REPLACE FUNCTION public.eu_qa_gun_kur()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare n int;
begin
  insert into public.eu_qa_gun select s.exchange, b.date, count(*), count(*) filter (where coalesce(b.volume,0)=0)
  from public.daily_bars b join public.symbols s on s.id=b.symbol_id where s.market in ('UK hisse','Avrupa hisse')
  group by 1,2 on conflict (exchange, date) do update set n=excluded.n, n_sifir=excluded.n_sifir;
  get diagnostics n = row_count; return n;
end $function$;
