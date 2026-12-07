CREATE OR REPLACE FUNCTION public.t82_83_build()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
-- Test 82 (12−1 momentum, aylık) ve 83 (haftalık kaybedenler) — S&P 500 point-in-time
begin
  drop table if exists tb_px;
  create table tb_px as
  with s as (select distinct symbol_id from sp500_periods where symbol_id is not null),
  b as (select d.symbol_id, d.date, d.adj_close from daily_bars d join s using(symbol_id) where d.date >= '2002-06-01' and d.adj_close > 0)
  select 'm'::text k, symbol_id, date_trunc('month', date)::date p, (array_agg(adj_close order by date desc))[1] c, max(date) last_d from b group by 1,2,3
  union all
  select 'w', symbol_id, date_trunc('week', date)::date, (array_agg(adj_close order by date desc))[1], max(date) from b group by 1,2,3;
  create index on tb_px(k, symbol_id, p);
  -- dönem sonları: SPY takvimi
  drop table if exists tb_pe;
  create table tb_pe as
  select 'm'::text k, date_trunc('month', date)::date p, max(date) e from daily_bars where symbol_id=(select id from symbols where code='SPY' limit 1) and date>='2002-06-01' group by 2
  union all select 'w', date_trunc('week', date)::date, max(date) from daily_bars where symbol_id=(select id from symbols where code='SPY' limit 1) and date>='2002-06-01' group by 2;
  -- üyeler ve sinyaller
  drop table if exists tb_sig;
  create table tb_sig as
  select e.k, e.p, e.e, m.symbol_id,
    x0.c c0,
    (select c from tb_px y where y.k=e.k and y.symbol_id=m.symbol_id and y.p = (e.p + case when e.k='m' then interval '1 month' else interval '7 day' end)::date) c1,
    case when e.k='m' then (select c from tb_px y where y.k='m' and y.symbol_id=m.symbol_id and y.p=(e.p - interval '1 month')::date) / nullif((select c from tb_px y where y.k='m' and y.symbol_id=m.symbol_id and y.p=(e.p - interval '12 month')::date),0) - 1
         else x0.c / nullif((select c from tb_px y where y.k='w' and y.symbol_id=m.symbol_id and y.p=(e.p - interval '7 day')::date),0) - 1 end sig
  from tb_pe e
  join sp500_periods m on m.symbol_id is not null and e.e between m.date_from and coalesce(m.date_to,'2100-01-01')
  join tb_px x0 on x0.k=e.k and x0.symbol_id=m.symbol_id and x0.p=e.p and x0.last_d = e.e;
  insert into runner_settings(key,value) values ('t8283_done', now()::text) on conflict (key) do update set value=excluded.value;
end $function$;
