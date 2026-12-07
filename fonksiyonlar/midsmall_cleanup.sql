CREATE OR REPLACE FUNCTION public.midsmall_cleanup()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  perform set_config('statement_timeout','0',true);
  delete from daily_bars b using symbols s where s.id=b.symbol_id and s.extra->>'aday'='midsmall';
  delete from symbol_range r using symbols s where s.id=r.symbol_id and s.extra->>'aday'='midsmall' and (r.last_date < '2003-09-10' or r.n_bars=0 or r.last_date is null);
  delete from symbols s where s.extra->>'aday'='midsmall' and not exists (select 1 from symbol_range r where r.symbol_id=s.id)
    and not exists (select 1 from monthly_nv m where m.symbol_id=s.id);
  delete from jobs where kind='daily_hist' and (params->>'from')='2003-01-01';
  insert into data_loads(table_name, source, row_count) values ('daily_bars', 'midsmall_cleanup: aday günlük barları silindi (Efe onayı 2026-11-04)', 0);
end $function$;
