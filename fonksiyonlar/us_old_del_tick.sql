CREATE OR REPLACE FUNCTION public.us_old_del_tick()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare v_ids bigint[]; v_n int;
begin
  select array_agg(symbol_id) into v_ids from (select symbol_id from us_old_del_q where not done order by symbol_id limit 150) z;
  if v_ids is null then perform cron.unschedule('us-old-del'); return 0; end if;
  delete from daily_bars where symbol_id = any(v_ids);
  get diagnostics v_n = row_count;
  update us_old_del_q set done=true where symbol_id = any(v_ids);
  return v_n;
end $function$;
