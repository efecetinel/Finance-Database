CREATE OR REPLACE FUNCTION public.split_scan(p bigint)
 RETURNS void
 LANGUAGE plpgsql
AS $function$
begin
  insert into split_scan_res
  select p, date, c/pc, case when nc is not null and abs(ln(nc/pc)) < 0.1 then 'iğne' else 'kayıtsız sıçrama' end
  from (select date, close c, lag(close) over w pc, lead(close) over w nc from daily_bars where symbol_id=p and date>='2011-06-01' and close>0 window w as (order by date)) x
  where pc>0 and abs(ln(c/pc)) > 0.6
    and exists (select 1 from unnest(array[2,3,4,5,8,10,15,20,25,30,40,50,100]::float8[]) k where abs(abs(ln(c/pc)) - ln(k)) < 0.05)
    and not exists (select 1 from corp_splits s where s.symbol_id=p and s.kind='split' and s.in_price and abs(s.date - x.date) <= 5);
  insert into split_scan_res select p, date, factor, 'fiyatta görünmeyen split' from corp_splits where symbol_id=p and kind='split' and not in_price and date>='2011-06-01';
end $function$;
