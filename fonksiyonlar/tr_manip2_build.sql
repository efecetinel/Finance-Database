CREATE OR REPLACE FUNCTION public.tr_manip2_build()
 RETURNS void
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
begin
 perform tr_atr_rma_build2();
 insert into tr_mh
 select symbol_id, date, h, l, ((h-ma50)/ma50)/(atr/h) from (
   select x.symbol_id, x.date, x.high*x.adj_close/x.close h, x.low*x.adj_close/x.close l, r.atr,
     avg(x.adj_close) over w ma50, count(*) over w n50
   from daily_bars x join tr_atr_rma r on r.symbol_id=x.symbol_id and r.date=x.date
   where x.close>0 and x.adj_close>0
   window w as (partition by x.symbol_id order by x.date rows between 49 preceding and current row)) z
 where n50=50 and atr>0 on conflict do nothing;
 insert into runner_settings(key,value,updated_at) values('tr_manip2_mh_done',now()::text,now()) on conflict (key) do update set value=excluded.value, updated_at=now();
end $function$;
