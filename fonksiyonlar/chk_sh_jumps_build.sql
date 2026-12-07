CREATE OR REPLACE FUNCTION public.chk_sh_jumps_build()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
begin
  drop table if exists chk_sh_jumps;
  create table chk_sh_jumps as
  with mem as (select permaticker, make_date(year,7,1) d0, coalesce(cikis, make_date(year+1,6,30)) d1, tier from us_univ),
  r as (select s.permaticker, s.date, s.closeadj/lag(s.closeadj) over w - 1 r, s.closeunadj/lag(s.closeunadj) over w - 1 ru
        from sh_sep s where s.permaticker in (select permaticker from us_univ) and s.closeadj>0 window w as (partition by s.permaticker order by s.date))
  select r.*, m.tier,
    exists (select 1 from sh_actions a join sh_tickers2 t on t.ticker=a.ticker where t.permaticker=r.permaticker and a.action='split' and a.date between r.date-7 and r.date+7) split_yakin
  from r join mem m on m.permaticker=r.permaticker and r.date between m.d0 and m.d1
  where abs(r.r) > 0.5;
  insert into runner_settings(key,value,updated_at) values ('chk_sh_jumps_done', now()::text, now()) on conflict (key) do update set value=excluded.value, updated_at=now();
  return 1;
end $function$;
