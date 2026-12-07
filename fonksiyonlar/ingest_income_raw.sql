CREATE OR REPLACE FUNCTION public.ingest_income_raw(p_symbol_id bigint, p_data jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  insert into income_q(symbol_id, date, filing_date, revenue, net_income, op_income, currency)
  select p_symbol_id, (v->>'date')::date,
    case when v->>'filing_date' ~ '^\d{4}-\d{2}-\d{2}' then (v->>'filing_date')::date end,
    case when v->>'totalRevenue' ~ '^-?[0-9.]+([eE][-+]?[0-9]+)?$' then (v->>'totalRevenue')::numeric end,
    case when v->>'netIncome' ~ '^-?[0-9.]+([eE][-+]?[0-9]+)?$' then (v->>'netIncome')::numeric end,
    case when v->>'operatingIncome' ~ '^-?[0-9.]+([eE][-+]?[0-9]+)?$' then (v->>'operatingIncome')::numeric end,
    v->>'currency_symbol'
  from jsonb_each(case when jsonb_typeof(p_data)='object' then p_data else '{}'::jsonb end) e(k, v)
  where jsonb_typeof(v)='object' and v->>'date' ~ '^\d{4}-\d{2}-\d{2}'
  on conflict (symbol_id, date) do update set filing_date=excluded.filing_date, revenue=excluded.revenue,
    net_income=excluded.net_income, op_income=excluded.op_income, currency=excluded.currency;
end $function$;
