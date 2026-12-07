CREATE OR REPLACE FUNCTION public.ingest_fin_core(p_symbol_id bigint, p_data jsonb)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare g jsonb := coalesce(p_data->'General','{}'); fin jsonb := coalesce(p_data->'Financials','{}'); n int := 0; fr text; fk text;
begin
  perform ingest_fund_raw(p_symbol_id, p_data);
  update fund_snapshot set cik=nullif(g->>'CIK',''), isin=nullif(g->>'ISIN',''), cusip=nullif(g->>'CUSIP',''),
    fiscal_year_end=nullif(g->>'FiscalYearEnd',''), name=g->>'Name' where symbol_id=p_symbol_id;
  delete from fin_q where symbol_id=p_symbol_id;
  foreach fr in array array['q','y'] loop
    fk := case fr when 'q' then 'quarterly' else 'yearly' end;
    insert into fin_q(symbol_id,freq,period,filing_date,filing_src,currency,revenue,gross_profit,op_income,ebitda,net_income,
      total_assets,total_liab,equity,cash,total_debt,shares_bs,cfo,capex,fcf)
    select p_symbol_id, fr, k::date,
      coalesce(nullif(i->>'filing_date',''), nullif(b->>'filing_date',''), nullif(c->>'filing_date',''))::date,
      case when coalesce(i->>'filing_date',b->>'filing_date',c->>'filing_date','') <> '' then 'eodhd' end,
      coalesce(i->>'currency_symbol', b->>'currency_symbol'),
      f8(i->>'totalRevenue'), f8(i->>'grossProfit'), f8(i->>'operatingIncome'), f8(i->>'ebitda'), f8(i->>'netIncome'),
      f8(b->>'totalAssets'), f8(b->>'totalLiab'), f8(b->>'totalStockholderEquity'), coalesce(f8(b->>'cashAndShortTermInvestments'), f8(b->>'cash')),
      f8(b->>'shortLongTermDebtTotal'), f8(b->>'commonStockSharesOutstanding'),
      f8(c->>'totalCashFromOperatingActivities'), f8(c->>'capitalExpenditures'), f8(c->>'freeCashFlow')
    from (select k from jsonb_object_keys(coalesce(fin->'Income_Statement'->fk,'{}')) k
          union select k from jsonb_object_keys(coalesce(fin->'Balance_Sheet'->fk,'{}')) k
          union select k from jsonb_object_keys(coalesce(fin->'Cash_Flow'->fk,'{}')) k) ks,
      lateral (select fin->'Income_Statement'->fk->ks.k i, fin->'Balance_Sheet'->fk->ks.k b, fin->'Cash_Flow'->fk->ks.k c) x
    where k ~ '^\d{4}-\d{2}-\d{2}$' and k >= '1999-01-01';
  end loop;
  get diagnostics n = row_count;
  delete from eps_hist where symbol_id=p_symbol_id;
  insert into eps_hist(symbol_id,period,report_date,timing,eps_actual,eps_estimate,surprise_pct)
  select p_symbol_id, k::date, nullif(v->>'reportDate','')::date, v->>'beforeAfterMarket', f8(v->>'epsActual'), f8(v->>'epsEstimate'), f8(v->>'surprisePercent')
  from jsonb_each(coalesce(p_data->'Earnings'->'History','{}')) e(k,v) where k ~ '^\d{4}-\d{2}-\d{2}$' and k >= '1999-01-01';
  return n;
end $function$;
