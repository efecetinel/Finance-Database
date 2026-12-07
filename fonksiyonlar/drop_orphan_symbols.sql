CREATE OR REPLACE FUNCTION public.drop_orphan_symbols()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
-- keep_symbols.why boş olan (hiçbir evrene ait olmayan) sembolleri siler; barları daily_bars_deleted'a yedeklenir.
declare n int;
begin
  perform set_config('statement_timeout','0',true);
  create temp table _x on commit drop as select id from keep_symbols where why is null;
  insert into daily_bars_deleted select b.symbol_id,b.date,b.open,b.high,b.low,b.close,b.adj_close,b.volume,b.split_factor,b.adj_factor,b.vol_factor,now(),'sembol hiçbir evrende kalmadı (veri kalitesi elemesi)'
    from daily_bars b where b.symbol_id in (select id from _x);
  delete from samples where symbol_id in (select id from _x);
  delete from fin_q where symbol_id in (select id from _x);
  delete from eps_hist where symbol_id in (select id from _x);
  delete from corp_split_fix where symbol_id in (select id from _x);
  delete from monthly_nv where symbol_id in (select id from _x);
  delete from ms_rank where symbol_id in (select id from _x);
  delete from spike_bars where symbol_id in (select id from _x);
  delete from _dq_queue where symbol_id in (select id from _x);
  delete from jobs where (params->>'symbol_id')::bigint in (select id from _x);
  delete from symbols where id in (select id from _x);
  get diagnostics n = row_count;
  return n;
end $function$;
