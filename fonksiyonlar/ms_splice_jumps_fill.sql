CREATE OR REPLACE FUNCTION public.ms_splice_jumps_fill()
 RETURNS void
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
begin
  insert into ms_splice_jumps
  select symbol_id, date, prev_d, jr from (
    select b.symbol_id, b.date, lag(b.date) over w prev_d, b.adj_close / nullif(lag(b.adj_close) over w,0) jr
    from daily_bars b where b.symbol_id in (select distinct symbol_id from universe_ms2_pre_mc2) and b.date >= '2012-01-01'
    window w as (partition by b.symbol_id order by b.date)) x
  where jr > 10 and not exists (select 1 from corp_splits s where s.symbol_id=x.symbol_id and abs(s.date-x.date)<=10)
  on conflict do nothing;
  insert into runner_settings(key,value,updated_at) values ('splice_fill','bitti',now()) on conflict (key) do update set value='bitti', updated_at=now();
end $function$;
