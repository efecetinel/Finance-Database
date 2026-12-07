CREATE OR REPLACE FUNCTION public.swing_build_splits()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
 SET statement_timeout TO '1800s'
AS $function$
declare n int;
begin
  truncate swing_splits;
  insert into swing_splits(symbol_id, split_date, ratio)
  select symbol_id, date, round((r / pr)::numeric, 4) from (
    select symbol_id, date, adj_close::float8 / close::float8 r, lag(adj_close::float8 / close::float8) over (partition by symbol_id order by date) pr
    from daily_bars where close > 0 and adj_close > 0) x
  where pr > 0 and abs(ln(r / pr)) > ln(1.25);
  get diagnostics n = row_count;
  return jsonb_build_object('splits', n);
end $function$;
