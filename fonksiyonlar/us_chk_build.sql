CREATE OR REPLACE FUNCTION public.us_chk_build()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
begin
  drop table if exists us_me;
  create table us_me as
  with me as (select max(b.date) d from daily_bars b join symbols x on x.id=b.symbol_id where x.code='SPY' and b.date>='1999-05-01' group by date_trunc('month', b.date)),
  mem as (select distinct permaticker from us_univ)
  select s.permaticker, s.date, s.closeadj from sh_sep s join me on me.d=s.date where s.permaticker in (select permaticker from mem);
  create index on us_me(permaticker, date);
  drop table if exists us_chk_m;
  create table us_chk_m as
  with me as (select distinct date from us_me),
  mm as (select date, lag(date) over (order by date) pd from me),
  r as (select u.tier, mm.date, u.permaticker,
          coalesce(e1.closeadj, (select z.closeadj from sh_sep z where z.permaticker=u.permaticker and z.date<=mm.date order by z.date desc limit 1)) / e0.closeadj - 1 ret
        from us_univ u join mm on mm.date > make_date(u.year,7,1) and mm.date <= make_date(u.year+1,7,1) and mm.pd >= make_date(u.year,6,1)
        join us_me e0 on e0.permaticker=u.permaticker and e0.date=mm.pd
        left join us_me e1 on e1.permaticker=u.permaticker and e1.date=mm.date
        where (u.cikis is null or u.cikis > mm.pd))
  select tier, date, avg(ret) ew, count(*) n from r where ret between -0.95 and 10 group by 1,2;
  insert into runner_settings(key,value,updated_at) values ('us_chk_done', now()::text, now()) on conflict (key) do update set value=excluded.value, updated_at=now();
  return 1;
end $function$;
