CREATE OR REPLACE FUNCTION public.ms_quality_build()
 RETURNS void
 LANGUAGE plpgsql
AS $function$
begin
  perform set_config('statement_timeout','0',true);
  drop table if exists ms_quality;
  create table ms_quality as
  select m.year, m.symbol_id, m.cluster, y.yy,
    count(b.date) days, count(b.date) filter (where b.volume>0) voldays, count(b.date) filter (where b.high=b.low) flat,
    percentile_cont(0.5) within group (order by b.close*b.volume) med_nv
  from ms_members m cross join lateral (values (m.year-1),(m.year),(m.year+1)) y(yy)
  left join daily_bars b on b.symbol_id=m.symbol_id and b.date >= make_date(y.yy,1,1) and b.date < make_date(y.yy+1,1,1)
  group by 1,2,3,4;
end $function$;
