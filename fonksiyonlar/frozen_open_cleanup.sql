CREATE OR REPLACE FUNCTION public.frozen_open_cleanup()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
-- Çöp veri kuralı "donmuş açılış" (Efe onayı 2026-11-04): açılış ≥4 gün üst üste aynı ve = en yüksek; yalnız S&P üyeliği dışındaki günler silinir.
declare n int;
begin
  with b as (select b.symbol_id, b.date, b.open, b.high, lag(b.open) over (partition by b.symbol_id order by b.date) po
             from daily_bars b join symbols s on s.id=b.symbol_id where s.exchange='US'),
  r as (select symbol_id, date, coalesce(open=po and open=high, false) st from b),
  g as (select symbol_id, date, st, sum((not st)::int) over (partition by symbol_id order by date) grp from r),
  runs as (select symbol_id, grp from g where st group by symbol_id, grp having count(*)>=4),
  days as (select g.symbol_id, g.date from g join runs using (symbol_id, grp) where g.st
           and not exists (select 1 from sp500_periods p where p.symbol_id=g.symbol_id and g.date between p.date_from and coalesce(p.date_to,'2099-01-01')))
  delete from daily_bars d using days where d.symbol_id=days.symbol_id and d.date=days.date;
  get diagnostics n = row_count;
  insert into data_loads(table_name, source, row_count) values ('daily_bars','frozen_open_cleanup (Efe onayı 2026-11-04)', n);
  insert into runner_settings(key,value) values ('frozen_done', n::text) on conflict (key) do update set value=excluded.value;
  return n;
end $function$;
