CREATE OR REPLACE FUNCTION public.eu_qa_rapor()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
begin
  insert into public.eu_qa_yil
  select s.exchange, extract(year from b.date)::int, count(distinct b.symbol_id), count(*)
  from public.daily_bars b join public.symbols s on s.id=b.symbol_id
  where s.market in ('UK hisse','Avrupa hisse') and coalesce((s.extra->>'evren')::boolean, true)
  group by 1,2 on conflict (exchange, yil) do update set hisse=excluded.hisse, satir=excluded.satir;
  insert into public.eu_qa_getiri
  select symbol_id, y, max(a) filter (where rl=1) / nullif(max(a) filter (where rf=1),0) - 1, percentile_cont(0.5) within group (order by nom)
  from (select b.symbol_id, extract(year from b.date)::int y, b.close*b.adj_factor a, b.close*b.volume*coalesce(b.vol_factor,1)*coalesce(b.split_factor,1) nom,
               row_number() over (partition by b.symbol_id, extract(year from b.date) order by b.date) rf,
               row_number() over (partition by b.symbol_id, extract(year from b.date) order by b.date desc) rl
        from public.daily_bars b join public.symbols s on s.id=b.symbol_id
        where s.market in ('UK hisse','Avrupa hisse') and coalesce((s.extra->>'evren')::boolean, true)) x
  group by 1,2 on conflict (symbol_id, yil) do update set getiri=excluded.getiri, nom_med=excluded.nom_med;
  return 1;
end $function$;
