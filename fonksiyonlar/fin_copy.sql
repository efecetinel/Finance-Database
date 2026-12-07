CREATE OR REPLACE FUNCTION public.fin_copy(p_src bigint, p_dst bigint, p_to date)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare n int;
begin
  insert into fin_q select p_dst, q.freq, q.period, q.filing_date, q.filing_src, q.currency, q.revenue, q.gross_profit, q.op_income, q.ebitda, q.net_income, q.total_assets, q.total_liab, q.equity, q.cash, q.total_debt, q.shares_bs, q.cfo, q.capex, q.fcf
    from fin_q q where q.symbol_id=p_src and q.period < p_to on conflict (symbol_id,freq,period) do update set filing_date=excluded.filing_date, filing_src=excluded.filing_src, revenue=excluded.revenue, net_income=excluded.net_income, total_assets=excluded.total_assets, equity=excluded.equity, cfo=excluded.cfo;
  get diagnostics n = row_count;
  insert into eps_hist select p_dst, e.period, e.report_date, e.timing, e.eps_actual, e.eps_estimate, e.surprise_pct from eps_hist e where e.symbol_id=p_src and e.period < p_to on conflict do nothing;
  insert into shares_history select p_dst, h.date, h.shares from shares_history h where h.symbol_id=p_src and h.date < p_to on conflict do nothing;
  insert into fund_snapshot(symbol_id, sector, industry, gic_sector, gic_industry, is_delisted, cik, isin, cusip, fiscal_year_end, name, loaded_at)
    select p_dst, f.sector, f.industry, f.gic_sector, f.gic_industry, true, f.cik, f.isin, f.cusip, f.fiscal_year_end, f.name, now() from fund_snapshot f where f.symbol_id=p_src
    on conflict (symbol_id) do update set cik=coalesce(fund_snapshot.cik, excluded.cik);
  update symbols set extra = extra || jsonb_build_object('bilanco_kaynagi', (select code from symbols where id=p_src)) where id=p_dst;
  return n;
end $function$;
