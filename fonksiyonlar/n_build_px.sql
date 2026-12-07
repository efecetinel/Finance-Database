CREATE OR REPLACE FUNCTION public.n_build_px()
 RETURNS void
 LANGUAGE plpgsql
AS $function$
begin
  drop table if exists n_px;
  create table n_px as
  with sp as (select t.tn, t.d, ln(b.close) ls from n_tday t join daily_bars b on b.symbol_id=50659 and b.date=t.d),
  x as (select b.symbol_id, sp.tn, sp.d, b.close c, ln(b.adj_close) la, sp.ls from daily_bars b join (select distinct symbol_id from n_sym) m using(symbol_id) join sp on sp.d=b.date where b.adj_close>0 and b.close>0)
  select symbol_id, tn, d, c, la, ls,
    lag(c) over w c_prev,
    (la - lag(la) over w) - (ls - lag(ls) over w) r0,
    (lead(la,5) over w - la) - (lead(ls,5) over w - ls) p5,
    (lead(la,20) over w - la) - (lead(ls,20) over w - ls) p20,
    lead(tn,20) over w - tn gap20, lead(tn,5) over w - tn gap5, tn - lag(tn) over w gap0
  from x window w as (partition by symbol_id order by tn);
  create index on n_px(symbol_id, tn);
end $function$;
