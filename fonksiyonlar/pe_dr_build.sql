CREATE OR REPLACE FUNCTION public.pe_dr_build()
 RETURNS integer
 LANGUAGE plpgsql
 SET statement_timeout TO '0'
AS $function$
declare y int;
begin
 for y in 2004..2026 loop
  insert into pe_dr
  select s.permaticker, s.date, s.r, u.tier from (
    select x.permaticker, x.date, x.closeadj/lag(x.closeadj) over (partition by x.permaticker order by x.date)-1 r
    from sh_sep x where x.permaticker in (select permaticker from us_univ where year in (y-1,y) and tier<>'sp500')
      and x.date between make_date(y,1,1)-10 and make_date(y,12,31)) s
  join us_univ u on u.permaticker=s.permaticker and u.tier<>'sp500'
   and u.year = case when extract(month from s.date)>=6 then extract(year from s.date)::int else extract(year from s.date)::int-1 end
  where s.date between make_date(y,1,1) and make_date(y,12,31) and s.r is not null
    and (u.cikis is null or s.date <= u.cikis)
  on conflict do nothing;
  insert into runner_settings(key,value) values ('pe_dr_year', y::text) on conflict (key) do update set value=excluded.value;
 end loop;
 insert into pe_idx select tier, date, avg(r), count(*) from pe_dr group by 1,2 on conflict do nothing;
 insert into runner_settings(key,value) values ('pe_dr_done', now()::text) on conflict (key) do update set value=excluded.value;
 return 1;
end $function$;
