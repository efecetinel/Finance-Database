CREATE OR REPLACE FUNCTION public.ms_ghost_exit()
 RETURNS integer
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
-- 2026-11-14 (Efe onayı): en az 10 ardışık gün hacim 0 ve kapanış değişmemişse (işlem görmeyen "hayalet" barlar), hisse o dizinin ilk günü evrenden çıkmış sayılır.
declare n int;
begin
  with b as (
    select u.year, u.symbol_id, b.date, (coalesce(b.volume,0)=0 and b.close = lag(b.close) over w) flat
    from universe_ms2 u join daily_bars b on b.symbol_id=u.symbol_id and b.date>u.rank_date and b.date<=least(u.rank_date+400, coalesce(u.cikis,'9999-12-31'))
    window w as (partition by u.year, u.symbol_id order by b.date)),
  r as (select *, sum(case when flat then 0 else 1 end) over (partition by year, symbol_id order by date) grp from b),
  runs as (select year, symbol_id, min(date) d0 from r where flat group by year, symbol_id, grp having count(*) >= 10),
  firstrun as (select year, symbol_id, min(d0) d0 from runs group by 1,2)
  update universe_ms2 u set cikis = f.d0 from firstrun f where f.year=u.year and f.symbol_id=u.symbol_id and (u.cikis is null or f.d0 < u.cikis);
  get diagnostics n = row_count; return n;
end $function$;
