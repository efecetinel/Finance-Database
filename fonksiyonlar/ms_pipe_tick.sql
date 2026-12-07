CREATE OR REPLACE FUNCTION public.ms_pipe_tick(p_prev text)
 RETURNS text
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
declare st text;
begin
  if exists (select 1 from rank_q where not done) then perform rank_tick(); return 'rank'; end if;
  select value into st from runner_settings where key='ms_pipe_state';
  if coalesce(st,'') <> 'cikis_done' then
    execute format('update universe_ms2 u set cikis=p.cikis from %I p where p.year=u.year and p.symbol_id=u.symbol_id', p_prev);
    execute format($q$update universe_ms2 u set cikis=(select min(b.date) from daily_bars b where b.symbol_id=u.symbol_id and b.date>u.rank_date and b.date<=u.rank_date+400
       and b.close*coalesce((select exp(sum(ln(s.factor))) from corp_splits s where s.symbol_id=u.symbol_id and s.kind='split' and not s.in_price and s.factor>0 and s.date>b.date),1) < 0.10)
      where not exists (select 1 from %I p where p.year=u.year and p.symbol_id=u.symbol_id)$q$, p_prev);
    perform ms_ghost_exit(); perform ms_splice_exit();
    insert into runner_settings(key,value,updated_at) values ('ms_pipe_state','cikis_done',now()) on conflict (key) do update set value='cikis_done', updated_at=now();
    update runner_settings set value='0' where key='ms_mret_done';
    return 'cikis';
  end if;
  if exists (select 1 from runner_settings where key='ms_mret_done' and value='0') then perform ms_mret_once(); return 'mret'; end if;
  perform cron.unschedule('ms-pipe');
  update runner_settings set value='bitti' where key='ms_pipe_state';
  return 'bitti';
end $function$;
