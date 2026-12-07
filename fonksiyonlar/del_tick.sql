CREATE OR REPLACE FUNCTION public.del_tick()
 RETURNS integer
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
declare ids bigint[]; t text;
begin
  select array_agg(id) into ids from (select id from del_cand where not done order by id limit 200 for update skip locked) x;
  if ids is null then perform cron.unschedule(jobname) from cron.job where jobname like 'del-q%'; return 0; end if;
  insert into bk_daily_bars select * from daily_bars where symbol_id = any(ids);
  insert into bk_corp_splits select * from corp_splits where symbol_id = any(ids);
  insert into bk_corp_divs select * from corp_divs where symbol_id = any(ids);
  insert into bk_symbols select * from symbols where id = any(ids);
  foreach t in array array['daily_bars','minute_bars','events','data_loads','samples','fund_snapshot','shares_history','fin_q','eps_hist','dq_flags','symbol_range','symbol_stats','corp_splits','corp_divs','load_batches','corp_split_fix'] loop
    execute format('delete from %I where symbol_id = any($1)', t) using ids;
  end loop;
  delete from symbols where id = any(ids);
  update del_cand set done=true where id = any(ids);
  return array_length(ids,1);
end $function$;
