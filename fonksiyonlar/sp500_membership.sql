CREATE OR REPLACE FUNCTION public.sp500_membership()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select coalesce(jsonb_agg(x order by x->>'ticker', x->>'from'),'[]'::jsonb) from (
    select jsonb_build_object('ticker',p.ticker,'symbol_id',s.id,'code',s.code,'name',s.name,'from',p.date_from,'to',p.date_to,'bars',coalesce(t.n_bars,0)) x
    from sp500_periods p join symbols s on s.id=p.symbol_id left join symbol_stats t on t.symbol_id=s.id
    union all
    select jsonb_build_object('ticker',m.ticker,'symbol_id',null,'code',null,'name',null,'from',m.start_date,'to',m.end_date,'bars',0)
    from sp500_match m where not exists (select 1 from sp500_periods p where p.rid=m.rid)) q $function$;
