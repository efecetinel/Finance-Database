CREATE OR REPLACE FUNCTION public.ingest_fund_raw(p_symbol_id bigint, p_data jsonb)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare g jsonb; h jsonb; os jsonb; n int := 0; v_upd date;
begin
  g := coalesce(p_data->'General', '{}'::jsonb);
  h := coalesce(p_data->'Highlights', '{}'::jsonb);
  os := coalesce(p_data->'outstandingShares'->'quarterly', '{}'::jsonb);
  v_upd := nullif(g->>'UpdatedAt','')::date;
  insert into fund_snapshot(symbol_id, mcap_base, mcap_base_date, shares_now, sector, industry, gic_sector, gic_industry, is_delisted, delisted_date, updated_at, loaded_at)
  values (p_symbol_id, nullif(h->>'MarketCapitalization','')::numeric,
    (select max(date) from daily_bars where symbol_id = p_symbol_id and date <= coalesce(v_upd, current_date)),
    nullif(p_data->'SharesStats'->>'SharesOutstanding','')::numeric,
    g->>'Sector', g->>'Industry', g->>'GicSector', g->>'GicIndustry',
    (g->>'IsDelisted')::boolean, nullif(g->>'DelistedDate','')::date, v_upd, now())
  on conflict (symbol_id) do update set mcap_base=excluded.mcap_base, mcap_base_date=excluded.mcap_base_date,
    shares_now=excluded.shares_now, sector=excluded.sector, industry=excluded.industry, gic_sector=excluded.gic_sector,
    gic_industry=excluded.gic_industry, is_delisted=excluded.is_delisted, delisted_date=excluded.delisted_date,
    updated_at=excluded.updated_at, loaded_at=now();
  if jsonb_typeof(os) = 'object' then
    insert into shares_history(symbol_id, date, shares)
    select p_symbol_id, (v->>'dateFormatted')::date, (v->>'shares')::numeric
    from jsonb_each(os) e(k, v)
    where v->>'dateFormatted' ~ '^\d{4}-\d{2}-\d{2}' and (v->>'shares')::numeric > 0
    on conflict (symbol_id, date) do update set shares = excluded.shares;
    get diagnostics n = row_count;
  end if;
  insert into data_loads(table_name, source, symbol_id, row_count) values ('fund_snapshot', 'eodhd:fundamentals', p_symbol_id, n);
  return n;
end $function$;
