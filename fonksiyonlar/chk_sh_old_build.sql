CREATE OR REPLACE FUNCTION public.chk_sh_old_build()
 RETURNS integer
 LANGUAGE plpgsql
AS $function$
begin
  drop table if exists chk_sh_map;
  create table chk_sh_map as
  with o as (select y.id symbol_id, m.cik from univ_map m join symbols y on y.code=m.code and y.exchange='US' and y.type='hisse'
             union select symbol_id, cik from sp_cik where cik is not null)
  select distinct o.symbol_id, u.permaticker from o join (select distinct permaticker, cik from us_univ) u on u.cik=o.cik;
  drop table if exists chk_sh_old;
  create table chk_sh_old as
  with mem as (select u.permaticker, make_date(u.year,7,1) d0, coalesce(u.cikis, make_date(u.year+1,6,30)) d1, u.tier from us_univ u where u.year>=2003),
  s as (select s.permaticker, s.date, s.closeadj/lag(s.closeadj) over (partition by s.permaticker order by s.date) - 1 rs
        from sh_sep s where s.permaticker in (select permaticker from chk_sh_map) and s.date>='2003-06-01' and s.closeadj>0),
  o as (select m.permaticker, b.date, (b.close*b.adj_factor)/lag(b.close*b.adj_factor) over (partition by b.symbol_id order by b.date) - 1 ro
        from daily_bars b join chk_sh_map m on m.symbol_id=b.symbol_id where b.date>='2003-06-01' and b.close>0 and b.adj_factor>0)
  select s.permaticker, s.date, mem.tier, s.rs, o.ro from s join o using (permaticker, date) join mem on mem.permaticker=s.permaticker and s.date between mem.d0 and mem.d1
  where abs(ln((1+s.rs)/(1+o.ro))) > 0.05;
  insert into runner_settings(key,value,updated_at) values ('chk_sh_old_done', now()::text, now()) on conflict (key) do update set value=excluded.value, updated_at=now();
  return 1;
end $function$;
