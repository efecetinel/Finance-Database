CREATE OR REPLACE FUNCTION public.corp_split_fix_apply(p_symbol bigint)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare r record; k int := 0;
begin
  for r in select * from corp_split_fix where symbol_id = p_symbol loop
    if r.eodhd_date is not null then delete from corp_splits where symbol_id = p_symbol and date = r.eodhd_date; end if;
    insert into corp_splits(symbol_id, date, ratio, factor, kind) values (p_symbol, r.date, r.ratio, r.factor, 'split')
      on conflict (symbol_id, date) do update set ratio = excluded.ratio, factor = excluded.factor;
    k := k + 1;
  end loop;
  return k;
end $function$;
