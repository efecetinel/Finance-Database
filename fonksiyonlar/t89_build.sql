CREATE OR REPLACE FUNCTION public.t89_build()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
declare spy bigint := (select id from symbols where code='SPY' and exchange='US');
begin
  perform set_config('statement_timeout','0',true);
  drop table if exists t89;
  create table t89 as
  select e.id, e.symbol_id, e.code, e.date, e.r, e.z, e.ntype, sign(e.r) dir,
    (select close*adj_factor from daily_bars b where b.symbol_id=e.symbol_id and b.date=e.date) c0,
    atr_at(e.symbol_id, (select max(date) from daily_bars b where b.symbol_id=e.symbol_id and b.date<e.date)) atr
  from news_events e where e.ntype is not null;
  alter table t89 add column c5 float8, add column c21 float8, add column c63 float8, add column maxabs float8;
  update t89 t set c5=(select close*adj_factor from daily_bars b where b.symbol_id=t.symbol_id and b.date>t.date order by date offset 4 limit 1),
    c21=(select close*adj_factor from daily_bars b where b.symbol_id=t.symbol_id and b.date>t.date order by date offset 20 limit 1),
    c63=(select close*adj_factor from daily_bars b where b.symbol_id=t.symbol_id and b.date>t.date order by date offset 62 limit 1);
  update t89 t set maxabs=(select max(abs(x.c/x.p-1)) from (select close*adj_factor c, lag(close*adj_factor) over (order by date) p from daily_bars b where b.symbol_id=t.symbol_id and b.date>=t.date order by date limit 64) x);
  comment on table t89 is 'Test 89 (2019 keşif): haberli sert günler, tür, ATR (gün-1), 5/21/63 gün sonraki kapanış.';
  return (select count(*) from t89);
end $function$;
