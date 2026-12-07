CREATE OR REPLACE FUNCTION public.prune_illiquid(p_symbol_id bigint, p_min numeric DEFAULT 1000000)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare mx numeric;
begin
  if not exists (select 1 from symbols where id=p_symbol_id and exchange='US' and type='hisse') then return false; end if;
  select max(m) into mx from (
    select percentile_cont(0.5) within group (order by adj_close::numeric * volume) m
    from daily_bars where symbol_id = p_symbol_id group by date_trunc('month', date)) t;
  if mx is null or mx >= p_min then return false; end if;
  delete from daily_bars where symbol_id = p_symbol_id;
  update symbols set extra = coalesce(extra,'{}'::jsonb) || jsonb_build_object('illiquid', true, 'max_month_median_dollar_vol', round(mx)) where id = p_symbol_id;
  insert into data_loads(table_name, source, symbol_id, row_count) values ('daily_bars', 'prune_illiquid', p_symbol_id, 0);
  return true;
end $function$;
