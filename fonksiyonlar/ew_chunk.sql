CREATE OR REPLACE FUNCTION public.ew_chunk(y integer)
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
begin
insert into ew_res
with dd as (select * from ew_dates where extract(year from d)=y),
m as (select dd.*, p.symbol_id from dd join sp500_periods p on dd.d>=p.date_from and dd.d<=coalesce(p.date_to,'9999-12-31')),
r as (select m.d, b0.adj_close a0, b1.adj_close a21, b2.adj_close a63, b3.adj_close a126 from m
  join daily_bars b0 on b0.symbol_id=m.symbol_id and b0.date=m.d
  left join daily_bars b1 on b1.symbol_id=m.symbol_id and b1.date=m.d21
  left join daily_bars b2 on b2.symbol_id=m.symbol_id and b2.date=m.d63
  left join daily_bars b3 on b3.symbol_id=m.symbol_id and b3.date=m.d126)
select d, avg(a21/a0-1), avg(a63/a0-1), avg(a126/a0-1), count(*) from r group by d
on conflict (d) do update set b21=excluded.b21, b63=excluded.b63, b126=excluded.b126, n=excluded.n;
return y; end $function$;
