CREATE OR REPLACE FUNCTION public.dq_symbols()
 RETURNS jsonb
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
  select coalesce(jsonb_agg(x order by x->>'code'),'[]'::jsonb) from (
    select jsonb_build_object('id',s.id,'code',s.code||'.'||s.exchange,'name',s.name,'market',s.market,
      'universes', array_remove(array[
        case when s.market='Endeks' or s.code='SPY' then 'Endeks' end,
        case when exists (select 1 from sp500_periods p where p.symbol_id=s.id) then 'S&P 500' end,
        case when exists (select 1 from ms_members m where m.symbol_id=s.id and m.cluster='mid') then 'US mid cap' end,
        case when exists (select 1 from ms_members m where m.symbol_id=s.id and m.cluster='small') then 'US small cap' end,
        case when s.market='BIST hisse' then 'BIST' end,
        case when s.market='FX' then 'FX' end], null),
      'sp', (select jsonb_agg(jsonb_build_object('from',p.date_from,'to',p.date_to) order by p.date_from) from sp500_periods p where p.symbol_id=s.id),
      'first',t.first_date,'last',t.last_date,'bars',coalesce(t.n_bars,0),'suspect',coalesce(t.suspect,0),'warn',coalesce(t.warn,0)) x
    from symbols s left join symbol_stats t on t.symbol_id=s.id
    -- Mid/small adaylarından yalnız yıllık listelere (ms_members) girenler; yardımcı sembollerden yalnız SPY
    where (coalesce(s.extra->>'aday','') <> 'midsmall' or exists (select 1 from ms_members m where m.symbol_id=s.id))
      and (s.extra->>'yardimci' is null or s.code='SPY')) q $function$;
